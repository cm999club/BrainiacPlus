package bridge

import (
	"context"
	"fmt"
	"net"
	"net/http"
	"os"
	"strconv"
	"strings"
	"time"
)

// Il token parte solo su una connessione di cui si è visto il proprietario:
// ownedDialer è il DialContext del trasporto verso il gateway, quindi vale per
// ogni connessione nuova (richieste, ripetizioni, il DELETE di chiusura), non
// solo per la prima. Una connessione già aperta resta legata al suo
// interlocutore: se il gateway chiude e un altro prende la porta, la richiesta
// seguente apre una connessione nuova e passa di nuovo da qui.

const (
	loopbackHex = "0100007F" // 127.0.0.1 nella tabella: IPv4 little-endian
)

// procRetries: attese prima di ogni rilettura della tabella (circa 450 ms in
// tutto). Servono quando la riga del socket accettato non c'è ancora, o c'è ma
// con uid 0: la stretta di mano finisce prima che il gateway chiami accept() e
// finché il socket è nella coda d'accettazione il kernel può non dargli l'uid.
var procRetries = []time.Duration{
	0, 5 * time.Millisecond, 10 * time.Millisecond, 20 * time.Millisecond,
	40 * time.Millisecond, 80 * time.Millisecond, 100 * time.Millisecond,
	100 * time.Millisecond, 100 * time.Millisecond,
}

type ownedDialer struct {
	procNetTCP string
	procRead   func(path string) ([]byte, error)
}

// newOwnedTransport: trasporto HTTP verso il gateway con la connessione
// controllata, senza proxy e senza seguire l'ambiente.
func newOwnedTransport(cfg Config) *http.Transport {
	d := ownedDialer{procNetTCP: cfg.ProcNetTCP, procRead: cfg.procRead}
	return &http.Transport{
		Proxy:       nil,
		DialContext: d.dial,
		// Il gateway chiude le connessioni ferme dopo 2 minuti: chiudiamo
		// prima noi, così non riusiamo mai una connessione già chiusa.
		IdleConnTimeout: 90 * time.Second,
		// Niente HTTP/2: il gateway parla HTTP/1.1 in chiaro.
		ForceAttemptHTTP2: false,
	}
}

func (d ownedDialer) dial(ctx context.Context, _ /*network*/, addr string) (net.Conn, error) {
	conn, err := (&net.Dialer{}).DialContext(ctx, "tcp4", addr)
	if err != nil {
		return nil, err
	}
	if err := d.verify(ctx, conn); err != nil {
		_ = conn.Close() // senza aver scritto nulla
		return nil, err
	}
	return conn, nil
}

// verify cerca nella tabella il socket lato server di questa connessione
// (locale = gateway, remoto = la nostra porta, ESTABLISHED) e ne vuole l'uid
// uguale al nostro.
func (d ownedDialer) verify(ctx context.Context, conn net.Conn) error {
	local, ok1 := conn.LocalAddr().(*net.TCPAddr)
	remote, ok2 := conn.RemoteAddr().(*net.TCPAddr)
	if !ok1 || !ok2 || !remote.IP.Equal(net.IPv4(127, 0, 0, 1)) {
		return fmt.Errorf("il gateway non è su 127.0.0.1")
	}
	serverSide := fmt.Sprintf("%s:%04X", loopbackHex, remote.Port)
	clientSide := fmt.Sprintf("%s:%04X", loopbackHex, local.Port)
	read := d.procRead
	if read == nil {
		read = os.ReadFile
	}
	me := strconv.Itoa(os.Getuid())
	notSettled := false // riga trovata ma con uid 0, non ancora accettata
	for _, wait := range procRetries {
		if wait > 0 {
			select {
			case <-ctx.Done():
				return ctx.Err()
			case <-time.After(wait):
			}
		}
		b, err := read(d.procNetTCP)
		if err != nil {
			return fmt.Errorf("la tabella dei socket (%s) non si legge", d.procNetTCP)
		}
		for _, line := range strings.Split(string(b), "\n") {
			f := strings.Fields(line)
			// sl local rem st tx:rx tr:tm retrnsmt uid ...
			if len(f) < 8 || f[1] != serverSide || f[2] != clientSide || f[3] != "01" {
				continue
			}
			if f[7] == "0" && me != "0" {
				notSettled = true
				break
			}
			if f[7] != me {
				return fmt.Errorf("la porta %d è di un altro utente (uid %s, non %s)", remote.Port, f[7], me)
			}
			return nil
		}
	}
	if notSettled {
		return fmt.Errorf("la porta %d è di un altro utente (uid 0, non %s)", remote.Port, me)
	}
	return fmt.Errorf("la porta %d non risulta di questo utente", remote.Port)
}
