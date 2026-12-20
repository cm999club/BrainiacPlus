package clients

import (
	"context"
	"encoding/json"
	"errors"
	"os"
	"testing"

	"brainiacplus/gateway/internal/core"
)

// Stesso token e stessa impronta del test Dart (gateway_client_test.dart).
const (
	testToken = "bpgw_AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA"
	testHash  = "5da940d1e45b7b58463e432adec94808e4955ad30f3b21d60f33929609767219"
)

func TestVerifyAcceptsOnlyTheRegisteredToken(t *testing.T) {
	r := NewRegistry()
	if _, ok := r.Verify(testToken); ok {
		t.Fatal("empty registry must accept nothing")
	}
	err := r.Set([]Client{{ID: "c1", Name: "Claude Code", Kind: "claudeCode", TokenSHA256: testHash, Permissions: Permissions{SocialPublish: true}}})
	if err != nil {
		t.Fatal(err)
	}
	c, ok := r.Verify(testToken)
	if !ok || c.ID != "c1" || !c.Permissions.SocialPublish || c.Permissions.RunAgent {
		t.Fatalf("Verify(valid) = %+v, %v", c, ok)
	}
	for _, bad := range []string{"", "bpgw_", testToken + "x", testToken[:len(testToken)-1], testHash} {
		if _, ok := r.Verify(bad); ok {
			t.Errorf("Verify(%q) accepted", bad)
		}
	}
}

func TestSetRejectsBadHashAndKeepsOld(t *testing.T) {
	r := NewRegistry()
	good := []Client{{ID: "c1", TokenSHA256: testHash}}
	if err := r.Set(good); err != nil {
		t.Fatal(err)
	}
	for _, h := range []string{"", "abc", testHash[:63], testHash + "0", "G" + testHash[1:], upper(testHash)} {
		if err := r.Set([]Client{{ID: "c2", TokenSHA256: h}}); err == nil {
			t.Errorf("hash %q accepted", h)
		}
		if _, ok := r.Verify(testToken); !ok {
			t.Fatalf("old registry lost after rejecting %q", h)
		}
	}
	if err := r.Set([]Client{}); err != nil {
		t.Fatal(err)
	}
	if _, ok := r.Verify(testToken); ok {
		t.Error("empty Set must revoke everyone")
	}
}

func upper(s string) string {
	b := []byte(s)
	for i, c := range b {
		if c >= 'a' && c <= 'f' {
			b[i] = c - 32
		}
	}
	return string(b)
}

func TestHandleSetReadsContractFixture(t *testing.T) {
	raw, err := os.ReadFile("../../contract/clients.set.json")
	if err != nil {
		t.Fatal(err)
	}
	var req struct {
		Params json.RawMessage `json:"params"`
	}
	if err := json.Unmarshal(raw, &req); err != nil {
		t.Fatal(err)
	}
	r := NewRegistry()
	if _, err := r.HandleSet(context.Background(), req.Params); err != nil {
		t.Fatal(err)
	}
	c, ok := r.Verify(testToken)
	if !ok || c.Name != "Claude Code" || c.Kind != "claudeCode" || !c.Permissions.SocialPublish {
		t.Fatalf("fixture client = %+v, %v", c, ok)
	}
}

func TestHandleSetMalformedIsBadRequest(t *testing.T) {
	r := NewRegistry()
	for _, p := range []string{"", "null", "[]", `{"clients":"x"}`, `{"clients":[{"id":"a","tokenSha256":"zz"}]}`} {
		_, err := r.HandleSet(context.Background(), json.RawMessage(p))
		var ce *core.Error
		if !errors.As(err, &ce) || ce.Code != "badRequest" {
			t.Errorf("params %q: err = %v, want badRequest", p, err)
		}
	}
}
