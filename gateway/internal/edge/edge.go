// Package edge è il bordo HTTP del gateway: solo loopback, con le guardie di
// Host e Origin e i limiti di intestazioni e corpo.
package edge

import (
	"errors"
	"fmt"
	"net"
	"net/http"
	"syscall"
	"time"
)

// ErrPortBusy: la porta è già occupata.
var ErrPortBusy = errors.New("port busy")

// ListenLoopback ascolta sempre e solo su 127.0.0.1:<port>.
func ListenLoopback(port int) (net.Listener, error) {
	l, err := net.Listen("tcp4", fmt.Sprintf("127.0.0.1:%d", port))
	if err != nil {
		if errors.Is(err, syscall.EADDRINUSE) {
			return nil, ErrPortBusy
		}
		return nil, err
	}
	return l, nil
}

// Guard rifiuta le richieste con Host diverso da 127.0.0.1:<port> (421) e
// quelle con un header Origin (403): difesa dal DNS rebinding e dalle pagine
// web. «localhost» non basta: può risolvere su ::1, dove sta un altro programma.
func Guard(port int, next http.Handler) http.Handler {
	a := fmt.Sprintf("127.0.0.1:%d", port)
	return http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if r.Host != a {
			msg := "misdirected request"
			if r.Host == fmt.Sprintf("localhost:%d", port) {
				msg = fmt.Sprintf("Usa http://%s: localhost può finire su un altro programma (IPv6).", a)
			}
			http.Error(w, msg, http.StatusMisdirectedRequest)
			return
		}
		if _, ok := r.Header["Origin"]; ok {
			http.Error(w, "forbidden", http.StatusForbidden)
			return
		}
		next.ServeHTTP(w, r)
	})
}

// HealthWriteTimeout è il tempo massimo per scrivere una risposta a un client
// senza token (/health, 421, 403, 401, 404, 405).
const HealthWriteTimeout = 5 * time.Second

// WithWriteDeadline dà a ogni risposta di next un tempo massimo di scrittura:
// un client che manda richieste in pipeline e non legge le risposte non tiene
// ferma la connessione. Si mette su ogni risposta che un client senza token può
// ottenere; lo stream SSE di /mcp lo toglie con WithoutWriteDeadline.
func WithWriteDeadline(d time.Duration, next http.Handler) http.Handler {
	return http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		_ = http.NewResponseController(w).SetWriteDeadline(time.Now().Add(d))
		next.ServeHTTP(w, r)
	})
}

// WithoutWriteDeadline toglie il tempo massimo di scrittura messo più in alto:
// serve a /mcp una volta passato il bearer, perché lo stream SSE resta aperto.
func WithoutWriteDeadline(next http.Handler) http.Handler {
	return http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		_ = http.NewResponseController(w).SetWriteDeadline(time.Time{})
		next.ServeHTTP(w, r)
	})
}

// MaxBodyBytes è il tetto del corpo di una richiesta (1 MiB).
const MaxBodyBytes = 1 << 20

// NewServer costruisce il server con i limiti del gateway.
func NewServer(h http.Handler) *http.Server {
	limited := http.MaxBytesHandler(h, MaxBodyBytes)
	return &http.Server{
		// Ogni risposta ha un tempo massimo di scrittura (anche 413, 421, 403,
		// 404, 405): chi non ha il token non tiene ferma la connessione. /mcp
		// lo toglie dopo il bearer, per lo stream.
		Handler: WithWriteDeadline(HealthWriteTimeout, http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
			if r.ContentLength > MaxBodyBytes {
				http.Error(w, "request body too large", http.StatusRequestEntityTooLarge)
				return
			}
			limited.ServeHTTP(w, r)
		})),
		// `OPTIONS *` andrebbe al gestore interno di net/http, fuori da Guard e
		// dal tempo massimo di scrittura: lo si manda al nostro gestore.
		DisableGeneralOptionsHandler: true,
		ReadHeaderTimeout:            5 * time.Second,
		// Niente WriteTimeout: lo stream SSE di /mcp resta aperto.
		ReadTimeout:    10 * time.Second,
		IdleTimeout:    2 * time.Minute,
		MaxHeaderBytes: 16 << 10,
	}
}
