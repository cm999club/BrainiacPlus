package bridge

import (
	"bytes"
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"net"
	"net/http"
	"net/http/httptest"
	"net/http/httputil"
	"net/url"
	"os"
	"path/filepath"
	"strconv"
	"strings"
	"sync"
	"sync/atomic"
	"testing"
	"time"

	"github.com/modelcontextprotocol/go-sdk/mcp"
)

const testToken = "s3cret-token"

type echoArgs struct {
	Text string `json:"text"`
}

// fakeGateway: /health come il gateway vero e /mcp con bearer.
func fakeGateway(t *testing.T) *httptest.Server {
	t.Helper()
	s, _ := startGateway(t, "", nil)
	return s
}

// sessionCounter conta le sessioni aperte (richieste initialize).
type sessionCounter struct {
	mu   sync.Mutex
	n    int
	info string // clientInfo dell'ultimo initialize
}

func (c *sessionCounter) add() { c.mu.Lock(); c.n++; c.mu.Unlock() }
func (c *sessionCounter) clientInfo() string {
	c.mu.Lock()
	defer c.mu.Unlock()
	return c.info
}
func (c *sessionCounter) get() int {
	c.mu.Lock()
	defer c.mu.Unlock()
	return c.n
}

// startGateway: come fakeGateway, ma su un indirizzo scelto ("" = qualsiasi),
// con le opzioni dell'handler e il conto delle sessioni aperte.
func startGateway(t *testing.T, addr string, opts *mcp.StreamableHTTPOptions) (*httptest.Server, *sessionCounter) {
	t.Helper()
	sessions := &sessionCounter{}
	srv := mcp.NewServer(&mcp.Implementation{Name: "brainiacplus", Version: "9.9.9"},
		&mcp.ServerOptions{Instructions: "usa gli strumenti"})
	mcp.AddTool(srv, &mcp.Tool{Name: "echo", Description: "eco"},
		func(_ context.Context, _ *mcp.CallToolRequest, a echoArgs) (*mcp.CallToolResult, any, error) {
			return &mcp.CallToolResult{Content: []mcp.Content{&mcp.TextContent{Text: "eco:" + a.Text}}}, nil, nil
		})
	srv.AddResource(&mcp.Resource{URI: "brainiac://runs", Name: "runs", MIMEType: "application/json"},
		func(context.Context, *mcp.ReadResourceRequest) (*mcp.ReadResourceResult, error) {
			return &mcp.ReadResourceResult{Contents: []*mcp.ResourceContents{{URI: "brainiac://runs", Text: "[]"}}}, nil
		})
	srv.AddResourceTemplate(&mcp.ResourceTemplate{URITemplate: "brainiac://chat/{id}", Name: "chat"},
		func(_ context.Context, r *mcp.ReadResourceRequest) (*mcp.ReadResourceResult, error) {
			return &mcp.ReadResourceResult{Contents: []*mcp.ResourceContents{{URI: r.Params.URI, Text: "chat"}}}, nil
		})
	h := mcp.NewStreamableHTTPHandler(func(*http.Request) *mcp.Server { return srv }, opts)
	mux := http.NewServeMux()
	mux.HandleFunc("GET /health", func(w http.ResponseWriter, _ *http.Request) {
		_, _ = io.WriteString(w, `{"ok":true,"gateway":"0.1.0","protocol":1}`)
	})
	mux.HandleFunc("/mcp", func(w http.ResponseWriter, r *http.Request) {
		if r.Header.Get("Authorization") != "Bearer "+testToken {
			http.Error(w, "no", http.StatusUnauthorized)
			return
		}
		if r.Method == http.MethodPost {
			body, _ := io.ReadAll(r.Body)
			r.Body = io.NopCloser(bytes.NewReader(body))
			if strings.Contains(string(body), `"method":"initialize"`) {
				sessions.add()
				var init struct {
					Params struct {
						ClientInfo struct{ Name, Version string } `json:"clientInfo"`
					} `json:"params"`
				}
				if json.Unmarshal(body, &init) == nil {
					sessions.mu.Lock()
					sessions.info = init.Params.ClientInfo.Name + " " + init.Params.ClientInfo.Version
					sessions.mu.Unlock()
				}
			}
		}
		h.ServeHTTP(w, r)
	})
	s := httptest.NewUnstartedServer(mux)
	if addr != "" {
		l, err := net.Listen("tcp", addr)
		if err != nil {
			t.Fatal(err)
		}
		s.Listener.Close()
		s.Listener = l
	}
	s.Start()
	t.Cleanup(s.Close)
	return s, sessions
}

func tokenFile(t *testing.T, mode os.FileMode) string {
	t.Helper()
	p := filepath.Join(t.TempDir(), "desktop.token")
	if err := os.WriteFile(p, []byte(testToken+"\n"), 0o600); err != nil {
		t.Fatal(err)
	}
	if err := os.Chmod(p, mode); err != nil {
		t.Fatal(err)
	}
	return p
}

// procTable scrive una finta /proc/net/tcp con una riga per la porta di gwURL:
// st e uid a scelta (st "" = nessuna riga d'ascolto per quella porta).
func procTable(t *testing.T, gwURL, st string, uid int) string {
	t.Helper()
	u, err := url.Parse(gwURL)
	if err != nil {
		t.Fatal(err)
	}
	port, _ := strconv.Atoi(u.Port())
	var b strings.Builder
	b.WriteString("  sl  local_address rem_address   st tx_queue rx_queue tr tm->when retrnsmt   uid  timeout inode\n")
	b.WriteString("   0: 00000000:0016 00000000:0000 0A 00000000:00000000 00:00000000 00000000     0        0 1 1 0\n")
	if st != "" {
		fmt.Fprintf(&b, "   1: 0100007F:%04X 00000000:0000 %s 00000000:00000000 00:00000000 00000000  %d        0 2 1 0\n", port, st, uid)
	}
	p := filepath.Join(t.TempDir(), "tcp")
	if err := os.WriteFile(p, []byte(b.String()), 0o600); err != nil {
		t.Fatal(err)
	}
	return p
}

// ownProc: la tabella vera del kernel, in cui le porte di questo test (anche
// quelle delle connessioni accettate) sono del nostro uid.
func ownProc(t *testing.T, _ string) string {
	t.Helper()
	if _, err := os.ReadFile(DefaultProcNetTCP); err != nil {
		t.Skip("serve /proc/net/tcp")
	}
	return DefaultProcNetTCP
}

// spoofUID legge la tabella vera ma, finché *uid non è 0, attribuisce quell'uid
// a ogni riga con porta locale `port`: i socket che il gateway vero ha accettato.
func spoofUID(port int, uid *atomic.Int64) func(string) ([]byte, error) {
	want := fmt.Sprintf("0100007F:%04X", port)
	return func(path string) ([]byte, error) {
		b, err := os.ReadFile(path)
		if err != nil || uid.Load() == 0 {
			return b, err
		}
		lines := strings.Split(string(b), "\n")
		for i, line := range lines {
			f := strings.Fields(line)
			if len(f) >= 8 && f[1] == want {
				f[7] = strconv.FormatInt(uid.Load(), 10)
				lines[i] = strings.Join(f, " ")
			}
		}
		return []byte(strings.Join(lines, "\n")), nil
	}
}

type execRec struct {
	mu   sync.Mutex
	path string
	argv []string
	n    int
}

func (e *execRec) exec(path string, argv, _ []string) error {
	e.mu.Lock()
	defer e.mu.Unlock()
	e.path, e.argv, e.n = path, argv, e.n+1
	return nil
}

func TestBridgeForwardsWhenGatewayIsUp(t *testing.T) {
	gw := fakeGateway(t)
	rec := &execRec{}
	inR, inW := io.Pipe()   // client -> bridge
	outR, outW := io.Pipe() // bridge -> client
	ctx, cancel := context.WithTimeout(context.Background(), 20*time.Second)
	defer cancel()
	var stderr bytes.Buffer
	done := make(chan error, 1)
	go func() {
		done <- Run(ctx, Config{
			GatewayURL: gw.URL, TokenFile: tokenFile(t, 0o600), ProcNetTCP: ownProc(t, gw.URL), Fallback: "/nonexistent/brainiac-mcp",
			Stdin: inR, Stdout: outW, Stderr: &stderr, Exec: rec.exec, ProbeTimeout: time.Second,
		})
	}()
	c := mcp.NewClient(&mcp.Implementation{Name: "desktop", Version: "1"}, nil)
	cs, err := c.Connect(ctx, &mcp.IOTransport{Reader: outR, Writer: inW}, nil)
	if err != nil {
		t.Fatal(err)
	}
	init := cs.InitializeResult()
	if init.ServerInfo.Name != "brainiacplus" || init.ServerInfo.Version != "9.9.9" || init.Instructions != "usa gli strumenti" {
		t.Fatalf("identity not mirrored: %+v %q", init.ServerInfo, init.Instructions)
	}
	tools, err := cs.ListTools(ctx, nil)
	if err != nil || len(tools.Tools) != 1 || tools.Tools[0].Name != "echo" {
		t.Fatalf("tools: %v %v", tools, err)
	}
	res, err := cs.CallTool(ctx, &mcp.CallToolParams{Name: "echo", Arguments: map[string]any{"text": "ciao"}})
	if err != nil {
		t.Fatal(err)
	}
	if tc, ok := res.Content[0].(*mcp.TextContent); !ok || tc.Text != "eco:ciao" {
		t.Fatalf("call: %+v", res)
	}
	rs, err := cs.ListResources(ctx, nil)
	if err != nil || len(rs.Resources) != 1 || rs.Resources[0].URI != "brainiac://runs" {
		t.Fatalf("resources: %v %v", rs, err)
	}
	ts, err := cs.ListResourceTemplates(ctx, nil)
	if err != nil || len(ts.ResourceTemplates) != 1 {
		t.Fatalf("templates: %v %v", ts, err)
	}
	rd, err := cs.ReadResource(ctx, &mcp.ReadResourceParams{URI: "brainiac://chat/7"})
	if err != nil || rd.Contents[0].Text != "chat" {
		t.Fatalf("read: %v %v", rd, err)
	}
	_ = cs.Close()
	_ = inW.Close()
	select {
	case <-done:
	case <-time.After(10 * time.Second):
		t.Fatal("bridge did not stop")
	}
	if rec.n != 0 {
		t.Fatal("must not exec the fallback")
	}
	if strings.Contains(stderr.String(), testToken) {
		t.Fatal("token leaked to stderr")
	}
}

func TestBridgeExecsFallbackWhenGatewayIsDown(t *testing.T) {
	gw := fakeGateway(t)
	url := gw.URL
	gw.Close()
	rec := &execRec{}
	err := Run(context.Background(), Config{
		GatewayURL: url, TokenFile: tokenFile(t, 0o600), Fallback: "/opt/brainiac-mcp",
		Stderr: io.Discard, Exec: rec.exec, ProbeTimeout: 300 * time.Millisecond,
	})
	if err != nil {
		t.Fatal(err)
	}
	if rec.n != 1 || rec.path != "/opt/brainiac-mcp" || len(rec.argv) != 1 || rec.argv[0] != "/opt/brainiac-mcp" {
		t.Fatalf("exec: %+v", rec)
	}
}

func TestBridgeExecsFallbackWhenHealthIsNotOurs(t *testing.T) {
	s := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, _ *http.Request) {
		_ = json.NewEncoder(w).Encode(map[string]any{"ok": true})
	}))
	defer s.Close()
	rec := &execRec{}
	_ = Run(context.Background(), Config{GatewayURL: s.URL, TokenFile: tokenFile(t, 0o600),
		Fallback: "/f", Stderr: io.Discard, Exec: rec.exec, ProbeTimeout: time.Second})
	if rec.n != 1 {
		t.Fatal("expected fallback")
	}
}

func TestBridgeExecsFallbackWhenTokenFileMissing(t *testing.T) {
	gw := fakeGateway(t)
	rec := &execRec{}
	err := Run(context.Background(), Config{
		GatewayURL: gw.URL, TokenFile: filepath.Join(t.TempDir(), "absent"), Fallback: "/opt/brainiac-mcp",
		Stderr: io.Discard, Exec: rec.exec, ProbeTimeout: time.Second,
	})
	if err != nil || rec.n != 1 || rec.path != "/opt/brainiac-mcp" {
		t.Fatalf("exec: %v %+v", err, rec)
	}
}

func TestBridgeRefusesTokenFileReadableByOthers(t *testing.T) {
	gw := fakeGateway(t)
	rec := &execRec{}
	var stderr bytes.Buffer
	err := Run(context.Background(), Config{
		GatewayURL: gw.URL, TokenFile: tokenFile(t, 0o644), Fallback: "/opt/brainiac-mcp",
		Stderr: &stderr, Exec: rec.exec, ProbeTimeout: time.Second,
	})
	if err != nil || rec.n != 1 {
		t.Fatalf("exec: %v %+v", err, rec)
	}
	out := stderr.String()
	if !strings.Contains(out, "0600") || strings.Count(out, "\n") != 1 || strings.Contains(out, testToken) {
		t.Fatalf("stderr: %q", out)
	}
}

func TestBridgeFallsBackWhenMCPStalls(t *testing.T) {
	release := make(chan struct{})
	mux := http.NewServeMux()
	mux.HandleFunc("GET /health", func(w http.ResponseWriter, _ *http.Request) {
		_, _ = io.WriteString(w, `{"ok":true,"gateway":"0.1.0","protocol":1}`)
	})
	mux.HandleFunc("/mcp", func(_ http.ResponseWriter, r *http.Request) {
		select {
		case <-release:
		case <-r.Context().Done():
		}
	})
	s := httptest.NewServer(mux)
	defer s.Close()
	defer close(release)
	rec := &execRec{}
	var stdout, stderr bytes.Buffer
	inR, inW := io.Pipe()
	defer inW.Close()
	start := time.Now()
	err := Run(context.Background(), Config{
		GatewayURL: s.URL, TokenFile: tokenFile(t, 0o600), ProcNetTCP: ownProc(t, s.URL), Fallback: "/opt/brainiac-mcp",
		Stdin: inR, Stdout: &stdout, Stderr: &stderr, Exec: rec.exec,
		ProbeTimeout: time.Second, SetupTimeout: 300 * time.Millisecond,
	})
	if err != nil {
		t.Fatal(err)
	}
	if d := time.Since(start); d > 3*time.Second {
		t.Fatalf("fallback took %v", d)
	}
	if rec.n != 1 || rec.path != "/opt/brainiac-mcp" {
		t.Fatalf("exec: %+v", rec)
	}
	if stdout.Len() != 0 {
		t.Fatalf("stdout must stay empty, got %q", stdout.String())
	}
	if strings.Contains(stderr.String(), testToken) {
		t.Fatal("token leaked")
	}
}

func TestBridgeSessionOutlivesSetupTimeout(t *testing.T) {
	gw := fakeGateway(t)
	rec := &execRec{}
	inR, inW := io.Pipe()
	outR, outW := io.Pipe()
	ctx, cancel := context.WithTimeout(context.Background(), 20*time.Second)
	defer cancel()
	done := make(chan error, 1)
	go func() {
		done <- Run(ctx, Config{
			GatewayURL: gw.URL, TokenFile: tokenFile(t, 0o600), ProcNetTCP: ownProc(t, gw.URL), Fallback: "/f",
			Stdin: inR, Stdout: outW, Stderr: io.Discard, Exec: rec.exec,
			ProbeTimeout: time.Second, SetupTimeout: 200 * time.Millisecond,
		})
	}()
	c := mcp.NewClient(&mcp.Implementation{Name: "desktop", Version: "1"}, nil)
	cs, err := c.Connect(ctx, &mcp.IOTransport{Reader: outR, Writer: inW}, nil)
	if err != nil {
		t.Fatal(err)
	}
	time.Sleep(400 * time.Millisecond)
	res, err := cs.CallTool(ctx, &mcp.CallToolParams{Name: "echo", Arguments: map[string]any{"text": "tardi"}})
	if err != nil {
		t.Fatal(err)
	}
	if tc, ok := res.Content[0].(*mcp.TextContent); !ok || tc.Text != "eco:tardi" {
		t.Fatalf("call: %+v", res)
	}
	_ = cs.Close()
	_ = inW.Close()
	select {
	case <-done:
	case <-time.After(10 * time.Second):
		t.Fatal("bridge did not stop")
	}
	if rec.n != 0 {
		t.Fatal("unexpected fallback")
	}
}

// gatewaySpy: /health valido e /mcp che registra se è mai arrivata un'Authorization.
func gatewaySpy(t *testing.T, mcpHandler http.HandlerFunc) (*httptest.Server, *atomicFlag) {
	t.Helper()
	seen := &atomicFlag{}
	mux := http.NewServeMux()
	mux.HandleFunc("GET /health", func(w http.ResponseWriter, _ *http.Request) {
		_, _ = io.WriteString(w, `{"ok":true,"gateway":"0.1.0","protocol":1}`)
	})
	mux.HandleFunc("/mcp", func(w http.ResponseWriter, r *http.Request) {
		if r.Header.Get("Authorization") != "" {
			seen.set()
		}
		if mcpHandler != nil {
			mcpHandler(w, r)
		}
	})
	s := httptest.NewServer(mux)
	t.Cleanup(s.Close)
	return s, seen
}

type atomicFlag struct {
	mu sync.Mutex
	v  bool
}

func (f *atomicFlag) set() { f.mu.Lock(); f.v = true; f.mu.Unlock() }
func (f *atomicFlag) get() bool {
	f.mu.Lock()
	defer f.mu.Unlock()
	return f.v
}

func runExpectingFallback(t *testing.T, gwURL, proc string) (*execRec, string, string) {
	t.Helper()
	rec := &execRec{}
	var stdout, stderr bytes.Buffer
	inR, inW := io.Pipe()
	defer inW.Close()
	err := Run(context.Background(), Config{
		GatewayURL: gwURL, TokenFile: tokenFile(t, 0o600), ProcNetTCP: proc, Fallback: "/opt/brainiac-mcp",
		Stdin: inR, Stdout: &stdout, Stderr: &stderr, Exec: rec.exec,
		ProbeTimeout: time.Second, SetupTimeout: 2 * time.Second,
	})
	if err != nil {
		t.Fatal(err)
	}
	if rec.n != 1 || rec.path != "/opt/brainiac-mcp" {
		t.Fatalf("exec: %+v", rec)
	}
	if stdout.Len() != 0 {
		t.Fatalf("stdout must stay empty, got %q", stdout.String())
	}
	if strings.Contains(stderr.String(), testToken) {
		t.Fatal("token leaked")
	}
	return rec, stdout.String(), stderr.String()
}

func TestBridgeFallsBackWhenPortBelongsToAnotherUser(t *testing.T) {
	gw, seen := gatewaySpy(t, nil)
	_, _, stderr := runExpectingFallback(t, gw.URL, procTable(t, gw.URL, "0A", os.Getuid()+1))
	if seen.get() {
		t.Fatal("the token reached a listener of another user")
	}
	if !strings.Contains(stderr, "non è di questo utente; passo alla riserva") || strings.Count(stderr, "\n") != 1 {
		t.Fatalf("stderr: %q", stderr)
	}
}

func TestBridgeFallsBackWithoutListenLine(t *testing.T) {
	gw, seen := gatewaySpy(t, nil)
	// una riga ESTABLISHED (01) sulla stessa porta non è un ascolto
	runExpectingFallback(t, gw.URL, procTable(t, gw.URL, "01", os.Getuid()))
	if seen.get() {
		t.Fatal("the token was sent without a listening socket of ours")
	}
	runExpectingFallback(t, gw.URL, procTable(t, gw.URL, "", 0))
	if seen.get() {
		t.Fatal("the token was sent without any socket line")
	}
}

func TestBridgeFallsBackWhenProcTableUnreadable(t *testing.T) {
	gw, seen := gatewaySpy(t, nil)
	_, _, stderr := runExpectingFallback(t, gw.URL, filepath.Join(t.TempDir(), "absent"))
	if seen.get() {
		t.Fatal("the token was sent")
	}
	if !strings.Contains(stderr, "non si legge") {
		t.Fatalf("stderr: %q", stderr)
	}
}

func TestBridgeDoesNotFollowRedirectsWithToken(t *testing.T) {
	other, otherSeen := gatewaySpy(t, nil)
	gw, _ := gatewaySpy(t, func(w http.ResponseWriter, r *http.Request) {
		http.Redirect(w, r, other.URL+"/mcp", http.StatusFound)
	})
	runExpectingFallback(t, gw.URL, ownProc(t, gw.URL))
	if otherSeen.get() {
		t.Fatal("the token followed a redirect")
	}
}

// bridgeRig avvia Run su pipe e dà un client MCP collegato al ponte.
type bridgeRig struct {
	cs     *mcp.ClientSession
	inW    io.Closer
	done   chan error
	stderr *bytes.Buffer
	rec    *execRec
}

func startRig(t *testing.T, cfg Config) *bridgeRig {
	t.Helper()
	inR, inW := io.Pipe()
	outR, outW := io.Pipe()
	ctx, cancel := context.WithTimeout(context.Background(), 30*time.Second)
	t.Cleanup(cancel)
	rig := &bridgeRig{inW: inW, done: make(chan error, 1), stderr: &bytes.Buffer{}, rec: &execRec{}}
	cfg.Stdin, cfg.Stdout, cfg.Stderr, cfg.Exec = inR, outW, rig.stderr, rig.rec.exec
	if cfg.TokenFile == "" {
		cfg.TokenFile = tokenFile(t, 0o600)
	}
	if cfg.ProbeTimeout == 0 {
		cfg.ProbeTimeout = time.Second
	}
	go func() { rig.done <- Run(ctx, cfg) }()
	c := mcp.NewClient(&mcp.Implementation{Name: "desktop", Version: "1"}, nil)
	cs, err := c.Connect(ctx, &mcp.IOTransport{Reader: outR, Writer: inW}, nil)
	if err != nil {
		t.Fatal(err)
	}
	rig.cs = cs
	return rig
}

func (r *bridgeRig) stop(t *testing.T) {
	t.Helper()
	_ = r.cs.Close()
	_ = r.inW.Close()
	select {
	case <-r.done:
	case <-time.After(10 * time.Second):
		t.Fatal("bridge did not stop")
	}
}

// echo chiama lo strumento e dà il testo del risultato (anche d'errore).
func (r *bridgeRig) echo(t *testing.T, text string) (string, bool) {
	t.Helper()
	ctx, cancel := context.WithTimeout(context.Background(), 10*time.Second)
	defer cancel()
	res, err := r.cs.CallTool(ctx, &mcp.CallToolParams{Name: "echo", Arguments: map[string]any{"text": text}})
	if err != nil {
		return err.Error(), true
	}
	tc, _ := res.Content[0].(*mcp.TextContent)
	return tc.Text, res.IsError
}

func portOf(t *testing.T, gwURL string) int {
	t.Helper()
	u, err := url.Parse(gwURL)
	if err != nil {
		t.Fatal(err)
	}
	p, _ := strconv.Atoi(u.Port())
	return p
}

// squatter ascolta su addr e registra ogni byte che gli arriva.
type squatter struct {
	l   net.Listener
	mu  sync.Mutex
	got []byte
}

func newSquatter(t *testing.T, addr string) *squatter {
	t.Helper()
	l, err := net.Listen("tcp", addr)
	if err != nil {
		t.Fatal(err)
	}
	s := &squatter{l: l}
	t.Cleanup(func() { _ = l.Close() })
	go func() {
		for {
			c, err := l.Accept()
			if err != nil {
				return
			}
			go func() {
				defer c.Close()
				buf := make([]byte, 4096)
				_ = c.SetReadDeadline(time.Now().Add(2 * time.Second))
				for {
					n, err := c.Read(buf)
					s.mu.Lock()
					s.got = append(s.got, buf[:n]...)
					s.mu.Unlock()
					if err != nil {
						return
					}
				}
			}()
		}
	}()
	return s
}

func (s *squatter) bytes() string {
	s.mu.Lock()
	defer s.mu.Unlock()
	return string(s.got)
}

func TestBridgeNeverSendsTheTokenToANewListener(t *testing.T) {
	gw := fakeGateway(t)
	var uid atomic.Int64
	rig := startRig(t, Config{GatewayURL: gw.URL, ProcNetTCP: DefaultProcNetTCP,
		procRead: spoofUID(portOf(t, gw.URL), &uid)})
	if got, isErr := rig.echo(t, "uno"); isErr || got != "eco:uno" {
		t.Fatalf("first call: %q %v", got, isErr)
	}
	// Il gateway chiude e un programma di un altro uid prende l'indirizzo.
	addr := gw.Listener.Addr().String()
	gw.Close()
	uid.Store(int64(os.Getuid() + 1))
	spy := newSquatter(t, addr)
	if got, isErr := rig.echo(t, "due"); !isErr || !strings.Contains(got, "BrainiacPlus non risponde") {
		t.Fatalf("second call: %q %v", got, isErr)
	}
	rig.stop(t) // la chiusura manda il DELETE di sessione
	if b := spy.bytes(); b != "" {
		t.Fatalf("the new listener received bytes: %q", b)
	}
	if strings.Contains(rig.stderr.String(), testToken) {
		t.Fatal("token leaked to stderr")
	}
}

func TestBridgeKeepsTheSessionAliveWhileIdle(t *testing.T) {
	gw, sessions := startGateway(t, "", &mcp.StreamableHTTPOptions{SessionTimeout: 300 * time.Millisecond})
	rig := startRig(t, Config{GatewayURL: gw.URL, ProcNetTCP: ownProc(t, gw.URL), KeepAlive: 100 * time.Millisecond})
	if got, isErr := rig.echo(t, "uno"); isErr || got != "eco:uno" {
		t.Fatalf("first call: %q %v", got, isErr)
	}
	time.Sleep(1200 * time.Millisecond) // quattro scadenze
	if got, isErr := rig.echo(t, "due"); isErr || got != "eco:due" {
		t.Fatalf("call after idle: %q %v", got, isErr)
	}
	if n := sessions.get(); n != 1 {
		t.Fatalf("the session was reopened %d times; the pings should have kept it", n)
	}
	rig.stop(t)
}

func TestBridgeReconnectsAfterGatewayRestart(t *testing.T) {
	gw, sessions := startGateway(t, "", nil)
	addr := gw.Listener.Addr().String()
	rig := startRig(t, Config{GatewayURL: gw.URL, ProcNetTCP: ownProc(t, gw.URL), KeepAlive: time.Hour})
	if got, isErr := rig.echo(t, "uno"); isErr || got != "eco:uno" {
		t.Fatalf("first call: %q %v", got, isErr)
	}
	gw.Close()
	if got, isErr := rig.echo(t, "giù"); !isErr || !strings.Contains(got, "BrainiacPlus non risponde: è chiuso o si sta riavviando") {
		t.Fatalf("call while down: %q %v", got, isErr)
	}
	_, sessions2 := startGateway(t, addr, nil)
	if got, isErr := rig.echo(t, "due"); isErr || got != "eco:due" {
		t.Fatalf("call after restart: %q %v", got, isErr)
	}
	if sessions.get() != 1 || sessions2.get() != 1 {
		t.Fatalf("sessions opened: %d then %d", sessions.get(), sessions2.get())
	}
	rig.stop(t)
	if rig.rec.n != 0 {
		t.Fatal("unexpected fallback")
	}
}

func TestBridgeWithoutFallbackExitsWithMessage(t *testing.T) {
	gw := fakeGateway(t)
	gw.Close()
	rec := &execRec{}
	var stderr bytes.Buffer
	err := Run(context.Background(), Config{GatewayURL: gw.URL, TokenFile: tokenFile(t, 0o600),
		Stderr: &stderr, Exec: rec.exec, ProbeTimeout: 300 * time.Millisecond})
	if !errors.Is(err, ErrNotOpen) {
		t.Fatalf("err = %v", err)
	}
	if rec.n != 0 {
		t.Fatal("no fallback was given: nothing to exec")
	}
	if !strings.Contains(stderr.String(), "BrainiacPlus non è aperto: avvia l'app e riprova") {
		t.Fatalf("stderr: %q", stderr.String())
	}
}

func TestOwnedDialRefusesAnotherUidAndNamesIt(t *testing.T) {
	gw := fakeGateway(t)
	var uid atomic.Int64
	uid.Store(int64(os.Getuid() + 7))
	d := ownedDialer{procNetTCP: DefaultProcNetTCP, procRead: spoofUID(portOf(t, gw.URL), &uid)}
	c, err := d.dial(context.Background(), "tcp", gw.Listener.Addr().String())
	if err == nil {
		_ = c.Close()
		t.Fatal("dial to a socket of another uid must fail")
	}
	if !strings.Contains(err.Error(), strconv.Itoa(os.Getuid()+7)) {
		t.Fatalf("error does not name the uid: %v", err)
	}
}

func TestOwnedDialRefusesWhenTheRowNeverShowsUp(t *testing.T) {
	gw := fakeGateway(t)
	empty := filepath.Join(t.TempDir(), "tcp")
	if err := os.WriteFile(empty, []byte("  sl  local_address\n"), 0o600); err != nil {
		t.Fatal(err)
	}
	d := ownedDialer{procNetTCP: empty}
	start := time.Now()
	if c, err := d.dial(context.Background(), "tcp", gw.Listener.Addr().String()); err == nil {
		_ = c.Close()
		t.Fatal("dial without a matching row must fail")
	}
	if time.Since(start) > 2*time.Second {
		t.Fatalf("re-reads are not bounded: %v", time.Since(start))
	}
}

func TestOwnedDialToleratesARowThatAppearsLate(t *testing.T) {
	gw := fakeGateway(t)
	var calls atomic.Int64
	real := spoofUID(portOf(t, gw.URL), new(atomic.Int64))
	d := ownedDialer{procNetTCP: DefaultProcNetTCP, procRead: func(p string) ([]byte, error) {
		if calls.Add(1) < 3 {
			return []byte("  sl  local_address\n"), nil
		}
		return real(p)
	}}
	c, err := d.dial(context.Background(), "tcp", gw.Listener.Addr().String())
	if err != nil {
		t.Fatalf("a row that shows up on the third read: %v", err)
	}
	_ = c.Close()
}

func TestOwnedDialRetriesWhileTheSocketIsNotAcceptedYet(t *testing.T) {
	if os.Getuid() == 0 {
		t.Skip("root: uid 0 è il nostro, la prima lettura basta")
	}
	gw := fakeGateway(t)
	var calls atomic.Int64
	var none atomic.Int64
	real := spoofUID(portOf(t, gw.URL), &none)
	d := ownedDialer{procNetTCP: DefaultProcNetTCP, procRead: func(p string) ([]byte, error) {
		b, err := real(p)
		if calls.Add(1) <= 3 { // le prime letture: socket ancora nella coda d'accettazione
			return rewriteUID(b, portOf(t, gw.URL), "0"), err
		}
		return b, err
	}}
	c, err := d.dial(context.Background(), "tcp", gw.Listener.Addr().String())
	if err != nil {
		t.Fatalf("uid 0 on the first reads must be retried: %v", err)
	}
	_ = c.Close()
	if calls.Load() < 4 {
		t.Fatalf("only %d reads", calls.Load())
	}
}

func TestOwnedDialRefusesWhenUID0NeverSettles(t *testing.T) {
	if os.Getuid() == 0 {
		t.Skip("root")
	}
	spy := newSquatter(t, "127.0.0.1:0")
	addr := spy.l.Addr().String()
	d := ownedDialer{procNetTCP: DefaultProcNetTCP, procRead: func(p string) ([]byte, error) {
		b, err := os.ReadFile(p)
		return rewriteUID(b, spy.l.Addr().(*net.TCPAddr).Port, "0"), err
	}}
	start := time.Now()
	c, err := d.dial(context.Background(), "tcp", addr)
	if err == nil {
		_ = c.Close()
		t.Fatal("uid 0 on every read must be refused")
	}
	if !strings.Contains(err.Error(), "uid 0") || time.Since(start) > 3*time.Second {
		t.Fatalf("err = %v after %v", err, time.Since(start))
	}
	time.Sleep(100 * time.Millisecond)
	if b := spy.bytes(); b != "" {
		t.Fatalf("bytes written: %q", b)
	}
}

// rewriteUID attribuisce l'uid dato alle righe della tabella con porta locale `port`.
func rewriteUID(b []byte, port int, uid string) []byte {
	want := fmt.Sprintf("0100007F:%04X", port)
	lines := strings.Split(string(b), "\n")
	for i, line := range lines {
		f := strings.Fields(line)
		if len(f) >= 8 && f[1] == want {
			f[7] = uid
			lines[i] = strings.Join(f, " ")
		}
	}
	return []byte(strings.Join(lines, "\n"))
}

func TestBridgeReopensOnARealMissingSession(t *testing.T) {
	gw, sessions := startGateway(t, "", &mcp.StreamableHTTPOptions{SessionTimeout: 300 * time.Millisecond})
	var mu sync.Mutex
	var reasons []string
	rig := startRig(t, Config{GatewayURL: gw.URL, ProcNetTCP: ownProc(t, gw.URL), KeepAlive: time.Hour,
		onReopen: func(r string) { mu.Lock(); reasons = append(reasons, r); mu.Unlock() }})
	if got, isErr := rig.echo(t, "uno"); isErr || got != "eco:uno" {
		t.Fatalf("first call: %q %v", got, isErr)
	}
	time.Sleep(800 * time.Millisecond) // la sessione scade, il gateway resta su
	if got, isErr := rig.echo(t, "due"); isErr || got != "eco:due" {
		t.Fatalf("call after expiry: %q %v", got, isErr)
	}
	mu.Lock()
	defer mu.Unlock()
	if len(reasons) != 1 || reasons[0] != "missing" {
		t.Fatalf("reopen reasons = %v, want [missing] (ErrSessionMissing, not a dead session)", reasons)
	}
	if sessions.get() != 2 {
		t.Fatalf("sessions = %d", sessions.get())
	}
	rig.stop(t)
}

// runNoFallback esegue il ponte senza riserva e dà ciò che scrive su stderr.
func runNoFallback(t *testing.T, cfg Config) (error, string) {
	t.Helper()
	var stderr bytes.Buffer
	cfg.Stderr = &stderr
	cfg.Exec = (&execRec{}).exec
	if cfg.ProbeTimeout == 0 {
		cfg.ProbeTimeout = time.Second
	}
	err := Run(context.Background(), cfg)
	if strings.Contains(stderr.String(), testToken) {
		t.Fatal("token leaked")
	}
	return err, stderr.String()
}

func TestNoFallbackNamesTheRealReason(t *testing.T) {
	t.Run("token file missing", func(t *testing.T) {
		gw := fakeGateway(t)
		err, out := runNoFallback(t, Config{GatewayURL: gw.URL, TokenFile: filepath.Join(t.TempDir(), "absent")})
		if !errors.Is(err, ErrNotOpen) || !strings.Contains(out, "«Aggiungi Claude Code»") || strings.Contains(out, "non è aperto") {
			t.Fatalf("%v %q", err, out)
		}
	})
	t.Run("wrong mode", func(t *testing.T) {
		gw := fakeGateway(t)
		_, out := runNoFallback(t, Config{GatewayURL: gw.URL, TokenFile: tokenFile(t, 0o644)})
		if !strings.Contains(out, "0600") || !strings.Contains(out, "«Aggiungi Claude Code»") || strings.Contains(out, "non è aperto") {
			t.Fatalf("%q", out)
		}
	})
	t.Run("port of another uid", func(t *testing.T) {
		gw, seen := gatewaySpy(t, nil)
		_, out := runNoFallback(t, Config{GatewayURL: gw.URL, TokenFile: tokenFile(t, 0o600),
			ProcNetTCP: procTable(t, gw.URL, "0A", os.Getuid()+1)})
		if seen.get() {
			t.Fatal("the token was sent")
		}
		if !strings.Contains(out, "non è di questo utente") || strings.Contains(out, "non è aperto") {
			t.Fatalf("%q", out)
		}
	})
	t.Run("gateway not answering", func(t *testing.T) {
		gw := fakeGateway(t)
		gw.Close()
		_, out := runNoFallback(t, Config{GatewayURL: gw.URL, TokenFile: tokenFile(t, 0o600)})
		if !strings.Contains(out, "BrainiacPlus non è aperto: avvia l'app e riprova") {
			t.Fatalf("%q", out)
		}
	})
}

func TestFallbackReasonGoesToStderrBeforeExec(t *testing.T) {
	gw := fakeGateway(t)
	_, _, stderr := func() (*execRec, string, string) {
		rec := &execRec{}
		var se bytes.Buffer
		err := Run(context.Background(), Config{GatewayURL: gw.URL, TokenFile: filepath.Join(t.TempDir(), "absent"),
			Fallback: "/f", Stderr: &se, Exec: rec.exec, ProbeTimeout: time.Second})
		if err != nil || rec.n != 1 {
			t.Fatalf("%v %+v", err, rec)
		}
		return rec, "", se.String()
	}()
	if !strings.Contains(stderr, "token del gateway non trovato; passo alla riserva") {
		t.Fatalf("%q", stderr)
	}
}

func TestReadTokenRefusesASymlink(t *testing.T) {
	real := tokenFile(t, 0o600)
	link := filepath.Join(t.TempDir(), "link.token")
	if err := os.Symlink(real, link); err != nil {
		t.Fatal(err)
	}
	if _, err := readToken(link); err == nil {
		t.Fatal("a link must be refused")
	}
}

func TestBridgeAnnouncesTheGatewayVersion(t *testing.T) {
	gw, sessions := startGateway(t, "", nil)
	rig := startRig(t, Config{GatewayURL: gw.URL, ProcNetTCP: ownProc(t, gw.URL), KeepAlive: time.Hour, Version: "7.7.7"})
	_ = rig
	if got := sessions.clientInfo(); got != "brainiac-bridge 7.7.7" {
		t.Fatalf("clientInfo = %q", got)
	}
}

// revocable mette davanti a un gateway un proxy che, a richiesta, risponde 401
// a /mcp: il token è stato revocato o ruotato mentre il ponte era in piedi.
func revocable(t *testing.T, gw *httptest.Server, revoked *atomic.Bool) *httptest.Server {
	t.Helper()
	target, _ := url.Parse(gw.URL)
	proxy := httputil.NewSingleHostReverseProxy(target)
	front := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if revoked.Load() && strings.HasPrefix(r.URL.Path, "/mcp") {
			http.Error(w, "Unauthorized", http.StatusUnauthorized)
			return
		}
		proxy.ServeHTTP(w, r)
	}))
	t.Cleanup(front.Close)
	return front
}

func TestBridgeSaysTheTokenNoLongerWorksAfter401(t *testing.T) {
	gw := fakeGateway(t)
	var revoked atomic.Bool
	front := revocable(t, gw, &revoked)
	rig := startRig(t, Config{GatewayURL: front.URL, ProcNetTCP: ownProc(t, front.URL), KeepAlive: time.Hour})
	if got, isErr := rig.echo(t, "uno"); isErr || got != "eco:uno" {
		t.Fatalf("first call: %q %v", got, isErr)
	}
	revoked.Store(true)
	got, isErr := rig.echo(t, "due")
	if !isErr || !strings.Contains(got, "token") || !strings.Contains(got, "«Aggiungi Claude Code»") ||
		!strings.Contains(got, "«Aggiungi Claude Desktop»") || strings.Contains(got, "è chiuso") {
		t.Fatalf("call after revocation: %q %v", got, isErr)
	}
	if strings.Contains(got, testToken) || strings.Contains(rig.stderr.String(), testToken) {
		t.Fatal("token leaked")
	}
	// Tornato valido il token, il ponte riprende senza riavvii.
	revoked.Store(false)
	if got, isErr := rig.echo(t, "tre"); isErr || got != "eco:tre" {
		t.Fatalf("call after recovery: %q %v", got, isErr)
	}
	rig.stop(t)
}

func TestBridgeSetupWith401SaysTheTokenNoLongerWorks(t *testing.T) {
	gw := fakeGateway(t)
	p := filepath.Join(t.TempDir(), "claude-code.token")
	if err := os.WriteFile(p, []byte("bpgw_stale\n"), 0o600); err != nil {
		t.Fatal(err)
	}
	err, out := runNoFallback(t, Config{GatewayURL: gw.URL, TokenFile: p, ProcNetTCP: ownProc(t, gw.URL)})
	if !errors.Is(err, ErrNotOpen) || !strings.Contains(out, "«Aggiungi Claude Code»") ||
		strings.Contains(out, "non è aperto") || strings.Contains(out, "bpgw_stale") {
		t.Fatalf("%v %q", err, out)
	}
}

func TestReadTokenTakesTheFirstLineOnly(t *testing.T) {
	write := func(content string) string {
		p := filepath.Join(t.TempDir(), "claude-code.token")
		if err := os.WriteFile(p, []byte(content), 0o600); err != nil {
			t.Fatal(err)
		}
		return p
	}
	for name, content := range map[string]string{
		"a line appended":             "bpgw_abc\n- [2026-11-24] fatto\n",
		"surrounding blanks and CRLF": "  bpgw_abc \r\nresto\r\n",
		"no newline":                  "bpgw_abc",
	} {
		got, err := readToken(write(content))
		if err != nil || got != "bpgw_abc" {
			t.Fatalf("%s: %q, %v", name, got, err)
		}
	}
	// Nessun controllo sulla forma: la stessa regola vale per altri token.
	if got, err := readToken(write("EAAxyz123\n")); err != nil || got != "EAAxyz123" {
		t.Fatalf("%q, %v", got, err)
	}
	for name, content := range map[string]string{
		"space inside":     "bpgw_ab cd\n",
		"tab inside":       "bpgw_ab\tcd\n",
		"NUL inside":       "bpgw_ab\x00cd\n",
		"empty first line": "\nbpgw_abc\n",
		"empty":            "",
	} {
		if got, err := readToken(write(content)); err == nil {
			t.Fatalf("%s: accepted %q", name, got)
		}
	}
}
