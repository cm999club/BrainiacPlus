package core

import (
	"bufio"
	"bytes"
	"testing"
)

func FuzzReadMessage(f *testing.F) {
	f.Add([]byte("{\"jsonrpc\":\"2.0\"}\n"))
	f.Add([]byte("\n\n"))
	f.Add([]byte("no newline"))
	f.Fuzz(func(t *testing.T, data []byte) {
		br := bufio.NewReaderSize(bytes.NewReader(data), 16)
		for i := 0; i < len(data)+2; i++ {
			msg, err := readMessage(br, 64)
			if err == nil && len(msg) > 64 {
				t.Fatalf("message over limit: %d", len(msg))
			}
			if err != nil && err != ErrMessageTooLarge {
				return
			}
			_ = parseMessage(msg)
		}
	})
}
