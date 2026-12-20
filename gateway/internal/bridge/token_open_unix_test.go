//go:build unix

package bridge

import (
	"path/filepath"
	"strings"
	"syscall"
	"testing"
	"time"
)

func TestReadTokenRefusesAFifoWithoutHanging(t *testing.T) {
	p := filepath.Join(t.TempDir(), "claude-code.token")
	if err := syscall.Mkfifo(p, 0o600); err != nil {
		t.Fatal(err)
	}
	done := make(chan error, 1)
	go func() { _, err := readToken(p); done <- err }()
	select {
	case err := <-done:
		if err == nil || !strings.Contains(err.Error(), "file normale") {
			t.Fatalf("err = %v", err)
		}
	case <-time.After(2 * time.Second):
		t.Fatal("readToken hangs on a FIFO")
	}
}
