package edge

import (
	"bufio"
	"errors"
	"io"
	"net"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"
	"time"
)

func TestListenLoopbackRefusesBusyPort(t *testing.T) {
	l, err := ListenLoopback(0)
	if err != nil {
		t.Fatal(err)
	}
	defer l.Close()
	port := l.Addr().(*net.TCPAddr).Port
	if _, err := ListenLoopback(port); !errors.Is(err, ErrPortBusy) {
		t.Fatalf("got %v, want ErrPortBusy", err)
	}
}

func guarded(port int) http.Handler {
	return Guard(port, http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		w.WriteHeader(http.StatusNoContent)
	}))
}

func TestGuardRejectsForeignHost(t *testing.T) {
	r := httptest.NewRequest("GET", "/", nil)
	r.Host = "evil.example:9466"
	w := httptest.NewRecorder()
	guarded(9466).ServeHTTP(w, r)
	if w.Code != http.StatusMisdirectedRequest {
		t.Fatalf("code %d", w.Code)
	}
	r = httptest.NewRequest("GET", "/", nil)
	r.Host = "127.0.0.1:9466"
	w = httptest.NewRecorder()
	guarded(9466).ServeHTTP(w, r)
	if w.Code != http.StatusNoContent {
		t.Fatalf("127.0.0.1: code %d", w.Code)
	}
}

func TestGuardRefusesLocalhost(t *testing.T) {
	r := httptest.NewRequest("GET", "/", nil)
	r.Host = "localhost:9466"
	w := httptest.NewRecorder()
	guarded(9466).ServeHTTP(w, r)
	if w.Code != http.StatusMisdirectedRequest {
		t.Fatalf("code %d", w.Code)
	}
	want := "Usa http://127.0.0.1:9466: localhost può finire su un altro programma (IPv6)."
	if !strings.Contains(w.Body.String(), want) {
		t.Fatalf("body %q", w.Body.String())
	}
}

func TestServerHasReadAndIdleTimeouts(t *testing.T) {
	srv := NewServer(http.NotFoundHandler())
	if srv.ReadTimeout != 10*time.Second || srv.IdleTimeout != 2*time.Minute {
		t.Fatalf("read %v idle %v", srv.ReadTimeout, srv.IdleTimeout)
	}
	if srv.WriteTimeout != 0 {
		t.Fatalf("write timeout %v would cut the SSE stream", srv.WriteTimeout)
	}
}

func TestGuardRejectsOrigin(t *testing.T) {
	r := httptest.NewRequest("GET", "/", nil)
	r.Host = "127.0.0.1:9466"
	r.Header.Set("Origin", "http://evil.example")
	w := httptest.NewRecorder()
	guarded(9466).ServeHTTP(w, r)
	if w.Code != http.StatusForbidden {
		t.Fatalf("code %d", w.Code)
	}
}

func TestBodyOverOneMiBIs413(t *testing.T) {
	ran := false
	h := http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		ran = true
		w.WriteHeader(http.StatusNoContent)
	})
	srv := NewServer(h)
	if srv.ReadHeaderTimeout.Seconds() != 5 || srv.MaxHeaderBytes != 16<<10 {
		t.Fatal("limits not set")
	}
	ts := httptest.NewServer(srv.Handler)
	defer ts.Close()
	resp, err := http.Post(ts.URL, "application/json", strings.NewReader(strings.Repeat("a", 1<<20+1)))
	if err != nil {
		t.Fatal(err)
	}
	resp.Body.Close()
	if resp.StatusCode != http.StatusRequestEntityTooLarge || ran {
		t.Fatalf("code %d, handler ran %v", resp.StatusCode, ran)
	}
	resp, err = http.Post(ts.URL, "application/json", strings.NewReader("ok"))
	if err != nil {
		t.Fatal(err)
	}
	resp.Body.Close()
	if resp.StatusCode != http.StatusNoContent {
		t.Fatalf("code %d", resp.StatusCode)
	}
}

func TestChunkedBodyOverLimitFailsReading(t *testing.T) {
	var readErr error
	h := http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		_, readErr = io.Copy(io.Discard, r.Body)
	})
	ts := httptest.NewServer(NewServer(h).Handler)
	defer ts.Close()
	body := io.NopCloser(strings.NewReader(strings.Repeat("a", 1<<20+1)))
	req, _ := http.NewRequest("POST", ts.URL, body) // length unknown: chunked
	resp, err := http.DefaultClient.Do(req)
	if err == nil {
		resp.Body.Close()
	}
	if readErr == nil {
		t.Fatal("handler read an over-limit chunked body without error")
	}
}

// Un client che manda richieste /health in pipeline e non legge mai le risposte
// non tiene ferma la connessione: il tempo di scrittura la chiude.
func TestHealthWriteDeadlineClosesAPinnedConnection(t *testing.T) {
	big := strings.Repeat("x", 64<<10)
	h := WithWriteDeadline(300*time.Millisecond, http.HandlerFunc(func(w http.ResponseWriter, _ *http.Request) {
		_, _ = io.WriteString(w, big)
	}))
	srv := NewServer(h)
	closed := make(chan struct{}, 1)
	srv.ConnState = func(_ net.Conn, s http.ConnState) {
		if s == http.StateClosed {
			select {
			case closed <- struct{}{}:
			default:
			}
		}
	}
	ln, err := net.Listen("tcp4", "127.0.0.1:0")
	if err != nil {
		t.Fatal(err)
	}
	go func() { _ = srv.Serve(ln) }()
	t.Cleanup(func() { _ = srv.Close() })

	c, err := net.Dial("tcp4", ln.Addr().String())
	if err != nil {
		t.Fatal(err)
	}
	defer c.Close()
	_ = c.(*net.TCPConn).SetReadBuffer(4096)
	req := "GET /health HTTP/1.1\r\nHost: 127.0.0.1\r\n\r\n"
	_ = c.SetWriteDeadline(time.Now().Add(2 * time.Second))
	_, _ = io.WriteString(c, strings.Repeat(req, 400)) // mai letto: il server resta bloccato in scrittura
	select {
	case <-closed:
	case <-time.After(5 * time.Second):
		t.Fatal("the server kept a connection pinned by a client that never reads")
	}
}

func TestWriteDeadlineLeavesAStreamingHandlerAloneOutsideHealth(t *testing.T) {
	// NewServer non ha un WriteTimeout globale: lo stream di /mcp non cambia.
	if NewServer(http.NotFoundHandler()).WriteTimeout != 0 {
		t.Fatal("WriteTimeout would cut the MCP SSE stream")
	}
}

// `OPTIONS *` non passa dal gestore interno di net/http (fuori da Guard e dal
// tempo massimo di scrittura): arriva a Guard, che la rifiuta per l'Host.
func TestOptionsStarGoesThroughGuard(t *testing.T) {
	ln, err := ListenLoopback(0)
	if err != nil {
		t.Fatal(err)
	}
	port := ln.Addr().(*net.TCPAddr).Port
	srv := NewServer(Guard(port, http.NotFoundHandler()))
	go srv.Serve(ln)
	defer srv.Close()
	c, err := net.Dial("tcp", ln.Addr().String())
	if err != nil {
		t.Fatal(err)
	}
	defer c.Close()
	_ = c.SetDeadline(time.Now().Add(3 * time.Second))
	if _, err := c.Write([]byte("OPTIONS * HTTP/1.1\r\nHost: evil.example\r\n\r\n")); err != nil {
		t.Fatal(err)
	}
	resp, err := http.ReadResponse(bufio.NewReader(c), nil)
	if err != nil {
		t.Fatal(err)
	}
	if resp.StatusCode != http.StatusMisdirectedRequest {
		t.Fatalf("OPTIONS * with a foreign Host: %d, want 421", resp.StatusCode)
	}
}
