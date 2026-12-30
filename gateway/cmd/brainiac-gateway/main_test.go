package main

import (
	"bufio"
	"bytes"
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"net"
	"net/http"
	"net/http/httptest"
	"os"
	"os/exec"
	"path/filepath"
	"strconv"
	"strings"
	"sync"
	"syscall"
	"testing"
	"time"

	"brainiacplus/gateway/internal/clients"
	"brainiacplus/gateway/internal/edge"
	"brainiacplus/gateway/internal/mcpfront"
)

var (
	buildOnce sync.Once
	binPath   string
	buildErr  error
	buildOut  []byte
)

func binary(t *testing.T) string {
	t.Helper()
	buildOnce.Do(func() {
		dir, err := os.MkdirTemp("", "gw-bin")
		if err != nil {
			buildErr = err
			return
		}
		binPath = filepath.Join(dir, "brainiac-gateway")
		cmd := exec.Command("go", "build", "-o", binPath, ".")
		cmd.Env = append(os.Environ(), "GOTOOLCHAIN=local")
		buildOut, buildErr = cmd.CombinedOutput()
	})
	if buildErr != nil {
		t.Fatalf("build: %v\n%s", buildErr, buildOut)
	}
	return binPath
}

func TestMain(m *testing.M) {
	code := m.Run()
	if binPath != "" {
		_ = os.RemoveAll(filepath.Dir(binPath))
	}
	os.Exit(code)
}

func freePort(t *testing.T) int {
	t.Helper()
	l, err := net.Listen("tcp", "127.0.0.1:0")
	if err != nil {
		t.Fatal(err)
	}
	p := l.Addr().(*net.TCPAddr).Port
	l.Close()
	return p
}

type proc struct {
	cmd   *exec.Cmd
	in    io.WriteCloser
	lines *bufio.Reader
	done  chan error
}

func start(t *testing.T, args ...string) *proc {
	t.Helper()
	cmd := exec.Command(binary(t), args...)
	in, _ := cmd.StdinPipe()
	pr, pw, err := os.Pipe()
	if err != nil {
		t.Fatal(err)
	}
	cmd.Stdout = pw // un File nostro: Wait non chiude il lato che leggiamo
	if err := cmd.Start(); err != nil {
		t.Fatal(err)
	}
	pw.Close()
	t.Cleanup(func() { pr.Close() })
	p := &proc{cmd: cmd, in: in, lines: bufio.NewReader(pr), done: make(chan error, 1)}
	go func() { p.done <- cmd.Wait() }()
	t.Cleanup(func() { _ = cmd.Process.Kill() })
	return p
}

func (p *proc) readMsg(t *testing.T) map[string]any {
	t.Helper()
	line, err := p.lines.ReadBytes('\n')
	if err != nil {
		t.Fatalf("read: %v", err)
	}
	var m map[string]any
	if err := json.Unmarshal(line, &m); err != nil {
		t.Fatal(err)
	}
	return m
}

func (p *proc) reply(t *testing.T, id any, result string) {
	t.Helper()
	b, _ := json.Marshal(id)
	_, err := io.WriteString(p.in, `{"jsonrpc":"2.0","id":`+string(b)+`,"result":`+result+"}\n")
	if err != nil {
		t.Fatal(err)
	}
}

func (p *proc) wait(t *testing.T, d time.Duration) int {
	t.Helper()
	select {
	case <-p.done:
		return p.cmd.ProcessState.ExitCode()
	case <-time.After(d):
		t.Fatal("process did not exit")
		return -1
	}
}

func handshake(t *testing.T, p *proc, protocol int) {
	m := p.readMsg(t)
	if m["method"] != "hello" {
		t.Fatalf("first message %v", m)
	}
	p.reply(t, m["id"], `{"protocol":`+strconv.Itoa(protocol)+`,"core":"test"}`)
	if protocol != 1 {
		return
	}
	// Dopo hello il gateway si sincronizza: identità, strumenti, risorse.
	results := map[string]string{
		"mcp.server.info":         `{"name":"brainiacplus","version":"1.0.0","instructions":"x"}`,
		"mcp.tools.list":          `{"tools":[]}`,
		"mcp.resources.list":      `{"resources":[]}`,
		"mcp.resources.templates": `{"resourceTemplates":[]}`,
	}
	for range results {
		q := p.readMsg(t)
		method, _ := q["method"].(string)
		r, ok := results[method]
		if !ok {
			t.Fatalf("unexpected request %v", q)
		}
		p.reply(t, q["id"], r)
	}
}

func TestMainExitsZeroWhenStdinCloses(t *testing.T) {
	port := freePort(t)
	p := start(t, "--port", strconv.Itoa(port))
	handshake(t, p, 1)
	waitHealth(t, port)
	p.in.Close()
	if c := p.wait(t, time.Second); c != 0 {
		t.Fatalf("exit %d", c)
	}
}

func waitHealth(t *testing.T, port int) {
	t.Helper()
	deadline := time.Now().Add(3 * time.Second)
	for {
		resp, err := http.Get("http://127.0.0.1:" + strconv.Itoa(port) + "/health")
		if err == nil {
			b, _ := io.ReadAll(resp.Body)
			resp.Body.Close()
			want := `{"ok":true,"gateway":"0.3.0","protocol":1}`
			if string(b) != want+"\n" && string(b) != want {
				t.Fatalf("health %q", b)
			}
			return
		}
		if time.Now().After(deadline) {
			t.Fatal(err)
		}
		time.Sleep(20 * time.Millisecond)
	}
}

func TestMainShutdownAnswersThenExits(t *testing.T) {
	port := freePort(t)
	p := start(t, "--port", strconv.Itoa(port))
	handshake(t, p, 1)
	waitHealth(t, port)
	_, _ = io.WriteString(p.in, `{"jsonrpc":"2.0","id":77,"method":"shutdown"}`+"\n")
	m := p.readMsg(t)
	if m["id"] != float64(77) || m["error"] != nil {
		t.Fatalf("reply %v", m)
	}
	if c := p.wait(t, 3*time.Second); c != 0 {
		t.Fatalf("exit %d", c)
	}
}

func TestMainExits4OnBusyPort(t *testing.T) {
	l, err := net.Listen("tcp", "127.0.0.1:0")
	if err != nil {
		t.Fatal(err)
	}
	defer l.Close()
	port := l.Addr().(*net.TCPAddr).Port
	p := start(t, "--port", strconv.Itoa(port))
	if c := p.wait(t, 3*time.Second); c != 4 {
		t.Fatalf("exit %d", c)
	}
}

func TestMainExits3OnProtocolMismatch(t *testing.T) {
	p := start(t, "--port", strconv.Itoa(freePort(t)))
	handshake(t, p, 2)
	if c := p.wait(t, 3*time.Second); c != 3 {
		t.Fatalf("exit %d", c)
	}
}

func TestMainExits2OnBadFlag(t *testing.T) {
	p := start(t, "--nope")
	if c := p.wait(t, 3*time.Second); c != 2 {
		t.Fatalf("exit %d", c)
	}
}

func TestMainVersion(t *testing.T) {
	out, err := exec.Command(binary(t), "--version").Output()
	if err != nil || string(out) != "0.3.0\n" {
		t.Fatalf("%q %v", out, err)
	}
}

func TestWatchParentCallsGoneWhenParentChanges(t *testing.T) {
	var mu sync.Mutex
	pid := 100
	gone := make(chan struct{}, 1)
	ctx, cancel := context.WithCancel(context.Background())
	defer cancel()
	go watchParent(ctx, 5*time.Millisecond, func() int { mu.Lock(); defer mu.Unlock(); return pid }, func() { gone <- struct{}{} })
	select {
	case <-gone:
		t.Fatal("gone before change")
	case <-time.After(30 * time.Millisecond):
	}
	mu.Lock()
	pid = 1
	mu.Unlock()
	select {
	case <-gone:
	case <-time.After(time.Second):
		t.Fatal("gone not called")
	}
}

func TestMainRepeatedShutdownDoesNotPanic(t *testing.T) {
	port := freePort(t)
	p := start(t, "--port", strconv.Itoa(port))
	handshake(t, p, 1)
	waitHealth(t, port)
	_, _ = io.WriteString(p.in, `{"jsonrpc":"2.0","id":1,"method":"shutdown"}`+"\n"+
		`{"jsonrpc":"2.0","id":2,"method":"shutdown"}`+"\n")
	if m := p.readMsg(t); m["id"] != float64(1) || m["error"] != nil {
		t.Fatalf("reply %v", m)
	}
	// La seconda risposta può perdersi se il processo esce prima: conta che
	// non ci sia panico.
	if c := p.wait(t, 3*time.Second); c != 0 {
		t.Fatalf("exit %d", c)
	}
}

func TestMainServesMCPBehindBearer(t *testing.T) {
	port := freePort(t)
	p := start(t, "--port", strconv.Itoa(port))
	handshake(t, p, 1)
	waitHealth(t, port)
	url := "http://127.0.0.1:" + strconv.Itoa(port) + "/mcp"
	// Una richiesta nuova per ogni Do: un *http.Request non si riusa.
	newReq := func() *http.Request {
		req, err := http.NewRequest("POST", url, strings.NewReader(`{"jsonrpc":"2.0","id":1,"method":"ping"}`))
		if err != nil {
			t.Fatal(err)
		}
		req.Header.Set("Content-Type", "application/json")
		req.Header.Set("Accept", "application/json, text/event-stream")
		return req
	}
	resp, err := http.DefaultClient.Do(newReq())
	if err != nil {
		t.Fatal(err)
	}
	resp.Body.Close()
	if resp.StatusCode != http.StatusUnauthorized {
		t.Fatalf("/mcp without token: %d", resp.StatusCode)
	}
	req := newReq()
	req.Host = "evil.example:" + strconv.Itoa(port)
	resp, err = http.DefaultClient.Do(req)
	if err != nil {
		t.Fatal(err)
	}
	resp.Body.Close()
	if resp.StatusCode != http.StatusMisdirectedRequest {
		t.Fatalf("/mcp with a foreign Host: %d", resp.StatusCode)
	}
}

// noCore: un cuore che non serve mai (le richieste dei test non lo raggiungono).
type noCore struct{}

func (noCore) Call(context.Context, string, any, any) error { return errors.New("no core") }

// deadlineWriter ricorda le chiamate a SetWriteDeadline, che
// http.ResponseController trova sul ResponseWriter.
type deadlineWriter struct {
	*httptest.ResponseRecorder
	deadlines []time.Time
}

func (d *deadlineWriter) SetWriteDeadline(t time.Time) error {
	d.deadlines = append(d.deadlines, t)
	return nil
}

// Ogni risposta che un client senza token può ottenere ha un tempo massimo di
// scrittura: se il cablaggio di server e gestore smette di metterlo, qui si rompe.
func TestEveryTokenlessAnswerHasAWriteDeadline(t *testing.T) {
	const port = 9466
	host := "127.0.0.1:" + strconv.Itoa(port)
	h := newServer(port, mcpfront.New(noCore{}, "t"), clients.NewRegistry()).Handler
	cases := []struct {
		name, method, path, host string
		origin                   bool
		code                     int
	}{
		{"wrong host", "GET", "/health", "evil.example", false, http.StatusMisdirectedRequest},
		{"origin", "GET", "/health", host, true, http.StatusForbidden},
		{"no bearer on /mcp", "POST", "/mcp", host, false, http.StatusUnauthorized},
		{"unknown path", "GET", "/nope", host, false, http.StatusNotFound},
		{"wrong method on /health", "POST", "/health", host, false, http.StatusMethodNotAllowed},
		{"health", "GET", "/health", host, false, http.StatusOK},
	}
	for _, c := range cases {
		t.Run(c.name, func(t *testing.T) {
			r := httptest.NewRequest(c.method, "http://"+c.host+c.path, nil)
			r.Host = c.host
			if c.origin {
				r.Header.Set("Origin", "http://evil.example")
			}
			w := &deadlineWriter{ResponseRecorder: httptest.NewRecorder()}
			before := time.Now()
			h.ServeHTTP(w, r)
			if w.Code != c.code {
				t.Fatalf("status %d, want %d", w.Code, c.code)
			}
			if len(w.deadlines) == 0 {
				t.Fatal("no write deadline set")
			}
			d := w.deadlines[len(w.deadlines)-1]
			if d.IsZero() || d.Before(before) || d.After(before.Add(edge.HealthWriteTimeout+time.Second)) {
				t.Fatalf("deadline %v is not about %v from now", d, edge.HealthWriteTimeout)
			}
		})
	}
}

// runWithFakeCore avvia run in-process con un cuore finto su pipe; answer
// risponde ai messaggi del gateway (true = ha risposto, continua a leggere).
func runWithFakeCore(t *testing.T, answer func(w io.Writer, m map[string]any) bool) (int, string) {
	t.Helper()
	old := coreStepTimeout
	coreStepTimeout = 300 * time.Millisecond
	t.Cleanup(func() { coreStepTimeout = old })
	inR, inW := io.Pipe()   // cuore -> gateway
	outR, outW := io.Pipe() // gateway -> cuore
	var stderr strings.Builder
	var mu sync.Mutex
	done := make(chan int, 1)
	go func() {
		done <- run([]string{"--port", "0"}, inR, outW, &lockedWriter{&mu, &stderr})
	}()
	go func() {
		r := bufio.NewReader(outR)
		for {
			line, err := r.ReadBytes('\n')
			if err != nil {
				return
			}
			var m map[string]any
			if json.Unmarshal(line, &m) != nil {
				continue
			}
			answer(inW, m)
		}
	}()
	t.Cleanup(func() { _ = inW.Close(); _ = outR.Close() })
	select {
	case c := <-done:
		mu.Lock()
		defer mu.Unlock()
		return c, stderr.String()
	case <-time.After(5 * time.Second):
		t.Fatal("run did not return")
		return -1, ""
	}
}

type lockedWriter struct {
	mu *sync.Mutex
	b  *strings.Builder
}

func (w *lockedWriter) Write(p []byte) (int, error) {
	w.mu.Lock()
	defer w.mu.Unlock()
	return w.b.Write(p)
}

func TestRunExits1WhenCoreNeverAnswersHello(t *testing.T) {
	start := time.Now()
	code, stderr := runWithFakeCore(t, func(io.Writer, map[string]any) bool { return false })
	if code != 1 || !strings.Contains(stderr, "hello entro") {
		t.Fatalf("exit %d stderr %q", code, stderr)
	}
	if d := time.Since(start); d > 3*time.Second {
		t.Fatalf("took %v", d)
	}
}

func TestRunExits1WhenCoreNeverAnswersSync(t *testing.T) {
	code, stderr := runWithFakeCore(t, func(w io.Writer, m map[string]any) bool {
		if m["method"] == "hello" {
			id, _ := json.Marshal(m["id"])
			_, _ = io.WriteString(w, `{"jsonrpc":"2.0","id":`+string(id)+`,"result":{"protocol":1,"core":"test"}}`+"\n")
			return true
		}
		return false // mcp.server.info resta senza risposta
	})
	if code != 1 || !strings.Contains(stderr, "mcp.server.info") {
		t.Fatalf("exit %d stderr %q", code, stderr)
	}
}

func TestBridgeFlagsDefaultToTheDesktopTokenAndNoFallback(t *testing.T) {
	cfg, code := parseBridgeFlags([]string{"--fallback", "/opt/brainiac-mcp"}, "/home/u", io.Discard)
	if code != exitOK {
		t.Fatalf("code = %d", code)
	}
	if want := filepath.Join("/home/u", ".brainiac", "gateway", "claude-desktop.token"); cfg.TokenFile != want {
		t.Fatalf("token file = %q, want %q (the .mcpb command has no --token-file; desktop.token is the old bridges' file)", cfg.TokenFile, want)
	}
	if cfg.Version != Version {
		t.Fatalf("bridge version = %q, want the gateway's %q", cfg.Version, Version)
	}
	if cfg.Fallback != "/opt/brainiac-mcp" {
		t.Fatalf("fallback = %q", cfg.Fallback)
	}
	cfg, code = parseBridgeFlags(nil, "/home/u", io.Discard)
	if code != exitOK || cfg.Fallback != "" {
		t.Fatalf("fallback is optional: %d %+v", code, cfg)
	}
}

func TestBridgeReadsTheTokenFileGiven(t *testing.T) {
	cfg, code := parseBridgeFlags([]string{"--token-file", "/run/custom.token"}, "/home/u", io.Discard)
	if code != exitOK || cfg.TokenFile != "/run/custom.token" {
		t.Fatalf("%d %+v", code, cfg)
	}
	var usage strings.Builder
	if _, code := parseBridgeFlags([]string{"extra"}, "/home/u", &usage); code != exitUsage {
		t.Fatalf("a stray argument is a usage error, got %d", code)
	}
	if !strings.Contains(usage.String(), "--token-file") || !strings.Contains(usage.String(), "[--fallback") {
		t.Fatalf("usage: %q", usage.String())
	}
}

func TestBridgeWithoutFallbackExits1WithMessage(t *testing.T) {
	home := t.TempDir() // niente token: il gateway non è usabile qualunque cosa ascolti su 9466
	cmd := exec.Command(binary(t), "bridge")
	cmd.Env = append(os.Environ(), "HOME="+home)
	var stderr strings.Builder
	cmd.Stderr = &stderr
	err := cmd.Run()
	ee, ok := err.(*exec.ExitError)
	if !ok || ee.ExitCode() != 1 {
		t.Fatalf("err = %v", err)
	}
	if !strings.Contains(stderr.String(), "BrainiacPlus non è aperto: avvia l'app e riprova") {
		t.Fatalf("stderr: %q", stderr.String())
	}
}

func TestExitsWithinOneSecondWhenStdinCloses(t *testing.T) {
	port := freePort(t)
	p := start(t, "--port", strconv.Itoa(port))
	handshake(t, p, 1)
	waitHealth(t, port)
	// Uno stream SSE aperto: senza token il server risponde 401, quindi si
	// tiene aperta una connessione con una richiesta mai finita.
	conn, err := net.Dial("tcp4", "127.0.0.1:"+strconv.Itoa(port))
	if err != nil {
		t.Fatal(err)
	}
	defer conn.Close()
	_, _ = io.WriteString(conn, "POST /mcp HTTP/1.1\r\nHost: 127.0.0.1:"+strconv.Itoa(port)+
		"\r\nContent-Type: application/json\r\nContent-Length: 100\r\n\r\n{")
	time.Sleep(100 * time.Millisecond)
	start := time.Now()
	p.in.Close()
	if c := p.wait(t, 1500*time.Millisecond); c != 0 {
		t.Fatalf("exit %d", c)
	}
	if d := time.Since(start); d > time.Second {
		t.Fatalf("exit took %v", d)
	}
}

// Il server vero, avviato da run() in un processo: chi manda richieste in
// pipeline senza token e non legge mai le risposte viene tagliato dal tempo
// massimo di scrittura. Se run() smette di usare il server dei test (newServer),
// qui si rompe.
//
// Il taglio si misura da quando le scritture del client sono ferme (il gateway
// non legge più perché non riesce a scrivere), non dall'inizio: prima il
// gateway risponde finché i buffer dei socket non sono pieni, e sotto carico
// (i test -race dei pacchetti in parallelo, come in gate.sh) ci mette quanto
// vuole. E si guarda il lato del gateway, in /proc/net/tcp: se il gateway
// chiude quando ha già letto tutto, la chiusura è ordinata (un FIN dietro le
// risposte che il client non legge), e il client se ne accorge solo quando un
// suo invio ritrasmesso, col tempo che raddoppia, prende l'RST: anche dopo 20 s.
func TestRunningGatewayCutsPipeliningTokenlessClients(t *testing.T) {
	port := freePort(t)
	p := start(t, "--port", strconv.Itoa(port))
	handshake(t, p, 1)
	waitHealth(t, port)
	h := "127.0.0.1:" + strconv.Itoa(port)
	cases := map[string]string{
		"421 wrong host": "GET /health HTTP/1.1\r\nHost: localhost:" + strconv.Itoa(port) + "\r\n\r\n",
		"403 origin":     "GET /health HTTP/1.1\r\nHost: " + h + "\r\nOrigin: null\r\n\r\n",
		"401 /mcp":       "GET /mcp HTTP/1.1\r\nHost: " + h + "\r\n\r\n",
		"404":            "GET /nope HTTP/1.1\r\nHost: " + h + "\r\n\r\n",
		"405":            "DELETE /health HTTP/1.1\r\nHost: " + h + "\r\n\r\n",
		"200 /health":    "GET /health HTTP/1.1\r\nHost: " + h + "\r\n\r\n",
		"OPTIONS *":      "OPTIONS * HTTP/1.1\r\nHost: evil.example\r\n\r\n",
	}
	var wg sync.WaitGroup
	for name, req := range cases {
		wg.Add(1)
		go func() {
			defer wg.Done()
			c, err := dialSmallWindow(h)
			if err != nil {
				t.Errorf("%s: %v", name, err)
				return
			}
			defer c.Close()
			client := c.LocalAddr().(*net.TCPAddr).Port
			// Una lettura di /proc/net/tcp può saltare una riga mentre la
			// tabella cambia: «non c'è» vale solo due volte di fila.
			missing := 0
			closed := func() bool {
				found, established := gatewaySide(port, client)
				if found {
					missing = 0
				} else {
					missing++
				}
				return (found && !established) || missing >= 2
			}
			r := pipelineUntilCut(c, []byte(strings.Repeat(req, 200)), closed, cutFill, cutStall)
			if r.err != nil {
				t.Errorf("%s: %v", name, r.err)
				return
			}
			t.Logf("%s: writes stalled after %v, cut %v later (%s)", name, r.filled, r.stalled, r.by)
		}()
	}
	wg.Wait()
}

// dialSmallWindow apre una connessione col buffer di lettura piccolo già prima
// del connect. Rimpicciolirlo dopo (SetReadBuffer) ritira una finestra già
// promessa: il gateway ha in volo più di quanto il client ora accetta, il
// kernel del client scarta come fuori finestra i suoi pacchetti, conferme
// comprese, e il client ritrasmette a vuoto. Il gateway allora ha letto e
// risposto a tutto e aspetta, niente è fermo in scrittura e niente è da
// tagliare: circa una connessione su 350, misurato su Linux 6.18.
func dialSmallWindow(addr string) (net.Conn, error) {
	d := net.Dialer{Control: func(_, _ string, rc syscall.RawConn) error {
		var set error
		if err := rc.Control(func(fd uintptr) { set = setRcvBuf(fd, 4096) }); err != nil {
			return err
		}
		return set
	}}
	return d.Dial("tcp", addr)
}

// cutFill è quanto può durare, al più, la fase in cui il gateway risponde e i
// buffer si riempiono; cutStall quanto possono restare ferme le scritture
// prima del taglio: edge.HealthWriteTimeout e un margine largo per il carico.
const (
	cutFill  = 60 * time.Second
	cutStall = edge.HealthWriteTimeout + 10*time.Second
)

// cutResult: dopo quanto le scritture si sono fermate per l'ultima volta
// (filled), quanto dopo è arrivato il taglio (stalled) e chi l'ha visto (by);
// err se le scritture non si sono mai fermate in fill, o se ferme non sono
// state tagliate in stall.
type cutResult struct {
	filled, stalled time.Duration
	by              string
	err             error
}

// pipelineUntilCut scrive chunk di continuo, senza mai leggere, finché la
// connessione non è tagliata: il client riceve un errore, o a scritture ferme
// closed dice che il gateway ha chiuso la sua parte. Ogni scrittura ha un
// tempo breve: una che scade senza aver scritto niente vuol dire che le
// scritture sono ferme, da quando è cominciata; una che scrive qualcosa vuol
// dire che non lo sono più (sotto carico il gateway può fermarsi un attimo e
// ripartire).
func pipelineUntilCut(c net.Conn, chunk []byte, closed func() bool, fill, stall time.Duration) cutResult {
	const step = 250 * time.Millisecond
	begin := time.Now()
	var since time.Time // zero: l'ultima scrittura ha scritto qualcosa
	cut := func(by string) cutResult {
		if since.IsZero() {
			return cutResult{filled: time.Since(begin), by: by}
		}
		return cutResult{filled: since.Sub(begin), stalled: time.Since(since), by: by}
	}
	buf := chunk
	for {
		if len(buf) == 0 {
			buf = chunk
		}
		_ = c.SetWriteDeadline(time.Now().Add(step))
		at := time.Now()
		n, err := c.Write(buf)
		buf = buf[n:]
		if n > 0 {
			since = time.Time{}
		}
		var ne net.Error
		switch {
		case err == nil:
		case errors.As(err, &ne) && ne.Timeout():
			if n == 0 && since.IsZero() {
				since = at
			}
		default:
			return cut("client: " + err.Error())
		}
		// Il lato del gateway si guarda solo a scritture ferme, una volta per
		// scrittura scaduta: leggere /proc/net/tcp di continuo, mentre i buffer
		// si riempiono, cambia il traffico su loopback che si sta misurando.
		if !since.IsZero() && closed() {
			return cut("gateway: its side is no longer ESTABLISHED")
		}
		if !since.IsZero() && time.Since(since) > stall {
			return cutResult{err: fmt.Errorf("not cut: writes stalled for %v (since %v after the start)",
				time.Since(since), since.Sub(begin))}
		}
		if since.IsZero() && time.Since(begin) > fill {
			return cutResult{err: fmt.Errorf("the writes never stalled in %v", fill)}
		}
	}
}

// gatewaySide dice com'è, in /proc/net/tcp, la parte del gateway della
// connessione fra la sua porta gw e la porta client: se c'è la riga con porta
// locale gw e remota client, e se è ancora ESTABLISHED. Il client non chiude
// mai per primo: un altro stato vuol dire che il gateway ha chiuso. Senza
// /proc (fuori da Linux) dice sempre «c'è, aperta»: conta solo l'errore del
// client.
func gatewaySide(gw, client int) (found, established bool) {
	b, err := os.ReadFile("/proc/net/tcp")
	if err != nil {
		return true, true
	}
	local, remote := fmt.Sprintf(":%04X", gw), fmt.Sprintf(":%04X", client)
	for _, line := range strings.Split(string(b), "\n")[1:] {
		f := strings.Fields(line)
		if len(f) > 3 && strings.HasSuffix(f[1], local) && strings.HasSuffix(f[2], remote) {
			return true, f[3] == "01"
		}
	}
	return false, false
}

func TestLandlockABIPrintsANumber(t *testing.T) {
	out, err := exec.Command(binary(t), "landlock-abi").Output()
	if err != nil {
		t.Fatal(err)
	}
	if _, err := strconv.Atoi(strings.TrimSpace(string(out))); err != nil {
		t.Fatalf("landlock-abi: %q", out)
	}
}

func TestLandlockExecRefusesARelativeCommand(t *testing.T) {
	var stderr bytes.Buffer
	if code := runLandlockExec([]string{"--", "sh", "-c", "true"}, &stderr); code != exitNotRun {
		t.Fatalf("uscita %d, voglio %d", code, exitNotRun)
	}
	if code := runLandlockExec([]string{"--write", "rel", "--", "/bin/true"}, &stderr); code != exitNotRun {
		t.Fatalf("percorso relativo: uscita %d", code)
	}
	if code := runLandlockExec(nil, &stderr); code != exitNotRun {
		t.Fatalf("senza comando: uscita %d", code)
	}
}

func TestLandlockExecRefusesWhenTheABIIsTooLow(t *testing.T) {
	var stderr bytes.Buffer
	if code := runLandlockExec([]string{"--min-abi", "999", "--", "/bin/true"}, &stderr); code != exitNotRun {
		t.Fatalf("uscita %d, voglio %d", code, exitNotRun)
	}
	if !strings.Contains(stderr.String(), "ABI") {
		t.Fatalf("messaggio: %q", stderr.String())
	}
}

func TestLandlockExecRunsTheCommandInsideTheRules(t *testing.T) {
	if out, _ := exec.Command(binary(t), "landlock-abi").Output(); strings.TrimSpace(string(out)) == "0" {
		t.Skip("il kernel non offre Landlock")
	}
	allowed, denied := t.TempDir(), t.TempDir()
	script := "echo si > " + allowed + "/f && (echo no > " + denied + "/f) 2>/dev/null; echo fatto"
	cmd := exec.Command(binary(t), "landlock-exec", "--write", allowed, "--write", "/dev",
		"--scope", "--", "/bin/sh", "-c", script)
	out, err := cmd.CombinedOutput()
	if err != nil {
		t.Fatalf("%v: %s", err, out)
	}
	if strings.TrimSpace(string(out)) != "fatto" {
		t.Fatalf("uscita: %q", out)
	}
	if _, err := os.Stat(allowed + "/f"); err != nil {
		t.Fatal("la scrittura permessa non c'è:", err)
	}
	if _, err := os.Stat(denied + "/f"); err == nil {
		t.Fatal("la scrittura vietata è passata")
	}
}
