// Package core è il canale JSON-RPC 2.0 fra il gateway e il cuore Dart:
// una riga JSON per messaggio su stdin/stdout del processo figlio, richieste
// in entrambe le direzioni.
package core

import (
	"bufio"
	"bytes"
	"context"
	"encoding/json"
	"errors"
	"io"
	"os"
	"strings"
	"sync"
)

const (
	// ProtocolVersion è la versione del contratto interno.
	ProtocolVersion = 1
	// MaxMessageBytes è il tetto di una riga (16 MiB).
	MaxMessageBytes = 16 << 20

	codeDomain        = -32000
	codeMethodMissing = -32601
	codeParse         = -32700
	codeInvalid       = -32600
)

var (
	// ErrCoreGone: il canale col cuore è chiuso.
	ErrCoreGone = errors.New("core: channel closed")
	// ErrMessageTooLarge: una riga oltre MaxMessageBytes (scartata).
	ErrMessageTooLarge = errors.New("core: message exceeds limit")
)

// Error è un errore di dominio. Sul filo:
// {"code":-32000,"message":Message,"data":{"code":Code}}.
type Error struct {
	Code    string
	Message string
}

func (e *Error) Error() string { return e.Code + ": " + e.Message }

// Messaggi fissi degli errori che non portano mai testo grezzo sul filo.
const (
	codeInternal       = "internal"
	codeTooLarge       = "tooLarge"
	messageInternal    = "Errore interno del gateway."
	messageTooLargeMsg = "Messaggio troppo grande per il canale interno."
)

// stderr riceve il testo grezzo degli errori interni (una riga per errore).
var stderr io.Writer = os.Stderr

func logInternal(method string, err error) {
	line := strings.NewReplacer("\r", " ", "\n", " ").Replace(err.Error())
	_, _ = io.WriteString(stderr, method+": "+line+"\n")
}

// Se il risultato di un gestore implementa AfterReply(), Conn lo chiama subito
// dopo aver scritto la risposta (mai se la scrittura è fallita).

// Handler serve una richiesta o notifica del cuore.
type Handler func(ctx context.Context, params json.RawMessage) (any, error)

type wireError struct {
	Code    int    `json:"code"`
	Message string `json:"message"`
	Data    *struct {
		Code string `json:"code"`
	} `json:"data,omitempty"`
}

type incoming struct {
	ID     json.RawMessage `json:"id"`
	Method string          `json:"method"`
	Params json.RawMessage `json:"params"`
	Result json.RawMessage `json:"result"`
	Error  *wireError      `json:"error"`
}

type reply struct {
	result json.RawMessage
	err    error
}

// Conn è un canale JSON-RPC bidirezionale.
type Conn struct {
	r  io.Reader
	br *bufio.Reader

	wmu sync.Mutex
	w   io.Writer

	mu       sync.Mutex
	next     int64
	pending  map[int64]chan reply
	handlers map[string]handlerEntry
	gone     bool

	qmu   sync.Mutex
	queue []func()
	wake  chan struct{}
}

// NewConn lega un Conn a un lettore e a uno scrittore.
func NewConn(r io.Reader, w io.Writer) *Conn {
	return &Conn{
		r:        r,
		br:       bufio.NewReaderSize(r, 64<<10),
		wake:     make(chan struct{}, 1),
		w:        w,
		pending:  map[int64]chan reply{},
		handlers: map[string]handlerEntry{},
	}
}

type handlerEntry struct {
	h          Handler
	concurrent bool
}

// Handle registra il gestore di un metodo; da chiamare prima di Run. Tutti i
// gestori registrati con Handle girano uno alla volta, nell'ordine di arrivo,
// su un solo goroutine; Run intanto continua a leggere e a consegnare le
// risposte, quindi un gestore può a sua volta chiamare il cuore con Call.
func (c *Conn) Handle(method string, h Handler) {
	c.mu.Lock()
	c.handlers[method] = handlerEntry{h: h}
	c.mu.Unlock()
}

// HandleConcurrent registra un gestore che gira in un goroutine proprio a
// ogni richiesta, fuori dalla coda ordinata di Handle: per i metodi lenti che
// non devono trattenere gli altri. Nessuna garanzia d'ordine.
func (c *Conn) HandleConcurrent(method string, h Handler) {
	c.mu.Lock()
	c.handlers[method] = handlerEntry{h: h, concurrent: true}
	c.mu.Unlock()
}

func (c *Conn) enqueue(f func()) {
	c.qmu.Lock()
	c.queue = append(c.queue, f)
	c.qmu.Unlock()
	select {
	case c.wake <- struct{}{}:
	default:
	}
}

func (c *Conn) worker(ctx context.Context) {
	for {
		c.qmu.Lock()
		var f func()
		if len(c.queue) > 0 && ctx.Err() == nil {
			f = c.queue[0]
			c.queue[0] = nil
			c.queue = c.queue[1:]
		}
		c.qmu.Unlock()
		if f != nil {
			f()
			continue
		}
		select {
		case <-c.wake:
		case <-ctx.Done():
			return
		}
	}
}

// readMessage legge una riga, al massimo max byte. Una riga più lunga è
// scartata per intero e torna ErrMessageTooLarge: la lettura successiva parte
// dalla riga dopo. A fine flusso, i byte senza newline finale sono ancora un
// messaggio.
func readMessage(br *bufio.Reader, max int) ([]byte, error) {
	var buf []byte
	tooBig := false
	for {
		chunk, err := br.ReadSlice('\n')
		if !tooBig {
			if len(buf)+len(chunk) > max+1 { // +1: il newline
				tooBig = true
				buf = nil
			} else {
				buf = append(buf, chunk...)
			}
		}
		if err == bufio.ErrBufferFull {
			continue
		}
		if err != nil {
			if err == io.EOF && !tooBig && len(bytes.TrimSpace(buf)) > 0 {
				return finishLine(buf, max)
			}
			return nil, err
		}
		if tooBig {
			return nil, ErrMessageTooLarge
		}
		return finishLine(buf, max)
	}
}

func finishLine(buf []byte, max int) ([]byte, error) {
	line := bytes.TrimRight(buf, "\r\n")
	if len(line) > max {
		return nil, ErrMessageTooLarge
	}
	return line, nil
}

func parseMessage(b []byte) *incoming {
	var m incoming
	if err := json.Unmarshal(b, &m); err != nil {
		return nil
	}
	return &m
}

func (c *Conn) write(v any) error {
	b, err := json.Marshal(v)
	if err != nil {
		return err
	}
	if len(b) > MaxMessageBytes {
		return ErrMessageTooLarge
	}
	b = append(b, '\n')
	c.wmu.Lock()
	defer c.wmu.Unlock()
	if _, err := c.w.Write(b); err != nil {
		return errors.Join(ErrCoreGone, err)
	}
	return nil
}

type request struct {
	JSONRPC string `json:"jsonrpc"`
	ID      *int64 `json:"id,omitempty"`
	Method  string `json:"method"`
	Params  any    `json:"params,omitempty"`
}

// Call invia una richiesta e aspetta la risposta; un errore del cuore torna
// come *Error.
func (c *Conn) Call(ctx context.Context, method string, params, result any) error {
	ch := make(chan reply, 1)
	c.mu.Lock()
	if c.gone {
		c.mu.Unlock()
		return ErrCoreGone
	}
	c.next++
	id := c.next
	c.pending[id] = ch
	c.mu.Unlock()
	drop := func() {
		c.mu.Lock()
		delete(c.pending, id)
		c.mu.Unlock()
	}
	if err := c.write(request{JSONRPC: "2.0", ID: &id, Method: method, Params: params}); err != nil {
		drop()
		return err
	}
	select {
	case r := <-ch:
		if r.err != nil {
			return r.err
		}
		if result != nil && len(r.result) > 0 {
			return json.Unmarshal(r.result, result)
		}
		return nil
	case <-ctx.Done():
		drop()
		return ctx.Err()
	}
}

// Notify invia una notifica (senza id, senza risposta).
func (c *Conn) Notify(method string, params any) error {
	return c.write(request{JSONRPC: "2.0", Method: method, Params: params})
}

// Run legge fino alla fine del flusso o di ctx. A flusso chiuso torna
// ErrCoreGone e fa fallire le chiamate in sospeso; se ctx finisce prima,
// chiude il lettore (se è un io.Closer) e torna ctx.Err(). In ogni caso il
// ctx dei gestori viene annullato prima di aspettarli.
func (c *Conn) Run(ctx context.Context) error {
	parent := ctx
	ctx, cancel := context.WithCancel(parent)
	var wg sync.WaitGroup
	wg.Add(1)
	go func() {
		defer wg.Done()
		c.worker(ctx)
	}()
	stop := make(chan struct{})
	wg.Add(1)
	go func() {
		defer wg.Done()
		select {
		case <-parent.Done():
			if cl, ok := c.r.(io.Closer); ok {
				_ = cl.Close()
			}
		case <-stop:
		}
	}()
	defer func() {
		close(stop)
		cancel()
		wg.Wait()
	}()
	for {
		line, err := readMessage(c.br, MaxMessageBytes)
		if errors.Is(err, ErrMessageTooLarge) {
			continue
		}
		if err != nil {
			c.shutdown()
			if parent.Err() != nil {
				return parent.Err()
			}
			return ErrCoreGone
		}
		if len(bytes.TrimSpace(line)) == 0 {
			continue
		}
		m := parseMessage(line)
		if m == nil {
			c.enqueue(func() { _ = c.write(errorResponse(json.RawMessage("null"), codeParse, "parse error", "")) })
			continue
		}
		switch {
		case m.Method != "":
			c.mu.Lock()
			e := c.handlers[m.Method]
			c.mu.Unlock()
			if e.concurrent {
				wg.Add(1)
				go func() {
					defer wg.Done()
					c.serve(ctx, m, e.h)
				}()
			} else {
				c.enqueue(func() { c.serve(ctx, m, e.h) })
			}
		case len(m.ID) > 0:
			c.deliver(m)
		default:
			c.enqueue(func() { _ = c.write(errorResponse(json.RawMessage("null"), codeInvalid, "invalid request", "")) })
		}
	}
}

func (c *Conn) shutdown() {
	c.mu.Lock()
	c.gone = true
	pend := c.pending
	c.pending = map[int64]chan reply{}
	c.mu.Unlock()
	for _, ch := range pend {
		ch <- reply{err: ErrCoreGone}
	}
}

func (c *Conn) deliver(m *incoming) {
	var id int64
	if json.Unmarshal(m.ID, &id) != nil {
		return
	}
	c.mu.Lock()
	ch, ok := c.pending[id]
	delete(c.pending, id)
	c.mu.Unlock()
	if !ok {
		return
	}
	if m.Error != nil {
		e := &Error{Message: m.Error.Message}
		if m.Error.Data != nil {
			e.Code = m.Error.Data.Code
		}
		ch <- reply{err: e}
		return
	}
	ch <- reply{result: m.Result}
}

func errorResponse(id json.RawMessage, code int, msg, domain string) map[string]any {
	e := map[string]any{"code": code, "message": msg}
	if domain != "" {
		e["data"] = map[string]string{"code": domain}
	}
	return map[string]any{"jsonrpc": "2.0", "id": id, "error": e}
}

func (c *Conn) serve(ctx context.Context, m *incoming, h Handler) {
	notification := len(m.ID) == 0
	if h == nil {
		if !notification {
			_ = c.write(errorResponse(m.ID, codeMethodMissing, "unknown method", "unknownMethod"))
		}
		return
	}
	res, err := h(ctx, m.Params)
	if notification {
		if err != nil {
			logInternal(m.Method, err)
		}
		return
	}
	if err != nil {
		var ce *Error
		if !errors.As(err, &ce) {
			logInternal(m.Method, err)
			ce = &Error{Code: codeInternal, Message: messageInternal}
		}
		_ = c.write(errorResponse(m.ID, codeDomain, ce.Message, ce.Code))
		return
	}
	if res == nil {
		res = struct{}{}
	}
	werr := c.write(map[string]any{"jsonrpc": "2.0", "id": m.ID, "result": res})
	if werr == nil {
		if a, ok := res.(interface{ AfterReply() }); ok {
			a.AfterReply()
		}
		return
	}
	if errors.Is(werr, ErrCoreGone) {
		return
	}
	logInternal(m.Method, werr)
	if errors.Is(werr, ErrMessageTooLarge) {
		_ = c.write(errorResponse(m.ID, codeDomain, messageTooLargeMsg, codeTooLarge))
		return
	}
	_ = c.write(errorResponse(m.ID, codeDomain, messageInternal, codeInternal))
}
