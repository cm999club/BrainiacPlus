// Package meta raccoglie gli aiuti sicuri per parlare con la Graph API di Meta:
// errori senza segreti e un client con timeout.
package meta

import (
	"errors"
	"fmt"
	"net/http"
	"net/url"
	"strings"
	"time"
)

// DefaultTimeout limita ogni chiamata a Graph: senza, il client di
// default di net/http aspetta per sempre.
const DefaultTimeout = 15 * time.Second

// NewHTTPClient dà un client con DefaultTimeout (mai http.DefaultClient,
// che non ha timeout).
func NewHTTPClient() *http.Client {
	return &http.Client{Timeout: DefaultTimeout}
}

// TransportError toglie l'URL da un errore di rete. *url.Error lo stampa
// intero, query string compresa, e lì viaggiano i token.
func TransportError(what string, err error) error {
	var uerr *url.Error
	if errors.As(err, &uerr) {
		if uerr.Timeout() {
			return fmt.Errorf("%s: Facebook non ha risposto in tempo", what)
		}
		return fmt.Errorf("%s: %v", what, uerr.Err)
	}
	return fmt.Errorf("%s: %v", what, err)
}

// GraphError riporta error.message di una risposta Graph togliendo i
// segreti passati: Graph a volte cita il token nel messaggio.
// Restituisce nil se non c'è errore.
func GraphError(what string, body map[string]any, secrets ...string) error {
	e, ok := body["error"].(map[string]any)
	if !ok {
		return nil
	}
	msg, _ := e["message"].(string)
	if msg == "" {
		return nil
	}
	return fmt.Errorf("%s: %s", what, Redact(msg, secrets...))
}

// Redact sostituisce in msg ogni segreto, sia letterale sia nella forma
// query-escaped con cui viaggia negli URL. I segreti vuoti sono saltati:
// ReplaceAll con "" inserirebbe la maschera fra ogni carattere.
func Redact(msg string, secrets ...string) string {
	for _, s := range secrets {
		if s == "" {
			continue
		}
		msg = strings.ReplaceAll(msg, s, "[redacted]")
		if q := url.QueryEscape(s); q != s {
			msg = strings.ReplaceAll(msg, q, "[redacted]")
		}
	}
	return msg
}
