package core

import (
	"bufio"
	"bytes"
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"math"
	"os"
	"strings"
	"sync"
	"testing"
	"time"
)

func fixture(t *testing.T, name string) map[string]any {
	t.Helper()
	b, err := os.ReadFile("../../contract/" + name)
	if err != nil {
		t.Fatal(err)
	}
	var m map[string]any
	if err := json.Unmarshal(b, &m); err != nil {
		t.Fatal(err)
	}
	return m
}

// pair collega un Conn a due pipe; il test parla dall'altra parte.
type pair struct {
	c      *Conn
	toConn *io.PipeWriter // il test scrive qui: il Conn legge
	fromC  *bufio.Reader  // il test legge qui: il Conn scrive
	cancel context.CancelFunc
	done   chan error
}

func newPair(t *testing.T, setup func(*Conn)) *pair {
	t.Helper()
	inR, inW := io.Pipe()
	outR, outW := io.Pipe()
	c := NewConn(inR, outW)
	if setup != nil {
		setup(c)
	}
	ctx, cancel := context.WithCancel(context.Background())
	p := &pair{c: c, toConn: inW, fromC: bufio.NewReaderSize(outR, 1<<20), cancel: cancel, done: make(chan error, 1)}
	go func() { p.done <- c.Run(ctx) }()
	t.Cleanup(func() { cancel(); inW.Close(); outR.Close() })
	return p
}

func (p *pair) readMsg(t *testing.T) map[string]any {
	t.Helper()
	line, err := p.fromC.ReadBytes('\n')
	if err != nil {
		t.Fatal(err)
	}
	var m map[string]any
	if err := json.Unmarshal(line, &m); err != nil {
		t.Fatalf("not JSON: %q", line)
	}
	return m
}

func (p *pair) send(t *testing.T, s string) {
	t.Helper()
	if _, err := io.WriteString(p.toConn, s+"\n"); err != nil {
		t.Fatal(err)
	}
}

func TestHelloMatchesContractFixtures(t *testing.T) {
	p := newPair(t, nil)
	type res struct {
		info CoreInfo
		err  error
	}
	ch := make(chan res, 1)
	go func() {
		i, err := Hello(context.Background(), p.c, "0.0.0-test")
		ch <- res{i, err}
	}()
	req := p.readMsg(t)
	want := fixture(t, "hello.request.json")
	id := req["id"]
	delete(req, "id")
	delete(want, "id")
	if fmt.Sprint(req) != fmt.Sprint(want) {
		t.Fatalf("request = %v, want %v", req, want)
	}
	resp := fixture(t, "hello.response.json")
	resp["id"] = id
	b, _ := json.Marshal(resp)
	p.send(t, string(b))
	r := <-ch
	if r.err != nil || r.info.Protocol != 1 || r.info.Core != "0.0.0-test" {
		t.Fatalf("got %+v, %v", r.info, r.err)
	}
}

func TestHelloRejectsOtherProtocol(t *testing.T) {
	p := newPair(t, nil)
	ch := make(chan error, 1)
	go func() { _, err := Hello(context.Background(), p.c, "x"); ch <- err }()
	req := p.readMsg(t)
	b, _ := json.Marshal(map[string]any{"jsonrpc": "2.0", "id": req["id"], "result": map[string]any{"protocol": 2, "core": "y"}})
	p.send(t, string(b))
	if err := <-ch; !errors.Is(err, ErrProtocolMismatch) {
		t.Fatalf("err = %v", err)
	}
}

func TestConnCarriesFiveMiBMessage(t *testing.T) {
	p := newPair(t, nil)
	big := strings.Repeat("a", 5<<20)
	ch := make(chan error, 1)
	var got string
	go func() { ch <- p.c.Call(context.Background(), "big", nil, &got) }()
	req := p.readMsg(t)
	b, _ := json.Marshal(map[string]any{"jsonrpc": "2.0", "id": req["id"], "result": big})
	p.send(t, string(b))
	if err := <-ch; err != nil {
		t.Fatal(err)
	}
	if got != big {
		t.Fatalf("len %d", len(got))
	}
}

func TestConnRejectsMessageOverLimit(t *testing.T) {
	line := strings.Repeat("x", MaxMessageBytes+1) + "\n" + `{"ok":true}` + "\n"
	br := bufio.NewReader(strings.NewReader(line))
	if _, err := readMessage(br, MaxMessageBytes); !errors.Is(err, ErrMessageTooLarge) {
		t.Fatalf("err = %v", err)
	}
	next, err := readMessage(br, MaxMessageBytes)
	if err != nil || string(next) != `{"ok":true}` {
		t.Fatalf("next = %q, %v", next, err)
	}
	// e il Conn vivo continua a rispondere dopo una riga troppo lunga.
	p := newPair(t, func(c *Conn) {
		c.Handle("ping", func(context.Context, json.RawMessage) (any, error) { return "pong", nil })
	})
	go io.WriteString(p.toConn, strings.Repeat("x", MaxMessageBytes+1)+"\n")
	time.Sleep(50 * time.Millisecond)
	p.send(t, `{"jsonrpc":"2.0","id":7,"method":"ping"}`)
	if m := p.readMsg(t); m["result"] != "pong" {
		t.Fatalf("got %v", m)
	}
}

func TestConcurrentCallsKeepTheirIDs(t *testing.T) {
	p := newPair(t, nil)
	const n = 50
	var wg sync.WaitGroup
	errs := make(chan error, n)
	for i := 0; i < n; i++ {
		wg.Add(1)
		go func() {
			defer wg.Done()
			var out int
			// il parametro è l'attesa; il risultato deve tornare uguale.
			i := i
			if err := p.c.Call(context.Background(), "echo", i, &out); err != nil {
				errs <- err
			} else if out != i {
				errs <- fmt.Errorf("call %d got %d", i, out)
			}
		}()
	}
	type rq struct{ id, v any }
	var reqs []rq
	for i := 0; i < n; i++ {
		m := p.readMsg(t)
		reqs = append(reqs, rq{m["id"], m["params"]})
	}
	for i := n - 1; i >= 0; i-- {
		b, _ := json.Marshal(map[string]any{"jsonrpc": "2.0", "id": reqs[i].id, "result": reqs[i].v})
		p.send(t, string(b))
	}
	wg.Wait()
	close(errs)
	for err := range errs {
		t.Error(err)
	}
}

func TestRunReturnsErrCoreGoneOnEOF(t *testing.T) {
	p := newPair(t, nil)
	callErr := make(chan error, 1)
	go func() { callErr <- p.c.Call(context.Background(), "x", nil, nil) }()
	p.readMsg(t)
	p.toConn.Close()
	if err := <-p.done; !errors.Is(err, ErrCoreGone) {
		t.Fatalf("Run = %v", err)
	}
	if err := <-callErr; !errors.Is(err, ErrCoreGone) {
		t.Fatalf("Call = %v", err)
	}
	if err := p.c.Call(context.Background(), "y", nil, nil); !errors.Is(err, ErrCoreGone) {
		t.Fatalf("late Call = %v", err)
	}
}

func TestUnknownMethodAnswersMinus32601(t *testing.T) {
	p := newPair(t, nil)
	p.send(t, `{"jsonrpc":"2.0","id":1,"method":"nope"}`)
	got := p.readMsg(t)
	want := fixture(t, "error.unknown_method.json")
	if fmt.Sprint(got) != fmt.Sprint(want) {
		t.Fatalf("got %v want %v", got, want)
	}
}

func TestHandlerErrorAndNotify(t *testing.T) {
	notified := make(chan json.RawMessage, 1)
	p := newPair(t, func(c *Conn) {
		c.Handle("fail", func(context.Context, json.RawMessage) (any, error) {
			return nil, &Error{Code: "denied", Message: "no"}
		})
		c.Handle("note", func(_ context.Context, params json.RawMessage) (any, error) {
			notified <- params
			return nil, nil
		})
	})
	p.send(t, `{"jsonrpc":"2.0","id":3,"method":"fail"}`)
	m := p.readMsg(t)
	e := m["error"].(map[string]any)
	if e["code"].(float64) != -32000 || e["message"] != "no" || e["data"].(map[string]any)["code"] != "denied" {
		t.Fatalf("got %v", m)
	}
	p.send(t, `{"jsonrpc":"2.0","method":"note","params":{"a":1}}`)
	if string(<-notified) != `{"a":1}` {
		t.Fatal("params")
	}
	// Call che riceve un errore di dominio lo restituisce come *Error.
	ch := make(chan error, 1)
	go func() { ch <- p.c.Call(context.Background(), "z", nil, nil) }()
	req := p.readMsg(t)
	b, _ := json.Marshal(map[string]any{"jsonrpc": "2.0", "id": req["id"], "error": map[string]any{"code": -32000, "message": "m", "data": map[string]any{"code": "c"}}})
	p.send(t, string(b))
	var ce *Error
	if err := <-ch; !errors.As(err, &ce) || ce.Code != "c" || ce.Message != "m" {
		t.Fatalf("err = %v", err)
	}
	// Notify scrive senza id.
	go p.c.Notify("hi", map[string]int{"x": 1})
	n := p.readMsg(t)
	if _, has := n["id"]; has || n["method"] != "hi" {
		t.Fatalf("got %v", n)
	}
}

func TestCallHonoursContext(t *testing.T) {
	p := newPair(t, nil)
	go io.Copy(io.Discard, p.fromC)
	ctx, cancel := context.WithTimeout(context.Background(), 30*time.Millisecond)
	defer cancel()
	if err := p.c.Call(ctx, "slow", nil, nil); !errors.Is(err, context.DeadlineExceeded) {
		t.Fatalf("err = %v", err)
	}
}

func TestHandlersRunInArrivalOrder(t *testing.T) {
	var mu sync.Mutex
	var order []int
	p := newPair(t, func(c *Conn) {
		c.Handle("set", func(_ context.Context, params json.RawMessage) (any, error) {
			var n int
			_ = json.Unmarshal(params, &n)
			mu.Lock()
			order = append(order, n)
			mu.Unlock()
			return n, nil
		})
	})
	const n = 200
	var sb strings.Builder
	for i := 0; i < n; i++ {
		fmt.Fprintf(&sb, `{"jsonrpc":"2.0","id":%d,"method":"set","params":%d}`+"\n", i+1, i)
	}
	go io.WriteString(p.toConn, sb.String())
	for i := 0; i < n; i++ {
		p.readMsg(t)
	}
	mu.Lock()
	defer mu.Unlock()
	for i, v := range order {
		if v != i {
			t.Fatalf("order[%d] = %d", i, v)
		}
	}
}

func TestConcurrentHandlerDoesNotBlockSequential(t *testing.T) {
	release := make(chan struct{})
	p := newPair(t, func(c *Conn) {
		c.HandleConcurrent("slow", func(ctx context.Context, _ json.RawMessage) (any, error) {
			select {
			case <-release:
			case <-ctx.Done():
			}
			return "slow", nil
		})
		c.Handle("fast", func(context.Context, json.RawMessage) (any, error) { return "fast", nil })
	})
	p.send(t, `{"jsonrpc":"2.0","id":1,"method":"slow"}`)
	p.send(t, `{"jsonrpc":"2.0","id":2,"method":"fast"}`)
	if m := p.readMsg(t); m["result"] != "fast" {
		t.Fatalf("got %v", m)
	}
	close(release)
	if m := p.readMsg(t); m["result"] != "slow" {
		t.Fatalf("got %v", m)
	}
}

func TestHandlerCanCallCoreWhileRunning(t *testing.T) {
	p := newPair(t, func(c *Conn) {
		c.Handle("ask", func(ctx context.Context, _ json.RawMessage) (any, error) {
			var out string
			err := c.Call(ctx, "inner", nil, &out)
			return out, err
		})
	})
	p.send(t, `{"jsonrpc":"2.0","id":9,"method":"ask"}`)
	inner := p.readMsg(t)
	b, _ := json.Marshal(map[string]any{"jsonrpc": "2.0", "id": inner["id"], "result": "yes"})
	p.send(t, string(b))
	if m := p.readMsg(t); m["result"] != "yes" {
		t.Fatalf("got %v", m)
	}
}

func TestUnencodableResultGetsInternalError(t *testing.T) {
	var logged bytes.Buffer
	old := stderr
	stderr = &logged
	defer func() { stderr = old }()
	p := newPair(t, func(c *Conn) {
		c.Handle("nan", func(context.Context, json.RawMessage) (any, error) {
			return map[string]any{"load": math.NaN()}, nil
		})
	})
	p.send(t, `{"jsonrpc":"2.0","id":4,"method":"nan"}`)
	m := p.readMsg(t)
	e, _ := m["error"].(map[string]any)
	if e == nil || e["message"] != "Errore interno del gateway." || e["data"].(map[string]any)["code"] != "internal" {
		t.Fatalf("got %v", m)
	}
	if !strings.HasPrefix(logged.String(), "nan: ") {
		t.Fatalf("stderr = %q", logged.String())
	}
}

func TestHandlerContextCancelledOnEOF(t *testing.T) {
	started := make(chan struct{})
	p := newPair(t, func(c *Conn) {
		c.Handle("hang", func(ctx context.Context, _ json.RawMessage) (any, error) {
			close(started)
			select {
			case <-ctx.Done():
			case <-time.After(5 * time.Second):
			}
			return nil, nil
		})
	})
	p.send(t, `{"jsonrpc":"2.0","id":1,"method":"hang"}`)
	<-started
	t0 := time.Now()
	p.toConn.Close()
	// il gestore non scrive più (la pipe di uscita non è letta): non conta.
	go io.Copy(io.Discard, p.fromC)
	if err := <-p.done; !errors.Is(err, ErrCoreGone) {
		t.Fatalf("Run = %v", err)
	}
	if d := time.Since(t0); d > time.Second {
		t.Fatalf("Run took %v", d)
	}
}

func TestRunStopsWhenContextEnds(t *testing.T) {
	p := newPair(t, nil)
	p.cancel()
	select {
	case err := <-p.done:
		if !errors.Is(err, context.Canceled) {
			t.Fatalf("Run = %v", err)
		}
	case <-time.After(time.Second):
		t.Fatal("Run still blocked after cancel")
	}
}

func TestRawErrorTextNeverOnTheWire(t *testing.T) {
	var logged bytes.Buffer
	old := stderr
	stderr = &logged
	defer func() { stderr = old }()
	p := newPair(t, func(c *Conn) {
		c.Handle("leak", func(context.Context, json.RawMessage) (any, error) {
			return nil, errors.New("secret https://x?access_token=abc")
		})
	})
	p.send(t, `{"jsonrpc":"2.0","id":5,"method":"leak"}`)
	line, err := p.fromC.ReadString('\n')
	if err != nil {
		t.Fatal(err)
	}
	if strings.Contains(line, "access_token") {
		t.Fatalf("leaked: %s", line)
	}
	var m map[string]any
	_ = json.Unmarshal([]byte(line), &m)
	e := m["error"].(map[string]any)
	if e["message"] != "Errore interno del gateway." || e["data"].(map[string]any)["code"] != "internal" {
		t.Fatalf("got %v", m)
	}
	if !strings.Contains(logged.String(), "leak: secret") {
		t.Fatalf("stderr = %q", logged.String())
	}
}

type afterReplyResult struct{ fn func() }

func (a afterReplyResult) AfterReply() { a.fn() }

func TestAfterReplyRunsAfterTheReplyIsWritten(t *testing.T) {
	for _, concurrent := range []bool{false, true} {
		called := make(chan struct{}, 1)
		h := func(context.Context, json.RawMessage) (any, error) {
			return afterReplyResult{fn: func() { called <- struct{}{} }}, nil
		}
		p := newPair(t, func(c *Conn) {
			if concurrent {
				c.HandleConcurrent("m", h)
			} else {
				c.Handle("m", h)
			}
		})
		p.send(t, `{"jsonrpc":"2.0","id":1,"method":"m"}`)
		select {
		case <-called:
			t.Fatal("AfterReply ran before the reply was consumed")
		case <-time.After(50 * time.Millisecond):
		}
		if m := p.readMsg(t); m["id"] != float64(1) {
			t.Fatalf("reply %v", m)
		}
		select {
		case <-called:
		case <-time.After(time.Second):
			t.Fatalf("AfterReply not called (concurrent=%v)", concurrent)
		}
	}
}
