//go:build !unix

package bridge

import (
	"errors"
	"path/filepath"
	"testing"
)

// Fuori dai sistemi unix il ponte rifiuta il token prima di guardarlo.
func TestReadTokenRefusedOffUnix(t *testing.T) {
	_, err := readToken(filepath.Join(t.TempDir(), "claude-code.token"))
	if !errors.Is(err, errTokenUnsupported) {
		t.Fatalf("err = %v", err)
	}
}
