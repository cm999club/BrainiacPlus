package mcpfront

import (
	"bytes"
	"context"
	"crypto/sha256"
	"encoding/hex"
	"encoding/json"
	"errors"
	"io"
	"net/http"
	"net/http/httptest"
	"os"
	"path/filepath"
	"strings"
	"sync"
	"sync/atomic"
	"testing"
	"time"

	"github.com/modelcontextprotocol/go-sdk/jsonrpc"
	"github.com/modelcontextprotocol/go-sdk/mcp"

	"brainiacplus/gateway/internal/clients"
	"brainiacplus/gateway/internal/core"
)

func fixture(t *testing.T, name string) json.RawMessage {
	t.Helper()
	b, err := os.ReadFile(filepath.Join("..", "..", "contract", name))
	if err != nil {
		t.Fatal(err)
	}
	return b
}

// resultOf estrae `result` da una risposta JSON-RPC della fixture.
func resultOf(t *testing.T, raw json.RawMessage) json.RawMessage {
	t.Helper()
	var r struct {
		Result json.RawMessage `json:"result"`
	}
	if err := json.Unmarshal(raw, &r); err != nil {
		t.Fatal(err)
	}
	return r.Result
}

type recordedCall struct {
	Method string
	Params json.RawMessage
}

// fakeCore risponde con le fixture del contratto e registra le chiamate.
type fakeCore struct {
	t     *testing.T
	mu    sync.Mutex
	calls []recordedCall
	notes []recordedCall
	// override sostituisce la risposta di un metodo; fail lo fa fallire.
	override map[string]json.RawMessage
	fail     map[string]error
}

func (f *fakeCore) Call(_ context.Context, method string, params, result any) error {
	pb, _ := json.Marshal(params)
	f.mu.Lock()
	f.calls = append(f.calls, recordedCall{method, pb})
	f.mu.Unlock()
	var out json.RawMessage
	if err := f.fail[method]; err != nil {
		return err
	}
	if o, ok := f.override[method]; ok {
		return json.Unmarshal(o, result)
	}
	switch method {
	case "mcp.tools.list":
		out = resultOf(f.t, fixture(f.t, "mcp.tools.list.response.json"))
	case "mcp.server.info":
		out = resultOf(f.t, fixture(f.t, "mcp.server.info.json"))
	case "mcp.resources.list":
		out = json.RawMessage(`{"resources":[{"uri":"brainiac://runs","name":"runs","mimeType":"application/json"}]}`)
	case "mcp.resources.templates":
		out = json.RawMessage(`{"resourceTemplates":[{"uriTemplate":"brainiac://chat/{id}","name":"chat"}]}`)
	case "mcp.resources.read":
		out = json.RawMessage(`{"contents":[{"uri":"brainiac://runs","mimeType":"application/json","text":"[]"}]}`)
	case "mcp.tools.call":
		var p struct {
			Client    string          `json:"client"`
			Name      string          `json:"name"`
			Arguments json.RawMessage `json:"arguments"`
		}
		_ = json.Unmarshal(pb, &p)
		if p.Name == "list_projects" {
			var c struct {
				Response struct {
					Result json.RawMessage `json:"result"`
				} `json:"response"`
			}
			_ = json.Unmarshal(fixture(f.t, "mcp.tools.call.json"), &c)
			out = c.Response.Result
		} else {
			var a struct {
				SessionID string `json:"session_id"`
			}
			_ = json.Unmarshal(p.Arguments, &a)
			out, _ = json.Marshal(map[string]any{"content": []map[string]any{
				{"type": "text", "text": a.SessionID + "|" + p.Client},
			}})
		}
	default:
		f.t.Errorf("unexpected core method %q", method)
	}
	if result != nil {
		return json.Unmarshal(out, result)
	}
	return nil
}

func (f *fakeCore) Notify(method string, params any) error {
	pb, _ := json.Marshal(params)
	f.mu.Lock()
	f.notes = append(f.notes, recordedCall{method, pb})
	f.mu.Unlock()
	return nil
}

func (f *fakeCore) callsOf(method string) []recordedCall {
	f.mu.Lock()
	defer f.mu.Unlock()
	var out []recordedCall
	for _, c := range f.calls {
		if c.Method == method {
			out = append(out, c)
		}
	}
	return out
}

func hashOf(token string) string {
	h := sha256.Sum256([]byte(token))
	return hex.EncodeToString(h[:])
}

func registry(t *testing.T, tokens map[string]string) *clients.Registry {
	t.Helper()
	reg := clients.NewRegistry()
	setRegistry(t, reg, tokens)
	return reg
}

func setRegistry(t *testing.T, reg *clients.Registry, tokens map[string]string) {
	t.Helper()
	var cs []clients.Client
	for id, tok := range tokens {
		cs = append(cs, clients.Client{ID: id, Name: id, Kind: "claudeCode", TokenSHA256: hashOf(tok)})
	}
	if err := reg.Set(cs); err != nil {
		t.Fatal(err)
	}
}

type bearer struct{ token string }

func (b bearer) RoundTrip(r *http.Request) (*http.Response, error) {
	r = r.Clone(r.Context())
	if b.token != "" {
		r.Header.Set("Authorization", "Bearer "+b.token)
	}
	return http.DefaultTransport.RoundTrip(r)
}

func newFront(t *testing.T, fc *fakeCore) *Front {
	t.Helper()
	f := New(fc, "0.1.0")
	if err := f.Sync(context.Background()); err != nil {
		t.Fatal(err)
	}
	return f
}

func connect(t *testing.T, url, token string) (*mcp.ClientSession, error) {
	t.Helper()
	c := mcp.NewClient(&mcp.Implementation{Name: "test", Version: "0"}, nil)
	ctx, cancel := context.WithTimeout(context.Background(), 10*time.Second)
	t.Cleanup(cancel)
	return c.Connect(ctx, &mcp.StreamableClientTransport{
		Endpoint:             url,
		HTTPClient:           &http.Client{Transport: bearer{token}},
		DisableStandaloneSSE: true,
		MaxRetries:           -1,
	}, nil)
}

func TestToolsListedAsTheCoreSays(t *testing.T) {
	fc := &fakeCore{t: t}
	srv := httptest.NewServer(newFront(t, fc).Handler(registry(t, map[string]string{"c1": "tok1"})))
	defer srv.Close()
	cs, err := connect(t, srv.URL, "tok1")
	if err != nil {
		t.Fatal(err)
	}
	defer cs.Close()
	got, err := cs.ListTools(context.Background(), nil)
	if err != nil {
		t.Fatal(err)
	}
	var want struct {
		Tools []struct {
			Name        string          `json:"name"`
			InputSchema json.RawMessage `json:"inputSchema"`
		} `json:"tools"`
	}
	if err := json.Unmarshal(resultOf(t, fixture(t, "mcp.tools.list.response.json")), &want); err != nil {
		t.Fatal(err)
	}
	if len(got.Tools) != len(want.Tools) || len(want.Tools) == 0 {
		t.Fatalf("tools: got %d, want %d", len(got.Tools), len(want.Tools))
	}
	byName := map[string]*mcp.Tool{}
	for _, tl := range got.Tools {
		byName[tl.Name] = tl
	}
	for _, w := range want.Tools {
		g := byName[w.Name]
		if g == nil {
			t.Fatalf("missing tool %q", w.Name)
		}
		gb, _ := json.Marshal(g.InputSchema)
		var a, b any
		_ = json.Unmarshal(gb, &a)
		_ = json.Unmarshal(w.InputSchema, &b)
		ab, _ := json.Marshal(a)
		bb, _ := json.Marshal(b)
		if string(ab) != string(bb) {
			t.Errorf("schema of %q: got %s want %s", w.Name, ab, bb)
		}
	}
}

func TestServerInfoAndResourcesComeFromTheCore(t *testing.T) {
	fc := &fakeCore{t: t}
	srv := httptest.NewServer(newFront(t, fc).Handler(registry(t, map[string]string{"c1": "tok1"})))
	defer srv.Close()
	cs, err := connect(t, srv.URL, "tok1")
	if err != nil {
		t.Fatal(err)
	}
	defer cs.Close()
	init := cs.InitializeResult()
	var info struct {
		Name         string `json:"name"`
		Version      string `json:"version"`
		Instructions string `json:"instructions"`
	}
	_ = json.Unmarshal(resultOf(t, fixture(t, "mcp.server.info.json")), &info)
	if init.ServerInfo.Name != info.Name || init.ServerInfo.Version != info.Version || init.Instructions != info.Instructions {
		t.Fatalf("initialize: %+v vs %+v", init, info)
	}
	res, err := cs.ListResources(context.Background(), nil)
	if err != nil || len(res.Resources) != 1 || res.Resources[0].URI != "brainiac://runs" {
		t.Fatalf("resources: %v %v", res, err)
	}
	tpl, err := cs.ListResourceTemplates(context.Background(), nil)
	if err != nil || len(tpl.ResourceTemplates) != 1 {
		t.Fatalf("templates: %v %v", tpl, err)
	}
	rd, err := cs.ReadResource(context.Background(), &mcp.ReadResourceParams{URI: "brainiac://runs"})
	if err != nil || len(rd.Contents) != 1 || rd.Contents[0].Text != "[]" {
		t.Fatalf("read: %v %v", rd, err)
	}
	reads := fc.callsOf("mcp.resources.read")
	if len(reads) != 1 || !strings.Contains(string(reads[0].Params), `"client":"c1"`) {
		t.Fatalf("read params: %v", reads)
	}
}

func TestCallForwardsClientID(t *testing.T) {
	fc := &fakeCore{t: t}
	srv := httptest.NewServer(newFront(t, fc).Handler(registry(t, map[string]string{"c1": "tok1"})))
	defer srv.Close()
	cs, err := connect(t, srv.URL, "tok1")
	if err != nil {
		t.Fatal(err)
	}
	defer cs.Close()
	res, err := cs.CallTool(context.Background(), &mcp.CallToolParams{Name: "list_projects", Arguments: map[string]any{}})
	if err != nil {
		t.Fatal(err)
	}
	if res.IsError || len(res.Content) != 1 {
		t.Fatalf("result: %+v", res)
	}
	calls := fc.callsOf("mcp.tools.call")
	if len(calls) != 1 {
		t.Fatalf("calls: %v", calls)
	}
	var p map[string]any
	_ = json.Unmarshal(calls[0].Params, &p)
	if p["client"] != "c1" || p["name"] != "list_projects" {
		t.Fatalf("params: %v", p)
	}
	if strings.Contains(string(calls[0].Params), "tok1") || strings.Contains(string(calls[0].Params), hashOf("tok1")) {
		t.Fatalf("token leaked to the core: %s", calls[0].Params)
	}
}

func rawGet(t *testing.T, url, token string) int {
	t.Helper()
	req, _ := http.NewRequest("POST", url, strings.NewReader(`{"jsonrpc":"2.0","id":1,"method":"ping"}`))
	req.Header.Set("Content-Type", "application/json")
	req.Header.Set("Accept", "application/json, text/event-stream")
	if token != "" {
		req.Header.Set("Authorization", "Bearer "+token)
	}
	resp, err := http.DefaultClient.Do(req)
	if err != nil {
		t.Fatal(err)
	}
	defer resp.Body.Close()
	return resp.StatusCode
}

func TestNoTokenIs401(t *testing.T) {
	srv := httptest.NewServer(newFront(t, &fakeCore{t: t}).Handler(registry(t, map[string]string{"c1": "tok1"})))
	defer srv.Close()
	if c := rawGet(t, srv.URL, ""); c != 401 {
		t.Fatalf("no token: %d", c)
	}
	if c := rawGet(t, srv.URL, "wrong"); c != 401 {
		t.Fatalf("wrong token: %d", c)
	}
}

func TestRevokedTokenIs401(t *testing.T) {
	reg := registry(t, map[string]string{"c1": "tok1", "c2": "tok2"})
	srv := httptest.NewServer(newFront(t, &fakeCore{t: t}).Handler(reg))
	defer srv.Close()
	cs, err := connect(t, srv.URL, "tok1")
	if err != nil {
		t.Fatal(err)
	}
	defer cs.Close()
	setRegistry(t, reg, map[string]string{"c2": "tok2"})
	if _, err := cs.ListTools(context.Background(), nil); err == nil {
		t.Fatal("revoked token still served on an open session")
	}
	if c := rawGet(t, srv.URL, "tok1"); c != 401 {
		t.Fatalf("revoked: %d", c)
	}
	if c := rawGet(t, srv.URL, "tok2"); c == 401 {
		t.Fatalf("other client lost access: %d", c)
	}
}

func TestRestartedGatewayRejectsOldSessionAndAcceptsNew(t *testing.T) {
	reg := registry(t, map[string]string{"c1": "tok1"})
	var cur atomic.Pointer[http.Handler]
	set := func(h http.Handler) { cur.Store(&h) }
	set(newFront(t, &fakeCore{t: t}).Handler(reg))
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) { (*cur.Load()).ServeHTTP(w, r) }))
	defer srv.Close()
	old, err := connect(t, srv.URL, "tok1")
	if err != nil {
		t.Fatal(err)
	}
	defer old.Close()
	set(newFront(t, &fakeCore{t: t}).Handler(reg)) // il gateway riparte
	if _, err := old.ListTools(context.Background(), nil); err == nil {
		t.Fatal("old session accepted by a restarted gateway")
	}
	fresh, err := connect(t, srv.URL, "tok1")
	if err != nil {
		t.Fatal(err)
	}
	defer fresh.Close()
	if _, err := fresh.ListTools(context.Background(), nil); err != nil {
		t.Fatal(err)
	}
}

func TestTwoClientsCallInParallel(t *testing.T) {
	fc := &fakeCore{t: t}
	srv := httptest.NewServer(newFront(t, fc).Handler(registry(t, map[string]string{"c1": "tok1", "c2": "tok2"})))
	defer srv.Close()
	var wg sync.WaitGroup
	for id, tok := range map[string]string{"c1": "tok1", "c2": "tok2"} {
		cs, err := connect(t, srv.URL, tok)
		if err != nil {
			t.Fatal(err)
		}
		defer cs.Close()
		for i := 0; i < 20; i++ {
			wg.Add(1)
			go func() {
				defer wg.Done()
				sid := id + "-" + string(rune('a'+i))
				res, err := cs.CallTool(context.Background(), &mcp.CallToolParams{
					Name: "read_chat", Arguments: map[string]any{"session_id": sid},
				})
				if err != nil {
					t.Error(err)
					return
				}
				txt := res.Content[0].(*mcp.TextContent).Text
				if txt != sid+"|"+id {
					t.Errorf("got %q want %q", txt, sid+"|"+id)
				}
			}()
		}
	}
	wg.Wait()
}

func TestParityKeepsControlCharacters(t *testing.T) {
	fc := &fakeCore{t: t}
	srv := httptest.NewServer(newFront(t, fc).Handler(registry(t, map[string]string{"c1": "tok1"})))
	defer srv.Close()
	cs, err := connect(t, srv.URL, "tok1")
	if err != nil {
		t.Fatal(err)
	}
	defer cs.Close()
	const text = "nul\u0000 emoji \U0001F680 riga\r\ndue"
	res, err := cs.CallTool(context.Background(), &mcp.CallToolParams{
		Name: "read_chat", Arguments: map[string]any{"session_id": text},
	})
	if err != nil {
		t.Fatal(err)
	}
	if got := res.Content[0].(*mcp.TextContent).Text; got != text+"|c1" {
		t.Fatalf("got %q", got)
	}
}

func TestSeenSentAtMostOncePerMinutePerClient(t *testing.T) {
	fc := &fakeCore{t: t}
	f := newFront(t, fc)
	now := time.Date(2026, 11, 23, 10, 0, 0, 0, time.UTC)
	f.now = func() time.Time { return now }
	srv := httptest.NewServer(f.Handler(registry(t, map[string]string{"c1": "tok1", "c2": "tok2"})))
	defer srv.Close()
	for i := 0; i < 5; i++ {
		rawGet(t, srv.URL, "tok1")
	}
	rawGet(t, srv.URL, "tok2")
	count := func() map[string]int {
		fc.mu.Lock()
		defer fc.mu.Unlock()
		m := map[string]int{}
		for _, n := range fc.notes {
			if n.Method != "client.seen" {
				t.Fatalf("method %q", n.Method)
			}
			var p struct{ Client, At string }
			_ = json.Unmarshal(n.Params, &p)
			if p.At != "2026-11-23T10:00:00Z" && p.At != "2026-11-23T10:01:01Z" {
				t.Errorf("at %q", p.At)
			}
			m[p.Client]++
		}
		return m
	}
	if m := count(); m["c1"] != 1 || m["c2"] != 1 {
		t.Fatalf("first minute: %v", m)
	}
	now = now.Add(61 * time.Second)
	rawGet(t, srv.URL, "tok1")
	if m := count(); m["c1"] != 2 || m["c2"] != 1 {
		t.Fatalf("after 61s: %v", m)
	}
}

func TestInvalidTokenDoesNotMarkSeen(t *testing.T) {
	fc := &fakeCore{t: t}
	srv := httptest.NewServer(newFront(t, fc).Handler(registry(t, map[string]string{"c1": "tok1"})))
	defer srv.Close()
	rawGet(t, srv.URL, "nope")
	if len(fc.notes) != 0 {
		t.Fatalf("notes: %v", fc.notes)
	}
}

// badBytes rewrites the body of every request so that the marker becomes a
// byte sequence that is not valid UTF-8.
type badBytes struct{ marker string }

func (b badBytes) RoundTrip(r *http.Request) (*http.Response, error) {
	r = r.Clone(r.Context())
	r.Header.Set("Authorization", "Bearer tok1")
	if r.Body != nil {
		body, err := io.ReadAll(r.Body)
		if err != nil {
			return nil, err
		}
		body = []byte(strings.ReplaceAll(string(body), b.marker, "\xff\xfe"))
		r.Body = io.NopCloser(bytes.NewReader(body))
		r.ContentLength = int64(len(body))
	}
	return http.DefaultTransport.RoundTrip(r)
}

func TestInvalidUTF8ArgumentsAreAnswered(t *testing.T) {
	fc := &fakeCore{t: t}
	srv := httptest.NewServer(newFront(t, fc).Handler(registry(t, map[string]string{"c1": "tok1"})))
	defer srv.Close()
	c := mcp.NewClient(&mcp.Implementation{Name: "test", Version: "0"}, nil)
	ctx, cancel := context.WithTimeout(context.Background(), 10*time.Second)
	defer cancel()
	cs, err := c.Connect(ctx, &mcp.StreamableClientTransport{
		Endpoint:             srv.URL,
		HTTPClient:           &http.Client{Transport: badBytes{"BADBYTES"}},
		DisableStandaloneSSE: true,
		MaxRetries:           -1,
	}, nil)
	if err != nil {
		t.Fatal(err)
	}
	defer cs.Close()
	_, err = cs.CallTool(ctx, &mcp.CallToolParams{
		Name:      "list_projects",
		Arguments: map[string]any{"session_id": "BADBYTES"},
	})
	var je *jsonrpc.Error
	if !errors.As(err, &je) {
		t.Fatalf("want a JSON-RPC error, got %v", err)
	}
	if je.Code != jsonrpc.CodeInvalidParams || !strings.Contains(je.Message, "argomenti non validi: non sono UTF-8") {
		t.Fatalf("error: %+v", je)
	}
	if n := len(fc.callsOf("mcp.tools.call")); n != 0 {
		t.Fatalf("the core was called %d times", n)
	}
}

func TestForwardedResultsHideClientTokens(t *testing.T) {
	fc := &fakeCore{t: t}
	srv := httptest.NewServer(newFront(t, fc).Handler(registry(t, map[string]string{"c1": "tok1"})))
	defer srv.Close()
	cs, err := connect(t, srv.URL, "tok1")
	if err != nil {
		t.Fatal(err)
	}
	defer cs.Close()
	// Il finto del cuore rimanda session_id nel testo: ci si mette un token.
	secret := "bpgw_" + strings.Repeat("aB3_-", 8) + "xyz"
	if len(secret) != len("bpgw_")+43 {
		t.Fatalf("bad test token length %d", len(secret))
	}
	res, err := cs.CallTool(context.Background(), &mcp.CallToolParams{
		Name:      "read_chat",
		Arguments: map[string]any{"session_id": "prima " + secret + " dopo"},
	})
	if err != nil {
		t.Fatal(err)
	}
	out, _ := json.Marshal(res)
	if strings.Contains(string(out), secret) || strings.Contains(string(out), "bpgw_") {
		t.Fatalf("token reached the client: %s", out)
	}
	if !strings.Contains(string(out), "prima [valore nascosto: token] dopo") {
		t.Fatalf("text around the token lost: %s", out)
	}
}

func TestRedactHidesGithubTokens(t *testing.T) {
	user := "ghu_" + strings.Repeat("A1b2C3d4", 5)
	pat := "github_pat_" + strings.Repeat("x_Y9", 16)
	in := "prima " + user + " e " + pat + " dopo; ghu_corto resta"
	got := redactedText(t, in)
	want := "prima [valore nascosto: token] e [valore nascosto: token] dopo; ghu_corto resta"
	if got != want {
		t.Fatalf("got %q, want %q", got, want)
	}
}

func TestRedactLeavesOrdinaryTextAlone(t *testing.T) {
	res := &mcp.CallToolResult{Content: []mcp.Content{&mcp.TextContent{Text: "bpgw_corto e testo"}}}
	if err := redact(res); err != nil {
		t.Fatal(err)
	}
	if res.Content[0].(*mcp.TextContent).Text != "bpgw_corto e testo" {
		t.Fatalf("changed: %+v", res.Content[0])
	}
}

func TestForwardedResultsHideAgeSecretKeys(t *testing.T) {
	fc := &fakeCore{t: t}
	srv := httptest.NewServer(newFront(t, fc).Handler(registry(t, map[string]string{"c1": "tok1"})))
	defer srv.Close()
	cs, err := connect(t, srv.URL, "tok1")
	if err != nil {
		t.Fatal(err)
	}
	defer cs.Close()
	// Una chiave age finta, nel formato vero: 58 caratteri Bech32 maiuscoli.
	secret := "AGE-SECRET-KEY-1" + strings.Repeat("QPZRY9X8GF2TVDW0S3JN54KHCE6MUA7L", 2)[:58]
	res, err := cs.CallTool(context.Background(), &mcp.CallToolParams{
		Name:      "read_chat",
		Arguments: map[string]any{"session_id": "prima " + secret + " dopo"},
	})
	if err != nil {
		t.Fatal(err)
	}
	out, _ := json.Marshal(res)
	if strings.Contains(string(out), "AGE-SECRET-KEY-1") {
		t.Fatalf("age key reached the client: %s", out)
	}
	if !strings.Contains(string(out), "prima [valore nascosto: chiave age] dopo") {
		t.Fatalf("text around the key lost: %s", out)
	}
}

// leakyToken è un token di client nel formato vero (`bpgw_` e 43 caratteri).
func leakyToken() string { return "bpgw_" + strings.Repeat("aB3_-", 8) + "xyz" }

func TestResourceReadHidesSecrets(t *testing.T) {
	tok := leakyToken()
	fc := &fakeCore{t: t, override: map[string]json.RawMessage{
		"mcp.resources.read": json.RawMessage(`{"contents":[{"uri":"brainiac://runs","mimeType":"text/plain","text":"prima ` + tok + ` dopo"}]}`),
	}}
	srv := httptest.NewServer(newFront(t, fc).Handler(registry(t, map[string]string{"c1": "tok1"})))
	defer srv.Close()
	cs, err := connect(t, srv.URL, "tok1")
	if err != nil {
		t.Fatal(err)
	}
	defer cs.Close()
	res, err := cs.ReadResource(context.Background(), &mcp.ReadResourceParams{URI: "brainiac://runs"})
	if err != nil {
		t.Fatal(err)
	}
	out, _ := json.Marshal(res)
	if strings.Contains(string(out), "bpgw_") || !strings.Contains(string(out), "prima [valore nascosto: token] dopo") {
		t.Fatalf("resource read not redacted: %s", out)
	}
}

func TestResourceListAndTemplatesHideSecrets(t *testing.T) {
	tok := leakyToken()
	fc := &fakeCore{t: t, override: map[string]json.RawMessage{
		"mcp.resources.list":      json.RawMessage(`{"resources":[{"uri":"brainiac://runs","name":"runs ` + tok + `","title":"titolo ` + tok + `","description":"descr ` + tok + `","mimeType":"application/json"}]}`),
		"mcp.resources.templates": json.RawMessage(`{"resourceTemplates":[{"uriTemplate":"brainiac://chat/{id}","name":"chat ` + tok + `","title":"t ` + tok + `","description":"d ` + tok + `"}]}`),
	}}
	srv := httptest.NewServer(newFront(t, fc).Handler(registry(t, map[string]string{"c1": "tok1"})))
	defer srv.Close()
	cs, err := connect(t, srv.URL, "tok1")
	if err != nil {
		t.Fatal(err)
	}
	defer cs.Close()
	rs, err := cs.ListResources(context.Background(), nil)
	if err != nil {
		t.Fatal(err)
	}
	ts, err := cs.ListResourceTemplates(context.Background(), nil)
	if err != nil {
		t.Fatal(err)
	}
	out, _ := json.Marshal([]any{rs, ts})
	if strings.Contains(string(out), "bpgw_") {
		t.Fatalf("resource list leaked a token: %s", out)
	}
	if !strings.Contains(string(out), "titolo [valore nascosto: token]") {
		t.Fatalf("title lost: %s", out)
	}
}

func TestInitializeInstructionsHideSecrets(t *testing.T) {
	tok := leakyToken()
	fc := &fakeCore{t: t, override: map[string]json.RawMessage{
		"mcp.server.info": json.RawMessage(`{"name":"brainiacplus","version":"1.0.0","instructions":"usa ` + tok + ` con cura"}`),
	}}
	srv := httptest.NewServer(newFront(t, fc).Handler(registry(t, map[string]string{"c1": "tok1"})))
	defer srv.Close()
	cs, err := connect(t, srv.URL, "tok1")
	if err != nil {
		t.Fatal(err)
	}
	defer cs.Close()
	got := cs.InitializeResult().Instructions
	if got != "usa [valore nascosto: token] con cura" {
		t.Fatalf("instructions = %q", got)
	}
}

func TestCoreErrorMessagesHideSecrets(t *testing.T) {
	tok := leakyToken()
	for _, method := range []string{"mcp.tools.call", "mcp.resources.read"} {
		fc := &fakeCore{t: t, fail: map[string]error{method: &core.Error{Code: "boom", Message: "fallito con " + tok}}}
		srv := httptest.NewServer(newFront(t, fc).Handler(registry(t, map[string]string{"c1": "tok1"})))
		cs, err := connect(t, srv.URL, "tok1")
		if err != nil {
			t.Fatal(err)
		}
		if method == "mcp.tools.call" {
			// Un guasto del cuore arriva come risultato isError, che il
			// modello legge: anche lì il segreto è nascosto.
			var res *mcp.CallToolResult
			res, err = cs.CallTool(context.Background(), &mcp.CallToolParams{Name: "read_chat", Arguments: map[string]any{}})
			if err == nil && res.IsError && len(res.Content) == 1 {
				err = errors.New(res.Content[0].(*mcp.TextContent).Text)
			}
		} else {
			_, err = cs.ReadResource(context.Background(), &mcp.ReadResourceParams{URI: "brainiac://runs"})
		}
		cs.Close()
		srv.Close()
		if err == nil {
			t.Fatalf("%s: want an error", method)
		}
		if strings.Contains(err.Error(), "bpgw_") || !strings.Contains(err.Error(), "[valore nascosto: token]") {
			t.Fatalf("%s: error leaks: %v", method, err)
		}
	}
}

func redactedText(t *testing.T, in string) string {
	t.Helper()
	res := &mcp.CallToolResult{Content: []mcp.Content{&mcp.TextContent{Text: in}}}
	if err := redact(res); err != nil {
		t.Fatal(err)
	}
	return res.Content[0].(*mcp.TextContent).Text
}

func TestRedactPEMPrivateKeys(t *testing.T) {
	const ph = "[valore nascosto: chiave privata]"
	b64 := "MIIEvQIBADANBgkqhkiG9w0BAQEFAASCBKcwggSjAgEAAoIBAQC7"
	// Nel Go sotto, "\n" è un a capo vero e "\\n" è la coppia backslash-n di
	// una stringa JSON.
	t.Run("every private header kind, real newlines", func(t *testing.T) {
		for _, kind := range []string{"RSA PRIVATE KEY", "OPENSSH PRIVATE KEY", "PRIVATE KEY", "EC PRIVATE KEY", "ENCRYPTED PRIVATE KEY", "PGP PRIVATE KEY BLOCK"} {
			in := "prima -----BEGIN " + kind + "-----\n" + b64 + "\n" + b64 + "\n-----END " + kind + "-----\ndopo"
			if got := redactedText(t, in); got != "prima "+ph+"\ndopo" {
				t.Fatalf("%s: %q", kind, got)
			}
		}
	})
	t.Run("escaped newlines inside a JSON string", func(t *testing.T) {
		in := `{"private_key":"-----BEGIN PRIVATE KEY-----\n` + b64 + `\n` + b64 + `\n-----END PRIVATE KEY-----\n","x":1}`
		if got := redactedText(t, in); got != `{"private_key":"`+ph+`\n","x":1}` {
			t.Fatalf("%q", got)
		}
	})
	t.Run("RFC 1421 headers and a blank line", func(t *testing.T) {
		in := "-----BEGIN RSA PRIVATE KEY-----\nProc-Type: 4,ENCRYPTED\nDEK-Info: AES-128-CBC,ABCDEF\n\n" + b64 + "\n-----END RSA PRIVATE KEY-----"
		if got := redactedText(t, in); got != ph {
			t.Fatalf("%q", got)
		}
	})
	t.Run("a short last line is part of the key", func(t *testing.T) {
		in := "-----BEGIN PRIVATE KEY-----\n" + b64 + "\nabcd==\n-----END PRIVATE KEY-----\nresta"
		if got := redactedText(t, in); got != ph+"\nresta" {
			t.Fatalf("%q", got)
		}
	})
	t.Run("no END: stops after the last base64 line", func(t *testing.T) {
		in := "-----BEGIN PRIVATE KEY-----\n" + b64 + "\n" + b64 + "\nQuesto resta."
		if got := redactedText(t, in); got != ph+"\nQuesto resta." {
			t.Fatalf("%q", got)
		}
	})
	t.Run("an END of another kind is not swallowed", func(t *testing.T) {
		in := "-----BEGIN PRIVATE KEY-----\n" + b64 + "\n-----END CERTIFICATE-----"
		if got := redactedText(t, in); got != ph+"\n-----END CERTIFICATE-----" {
			t.Fatalf("%q", got)
		}
	})
	t.Run("public keys, certificates and bare headers stay", func(t *testing.T) {
		for _, in := range []string{
			"-----BEGIN PUBLIC KEY-----\n" + b64 + "\n-----END PUBLIC KEY-----",
			"-----BEGIN CERTIFICATE-----\n" + b64 + "\n-----END CERTIFICATE-----",
			"la riga -----BEGIN RSA PRIVATE KEY----- apre un blocco",
			"-----BEGIN PRIVATE KEY-----\nnon e base64!",
		} {
			if got := redactedText(t, in); got != in {
				t.Fatalf("changed %q -> %q", in, got)
			}
		}
	})
}

// deadlineRecorder è un ResponseWriter che ricorda le chiamate a
// SetWriteDeadline (http.ResponseController le trova).
type deadlineRecorder struct {
	*httptest.ResponseRecorder
	deadlines []time.Time
}

func (d *deadlineRecorder) SetWriteDeadline(t time.Time) error {
	d.deadlines = append(d.deadlines, t)
	return nil
}

func TestMCPStreamHasNoWriteDeadlineOnceAuthenticated(t *testing.T) {
	f := newFront(t, &fakeCore{t: t})
	h := f.Handler(registry(t, map[string]string{"c1": "tok1"}))
	body := `{"jsonrpc":"2.0","id":1,"method":"ping"}`
	post := func(token string) *deadlineRecorder {
		r := httptest.NewRequest("POST", "/mcp", strings.NewReader(body))
		r.Header.Set("Content-Type", "application/json")
		r.Header.Set("Accept", "application/json, text/event-stream")
		if token != "" {
			r.Header.Set("Authorization", "Bearer "+token)
		}
		w := &deadlineRecorder{ResponseRecorder: httptest.NewRecorder()}
		h.ServeHTTP(w, r)
		return w
	}
	// Senza token: 401 con un tempo massimo di scrittura.
	w := post("")
	if w.Code != http.StatusUnauthorized || len(w.deadlines) == 0 || w.deadlines[len(w.deadlines)-1].IsZero() {
		t.Fatalf("401 without a deadline: code %d deadlines %v", w.Code, w.deadlines)
	}
	// Con il token giusto: il tempo si toglie prima dello stream.
	w = post("tok1")
	if len(w.deadlines) == 0 || !w.deadlines[len(w.deadlines)-1].IsZero() {
		t.Fatalf("an authenticated stream keeps a deadline: %v", w.deadlines)
	}
}

const pemB64 = "MIIEvQIBADANBgkqhkiG9w0BAQEFAASCBKcwggSjAgEAAoIBAQC7"

func pemKey() string {
	return "-----BEGIN PRIVATE KEY-----\n" + pemB64 + "\n" + pemB64 + "\n-----END PRIVATE KEY-----"
}

// P1: una riga di intestazione PEM pendente in un testo non inghiotte la
// struttura JSON né un altro elemento.
func TestRedactPEMNeverCrossesStrings(t *testing.T) {
	res := &mcp.CallToolResult{Content: []mcp.Content{
		&mcp.TextContent{Text: "nota -----BEGIN PRIVATE KEY-----\nNote: vedi sotto"},
		&mcp.TextContent{Text: "\nInformazioniUtili per la persona"},
		&mcp.TextContent{Text: "chiave " + pemKey()},
	}}
	if err := redact(res); err != nil {
		t.Fatal(err)
	}
	if len(res.Content) != 3 {
		t.Fatalf("items = %d, want 3", len(res.Content))
	}
	want := []string{
		"nota -----BEGIN PRIVATE KEY-----\nNote: vedi sotto",
		"\nInformazioniUtili per la persona",
		"chiave [valore nascosto: chiave privata]",
	}
	for i, w := range want {
		if got := res.Content[i].(*mcp.TextContent).Text; got != w {
			t.Fatalf("item %d = %q, want %q", i, got, w)
		}
	}
}

// P2b: una chiave in `title` e una intestazione pendente in `description` non
// fanno tornare la chiave: né nel valore né dal client.
func TestResourceListKeySplitAcrossFieldsNeverReachesTheClient(t *testing.T) {
	raw, _ := json.Marshal(map[string]any{"resources": []map[string]any{{
		"uri": "brainiac://x", "description": "-----BEGIN PRIVATE KEY-----\nX: y",
		"mimeType": "application/json", "name": "n", "title": pemKey(),
	}}})
	fc := &fakeCore{t: t, override: map[string]json.RawMessage{"mcp.resources.list": raw}}
	srv := httptest.NewServer(newFront(t, fc).Handler(registry(t, map[string]string{"c1": "tok1"})))
	defer srv.Close()
	cs, err := connect(t, srv.URL, "tok1")
	if err != nil {
		t.Fatal(err)
	}
	defer cs.Close()
	rs, err := cs.ListResources(context.Background(), nil)
	if err != nil {
		t.Fatal(err)
	}
	out, _ := json.Marshal(rs)
	if strings.Contains(string(out), pemB64) {
		t.Fatalf("key reached the client: %s", out)
	}
	if rs.Resources[0].Title != "[valore nascosto: chiave privata]" {
		t.Fatalf("title = %q", rs.Resources[0].Title)
	}
}

// P2d: la stessa stringa in `name` e in `title`.
func TestRedactSameStringInTwoFields(t *testing.T) {
	T := pemKey() + "\n-----BEGIN PRIVATE KEY-----\nX: y"
	list := []*mcp.Resource{{URI: "brainiac://chat/1", Description: "d", MIMEType: "text/plain", Name: "Chat: " + T, Title: T}}
	if err := redact(&list); err != nil {
		t.Fatal(err)
	}
	out, _ := json.Marshal(list)
	if strings.Contains(string(out), pemB64) {
		t.Fatalf("key survived: %s", out)
	}
}

// Il caso quadratico: righe BEGIN con una intestazione, una dopo l'altra.
func TestRedactPEMIsLinearOnAdversarialText(t *testing.T) {
	for _, unit := range []string{
		"-----BEGIN PRIVATE KEY-----\nX: y\n",
		"-----BEGIN PRIVATE KEY-----\nX: y",
		"-----BEGIN PRIVATE KEY-----\n",
		"-----BEGIN PRIVATE KEY-----\nAAAAAAAAAAA\n",
	} {
		in := []byte(strings.Repeat(unit, (1<<20)/len(unit)))
		start := time.Now()
		out := redactPEM(in)
		if el := time.Since(start); el > 2*time.Second {
			t.Fatalf("%q: 1 MiB took %v", unit, el)
		}
		if len(out) != len(in) {
			t.Fatalf("%q: text changed", unit)
		}
	}
}

func TestRedactPEMHeaderLimits(t *testing.T) {
	const ph = "[valore nascosto: chiave privata]"
	long := strings.Repeat("v", 300)
	// Un valore troppo lungo non è una riga di intestazione: il blocco non c'è.
	in := "-----BEGIN PRIVATE KEY-----\nX: " + long + "\n" + pemB64 + "\n-----END PRIVATE KEY-----"
	if got := string(redactPEM([]byte(in))); got != in {
		t.Fatalf("long header value hid %q", got)
	}
	// Più di otto righe di intestazione: nemmeno.
	in = "-----BEGIN PRIVATE KEY-----\n" + strings.Repeat("X: y\n", 9) + pemB64 + "\n-----END PRIVATE KEY-----"
	if got := string(redactPEM([]byte(in))); got != in {
		t.Fatalf("9 headers hid %q", got)
	}
	// `-----` dentro il valore non vale.
	in = "-----BEGIN PRIVATE KEY-----\nX: a-----b\n" + pemB64 + "\n-----END PRIVATE KEY-----"
	if got := string(redactPEM([]byte(in))); got != in {
		t.Fatalf("dashes in header hid %q", got)
	}
	// Otto righe, ciascuna nei limiti, sì.
	in = "-----BEGIN PRIVATE KEY-----\n" + strings.Repeat("X: y\n", 8) + pemB64 + "\n-----END PRIVATE KEY-----"
	if got := string(redactPEM([]byte(in))); got != ph {
		t.Fatalf("8 headers: %q", got)
	}
}

// survivorOf è ciò che [out] mostra ancora di [secret]: [secret] intero se ha
// meno di 20 caratteri, altrimenti 20 caratteri di fila qualunque; "" se niente.
func survivorOf(secret, out string) string {
	const window = 20
	if len(secret) < window {
		if strings.Contains(out, secret) {
			return secret
		}
		return ""
	}
	for i := 0; i+window <= len(secret); i++ {
		if piece := secret[i : i+window]; strings.Contains(out, piece) {
			return piece
		}
	}
	return ""
}

// La regola PEM è una sola nei due strati: questi casi li legge anche il test
// Dart test/features/ai_assistant/vault/vault_privacy_pem_test.dart.
func TestRedactPEMSharedCases(t *testing.T) {
	var doc struct {
		Cases []struct {
			Name   string   `json:"name"`
			Input  string   `json:"input"`
			Hidden []string `json:"hidden"`
			Kept   []string `json:"kept"`
		} `json:"cases"`
	}
	if err := json.Unmarshal(fixture(t, "pem_cases.json"), &doc); err != nil {
		t.Fatal(err)
	}
	if len(doc.Cases) == 0 {
		t.Fatal("pem_cases.json has no cases")
	}
	for _, c := range doc.Cases {
		t.Run(c.Name, func(t *testing.T) {
			out := redactedText(t, c.Input)
			var survived []string
			for _, secret := range c.Hidden {
				if piece := survivorOf(secret, out); piece != "" {
					survived = append(survived, piece)
				}
			}
			if len(survived) > 0 {
				t.Errorf("%d of %d hidden entries survived, first %q; output %q",
					len(survived), len(c.Hidden), survived[0], out)
			}
			for _, text := range c.Kept {
				if !strings.Contains(out, text) {
					t.Errorf("lost %q: %q", text, out)
				}
			}
		})
	}
}

// M46 (revisione finale): la regola del blocco intero legge al più 64 KiB fra
// le intestazioni e la END. I testi si generano qui e nel test Dart
// (vault_privacy_pem_test.dart, «the 64 KiB limit of a whole block») allo
// stesso modo, invece di scriverli nella fixture: una chiave su una riga si
// nasconde fino al limite e non un carattere oltre (la regola delle righe vuole
// gli a capo); una chiave a righe oltre il limite si nasconde comunque, intera.
func TestRedactPEMWholeBlockLimit(t *testing.T) {
	const line = "MIIEvgIBADANBgkqhkiG9w0BAQEFAASCBKgwggSkAgEAAoIBAQBYARZG7vpT4Nl+"
	const begin, end = "-----BEGIN PRIVATE KEY-----", "-----END PRIVATE KEY-----"
	// Una chiave su una riga con un corpo, dai trattini della BEGIN alla END,
	// di length caratteri: uno spazio e 64 di base64, di seguito, e uno spazio
	// in fondo.
	oneLine := func(length int) string {
		runs := strings.Repeat(" "+line, length/(len(line)+1)+1)
		return "chiave: " + begin + runs[:length-1] + " " + end + " fine."
	}
	if got := redactedText(t, oneLine(64<<10)); got != "chiave: "+redactedPEM+" fine." {
		t.Errorf("64 KiB on one line: %.80q", got)
	}
	if over := oneLine(64<<10 + 1); redactedText(t, over) != over {
		t.Errorf("one character past it on one line: changed")
	}
	inLines := "chiave:\n" + begin + "\n" + strings.Repeat(line+"\n", 1100) + end + "\nfine."
	if len(inLines) <= 70000 {
		t.Fatalf("in lines: only %d bytes", len(inLines))
	}
	if got := redactedText(t, inLines); got != "chiave:\n"+redactedPEM+"\nfine." {
		t.Errorf("past it in lines: %.80q", got)
	}
}

// I quattro testi avversi della revisione (H7), 1 MiB ciascuno: la regola PEM
// sta ben sotto il secondo su ognuno, anche con -race.
func TestRedactPEMUnderASecondOnOneMiB(t *testing.T) {
	const line = "MIIEvgIBADANBgkqhkiG9w0BAQEFAASCBKgwggSkAgEAAoIBAQBYARZG7vpT4Nl+"
	short := line[:16]
	mib := func(unit string) string { return strings.Repeat(unit, (1<<20)/len(unit)) }
	for _, c := range []struct{ name, in string }{
		{"a chain of headers", mib("-----BEGIN PRIVATE KEY-----\nX: y")},
		{"BEGIN lines without END", mib("-----BEGIN PRIVATE KEY-----\n" + short + "\n")},
		{"one BEGIN, then base64 without END", "-----BEGIN PRIVATE KEY-----\n" + mib(line+"\n")},
		{"sparse END lines", mib(strings.Repeat("-----BEGIN PRIVATE KEY-----\n"+short+"\n", 50) +
			"-----END PRIVATE KEY-----\n")},
		{"base64 without a header", mib(line + "\n")},
	} {
		start := time.Now()
		redactPEM([]byte(c.in))
		el := time.Since(start)
		t.Logf("%s: %v", c.name, el)
		if el >= time.Second {
			t.Errorf("%s: 1 MiB took %v", c.name, el)
		}
	}
}

func TestRedactErrFailsClosed(t *testing.T) {
	old := redactValue
	redactValue = func(any) error { return errors.New("boom") }
	t.Cleanup(func() { redactValue = old })
	tok := leakyToken()
	got := redactErr(errors.New("segreto " + tok)).Error()
	if strings.Contains(got, "bpgw_") || strings.Contains(got, "segreto") {
		t.Fatalf("unfiltered error reached the client: %q", got)
	}
}
