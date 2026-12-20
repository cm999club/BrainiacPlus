package meta

import (
	"net/http"
	"net/http/httptest"
	"net/url"
	"strings"
	"testing"
	"time"
)

func TestTransportErrorDoesNotLeakSecrets(t *testing.T) {
	// Un errore di rete include l'URL intero (con access_token=...).
	srv := httptest.NewServer(http.HandlerFunc(func(http.ResponseWriter, *http.Request) {}))
	target := srv.URL
	srv.Close() // porta chiusa: la GET fallisce a livello di trasporto

	_, err := NewHTTPClient().Get(target + "/debug_token?access_token=app-id%7Capp-secret&input_token=user-tok")
	if err == nil {
		t.Fatal("expected transport error")
	}
	err = TransportError("errore nella richiesta", err)
	for _, secret := range []string{"app-secret", "user-tok", "access_token"} {
		if strings.Contains(err.Error(), secret) {
			t.Errorf("error leaks %q: %v", secret, err)
		}
	}
}

func TestGraphErrorWithoutMessageIsNil(t *testing.T) {
	for _, body := range []map[string]any{
		{},
		{"error": "not an object"},
		{"error": map[string]any{"code": 1}},
		{"error": map[string]any{"message": ""}},
	} {
		if err := GraphError("x", body, "tok"); err != nil {
			t.Errorf("%v: expected nil, got %v", body, err)
		}
	}
}

func TestGraphErrorIgnoresEmptySecrets(t *testing.T) {
	// strings.ReplaceAll with "" would insert the mask between every rune.
	err := GraphError("x", map[string]any{"error": map[string]any{"message": "boom"}}, "", "")
	if err == nil || err.Error() != "x: boom" {
		t.Errorf("expected %q, got %v", "x: boom", err)
	}
}

func TestGraphErrorRedactsQueryEscapedSecrets(t *testing.T) {
	tok := "a b/c+d"
	msg := "bad token " + tok + " sent as " + url.QueryEscape(tok)
	err := GraphError("x", map[string]any{"error": map[string]any{"message": msg}}, tok)
	if err == nil {
		t.Fatal("expected error")
	}
	if strings.Contains(err.Error(), tok) || strings.Contains(err.Error(), url.QueryEscape(tok)) {
		t.Errorf("error leaks the token: %v", err)
	}
}

func TestGraphCallsHaveATimeout(t *testing.T) {
	if NewHTTPClient().Timeout != DefaultTimeout || DefaultTimeout <= 0 {
		t.Fatalf("client timeout = %v, want %v", NewHTTPClient().Timeout, DefaultTimeout)
	}
	release := make(chan struct{})
	srv := httptest.NewServer(http.HandlerFunc(func(http.ResponseWriter, *http.Request) {
		<-release
	}))
	defer srv.Close()
	defer close(release)
	c := NewHTTPClient()
	c.Timeout = 50 * time.Millisecond // stesso client, attesa ridotta per il test

	start := time.Now()
	_, err := c.Get(srv.URL + "/me/accounts?access_token=tok")
	if err == nil {
		t.Fatal("expected timeout error")
	}
	if elapsed := time.Since(start); elapsed > 2*time.Second {
		t.Errorf("call hung for %v", elapsed)
	}
	err = TransportError("x", err)
	if !strings.Contains(err.Error(), "in tempo") {
		t.Errorf("a timeout should be named as such: %v", err)
	}
	if strings.Contains(err.Error(), "tok") {
		t.Errorf("timeout error leaks the token: %v", err)
	}
}
