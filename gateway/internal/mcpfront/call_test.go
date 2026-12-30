package mcpfront

import (
	"bytes"
	"context"
	"crypto/rand"
	"encoding/base64"
	"encoding/json"
	"errors"
	"net/http/httptest"
	"regexp"
	"strings"
	"sync"
	"testing"
	"time"

	"github.com/modelcontextprotocol/go-sdk/mcp"

	"brainiacplus/gateway/internal/core"
)

// syncBuffer è un log che più goroutine possono scrivere.
type syncBuffer struct {
	mu sync.Mutex
	b  bytes.Buffer
}

func (s *syncBuffer) Write(p []byte) (int, error) {
	s.mu.Lock()
	defer s.mu.Unlock()
	return s.b.Write(p)
}

func (s *syncBuffer) String() string {
	s.mu.Lock()
	defer s.mu.Unlock()
	return s.b.String()
}

func callOnce(t *testing.T, f *Front, name string) *mcp.CallToolResult {
	t.Helper()
	srv := httptest.NewServer(f.Handler(registry(t, map[string]string{"c1": "tok1"})))
	t.Cleanup(srv.Close)
	cs, err := connect(t, srv.URL, "tok1")
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { _ = cs.Close() })
	res, err := cs.CallTool(context.Background(), &mcp.CallToolParams{Name: name, Arguments: map[string]any{}})
	if err != nil {
		t.Fatalf("call: %v", err)
	}
	return res
}

func firstText(t *testing.T, res *mcp.CallToolResult) string {
	t.Helper()
	if len(res.Content) == 0 {
		t.Fatal("no content")
	}
	tc, ok := res.Content[0].(*mcp.TextContent)
	if !ok {
		t.Fatalf("content: %T", res.Content[0])
	}
	return tc.Text
}

// app_screenshot: il cuore manda un'ImageContent (base64 standard, come
// base64Encode di Dart) e il client la riceve uguale al byte.
func TestScreenshotImageReachesTheClientIntact(t *testing.T) {
	png := make([]byte, 3<<20)
	if _, err := rand.Read(png); err != nil {
		t.Fatal(err)
	}
	body, _ := json.Marshal(map[string]any{"content": []map[string]any{
		{"type": "image", "data": base64.StdEncoding.EncodeToString(png), "mimeType": "image/png"},
		{"type": "text", "text": "BrainiacPlus, 1600×1000 px."},
	}})
	fc := &fakeCore{t: t, override: map[string]json.RawMessage{"mcp.tools.call": body}}
	res := callOnce(t, newFront(t, fc), "list_projects")
	if res.IsError || len(res.Content) != 2 {
		t.Fatalf("result: %+v", res)
	}
	img, ok := res.Content[0].(*mcp.ImageContent)
	if !ok {
		t.Fatalf("first content: %T", res.Content[0])
	}
	if img.MIMEType != "image/png" || !bytes.Equal(img.Data, png) {
		t.Fatalf("image changed on the way (%s, %d bytes)", img.MIMEType, len(img.Data))
	}
	if tc, ok := res.Content[1].(*mcp.TextContent); !ok || !strings.Contains(tc.Text, "1600×1000") {
		t.Fatalf("second content: %+v", res.Content[1])
	}
}

// Il filtro dei segreti non scorre le immagini: uno screenshot da 3 MiB
// resta sotto i 100 ms (prima della scorciatoia: ~230 ms, e molto di più
// con -race).
func TestRedactSkipsBase64Fast(t *testing.T) {
	data := make([]byte, 3<<20)
	if _, err := rand.Read(data); err != nil {
		t.Fatal(err)
	}
	s := base64.StdEncoding.EncodeToString(data)
	start := time.Now()
	for range 10 {
		if scrubString(s) != s {
			t.Fatal("base64 changed")
		}
	}
	if d := time.Since(start) / 10; d > 100*time.Millisecond {
		t.Fatalf("scrubString on 4 MiB of base64: %v", d)
	}
}

// Ogni forma nascosta contiene uno dei byte di secretMarks: se una regola
// nuova ne avesse una senza, la scorciatoia la salterebbe.
func TestSecretMarksCoverEveryRule(t *testing.T) {
	samples := []string{
		leakyToken(),
		"ghp_" + strings.Repeat("a", 36),
		"github_pat_" + strings.Repeat("a", 60),
		"glpat-" + strings.Repeat("a", 20),
		"glpat-" + strings.Repeat("a", 32) + ".01." + strings.Repeat("b", 9),
		"age-secret-key-1" + strings.Repeat("q", 58),
		pemKey(),
	}
	for _, s := range samples {
		if scrubString(s) == s {
			t.Fatalf("sample not hidden: %.30q", s)
		}
		if !strings.ContainsAny(s, secretMarks) {
			t.Fatalf("sample without a mark: %.30q", s)
		}
	}
	for _, re := range []*regexp.Regexp{clientTokenRE, githubTokenRE, gitlabTokenRE, ageKeyRE} {
		// Il prefisso letterale di ogni regola ha un byte di secretMarks.
		prefix, _ := re.LiteralPrefix()
		src := re.String()
		if !strings.ContainsAny(prefix, secretMarks) && !strings.ContainsAny(src, secretMarks) {
			t.Fatalf("rule %s has no mark", src)
		}
	}
	if !bytes.ContainsAny(pemBegin, secretMarks) {
		t.Fatal("PEM BEGIN has no mark")
	}
}

// Un cuore chiuso (app che si riavvia) non è un errore di protocollo: il
// modello riceve un isError che dice cosa succede e cosa fare.
func TestCoreGoneIsAReadableToolError(t *testing.T) {
	fc := &fakeCore{t: t, fail: map[string]error{"mcp.tools.call": core.ErrCoreGone}}
	res := callOnce(t, newFront(t, fc), "list_projects")
	if !res.IsError || !strings.Contains(firstText(t, res), "riavviando") {
		t.Fatalf("result: %+v", res)
	}
}

// blockingCore non risponde mai a mcp.tools.call finché il contesto vive.
type blockingCore struct{ *fakeCore }

func (b blockingCore) Call(ctx context.Context, method string, params, result any) error {
	if method == "mcp.tools.call" {
		<-ctx.Done()
		return ctx.Err()
	}
	return b.fakeCore.Call(ctx, method, params, result)
}

// Un cuore bloccato non lascia il client appeso: al tempo massimo arriva un
// isError, e il log lo dice.
func TestStuckCoreTimesOut(t *testing.T) {
	f := New(blockingCore{&fakeCore{t: t}}, "0.1.0")
	if err := f.Sync(context.Background()); err != nil {
		t.Fatal(err)
	}
	f.toolTimeout = 200 * time.Millisecond
	log := &syncBuffer{}
	f.SetLog(log)
	start := time.Now()
	res := callOnce(t, f, "list_projects")
	if time.Since(start) > 5*time.Second {
		t.Fatalf("took %v", time.Since(start))
	}
	if !res.IsError || !strings.Contains(firstText(t, res), "non ha risposto entro") {
		t.Fatalf("result: %+v", res)
	}
	if !strings.Contains(log.String(), `tool "list_projects" client=c1`) || !strings.Contains(log.String(), "tempo scaduto") {
		t.Fatalf("log: %q", log.String())
	}
}

// Il log ha una riga per chiamata con client, strumento, durata ed esito, e
// mai gli argomenti né il risultato.
func TestCallLogHasNoArgumentsNorResults(t *testing.T) {
	fc := &fakeCore{t: t}
	f := newFront(t, fc)
	log := &syncBuffer{}
	f.SetLog(log)
	srv := httptest.NewServer(f.Handler(registry(t, map[string]string{"c1": "tok1"})))
	defer srv.Close()
	cs, err := connect(t, srv.URL, "tok1")
	if err != nil {
		t.Fatal(err)
	}
	defer cs.Close()
	res, err := cs.CallTool(context.Background(), &mcp.CallToolParams{
		Name: "read_chat", Arguments: map[string]any{"session_id": "segreto-negli-argomenti"},
	})
	if err != nil || res.IsError {
		t.Fatalf("call: %v %+v", err, res)
	}
	got := log.String()
	if !regexp.MustCompile(`^tool "read_chat" client=c1 \d+ ms ok\n$`).MatchString(got) {
		t.Fatalf("log line: %q", got)
	}
	if strings.Contains(got, "segreto") {
		t.Fatalf("arguments in the log: %q", got)
	}
}

// Il client che rinuncia non riceve un risultato inventato: la chiamata
// finisce con l'annullamento.
func TestClientCancelIsNotTurnedIntoAResult(t *testing.T) {
	f := New(blockingCore{&fakeCore{t: t}}, "0.1.0")
	if err := f.Sync(context.Background()); err != nil {
		t.Fatal(err)
	}
	srv := httptest.NewServer(f.Handler(registry(t, map[string]string{"c1": "tok1"})))
	defer srv.Close()
	cs, err := connect(t, srv.URL, "tok1")
	if err != nil {
		t.Fatal(err)
	}
	defer cs.Close()
	ctx, cancel := context.WithTimeout(context.Background(), 200*time.Millisecond)
	defer cancel()
	_, err = cs.CallTool(ctx, &mcp.CallToolParams{Name: "list_projects", Arguments: map[string]any{}})
	if err == nil || !errors.Is(err, context.DeadlineExceeded) && !strings.Contains(err.Error(), "context") {
		t.Fatalf("want the client's own cancellation, got %v", err)
	}
}
