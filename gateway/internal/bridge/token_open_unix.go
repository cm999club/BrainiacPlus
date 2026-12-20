//go:build unix

package bridge

import (
	"os"
	"syscall"
)

// openToken apre il file del token senza seguire link e senza bloccarsi su
// una FIFO.
func openToken(path string) (*os.File, error) {
	return os.OpenFile(path, os.O_RDONLY|syscall.O_NOFOLLOW|syscall.O_NONBLOCK, 0)
}

// tokenPlatformRefusal: sui sistemi unix il controllo di lstat e dei bit
// 0600 vale, quindi nessun rifiuto.
func tokenPlatformRefusal() error { return nil }
