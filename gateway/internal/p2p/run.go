package p2p

import (
	"bufio"
	"context"
	"encoding/json"
	"io"
	"sync"
	"time"
)

// Message è una riga del dialogo col cuore Dart, su stdin e stdout.
//
// Dentro: {"t":"offer","id","sdp"} e {"t":"close","id"}.
// Fuori: {"t":"answer","id","sdp"}, {"t":"error","id","error"} e
// {"t":"state","id","state"}.
type Message struct {
	T     string `json:"t"`
	ID    string `json:"id,omitempty"`
	SDP   string `json:"sdp,omitempty"`
	State string `json:"state,omitempty"`
	Error string `json:"error,omitempty"`
}

// Run legge le richieste da [in] finché si chiude o [ctx] finisce, e
// scrive le risposte su [out]. Alla fine chiude ogni collegamento.
func Run(ctx context.Context, in io.Reader, out io.Writer, cfg Config) error {
	var outMu sync.Mutex
	enc := json.NewEncoder(out)
	send := func(m Message) {
		outMu.Lock()
		defer outMu.Unlock()
		_ = enc.Encode(m)
	}
	userState := cfg.OnState
	cfg.OnState = func(id, state string) {
		send(Message{T: "state", ID: id, State: state})
		if userState != nil {
			userState(id, state)
		}
	}
	a := NewAnswerer(cfg)
	defer a.CloseAll()

	ctx, cancel := context.WithCancel(ctx)
	defer cancel()
	lines := make(chan []byte)
	readErr := make(chan error, 1)
	go func() {
		sc := bufio.NewScanner(in)
		sc.Buffer(make([]byte, 0, 64<<10), MaxOfferBytes*2)
		for sc.Scan() {
			line := append([]byte(nil), sc.Bytes()...)
			select {
			case lines <- line:
			case <-ctx.Done():
				return
			}
		}
		readErr <- sc.Err()
	}()

	var wg sync.WaitGroup
	defer wg.Wait()
	for {
		select {
		case <-ctx.Done():
			return nil
		case err := <-readErr:
			// stdin chiuso: l'app se n'è andata, si chiude tutto.
			return err
		case line := <-lines:
			var m Message
			if err := json.Unmarshal(line, &m); err != nil {
				send(Message{T: "error", Error: "riga non valida"})
				continue
			}
			switch m.T {
			case "offer":
				wg.Add(1)
				go func(m Message) {
					defer wg.Done()
					actx, acancel := context.WithTimeout(ctx, GatherTimeout+2*time.Second)
					defer acancel()
					sdp, err := a.Answer(actx, m.ID, m.SDP)
					if err != nil {
						send(Message{T: "error", ID: m.ID, Error: err.Error()})
						return
					}
					send(Message{T: "answer", ID: m.ID, SDP: sdp})
				}(m)
			case "close":
				a.Close(m.ID)
			default:
				send(Message{T: "error", ID: m.ID, Error: "tipo sconosciuto"})
			}
		}
	}
}
