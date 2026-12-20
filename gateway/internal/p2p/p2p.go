// Package p2p è il lato computer della strada diretta fra telefono e PC
// (tappa 3 di «collegare i telefoni senza Tailscale»).
//
// Il telefono manda un'offerta WebRTC dentro la sua sessione TLS già
// autenticata (token e impronta del certificato); qui si risponde, e ogni
// canale dati che il telefono apre diventa una connessione TCP verso la
// porta dei telefoni sul loopback, come fa il punto d'incontro. Dentro il
// canale viaggiano gli stessi byte TLS: il pinning resta da capo a capo, e
// questo pacchetto non vede mai il traffico in chiaro.
//
// Niente TURN: se la strada diretta non si apre, il telefono resta sul
// punto d'incontro, che fa lo stesso lavoro.
package p2p

import (
	"context"
	"errors"
	"fmt"
	"io"
	"net"
	"regexp"
	"sync"
	"time"

	"github.com/pion/webrtc/v4"
)

// Limiti: gli stessi ordini di grandezza del punto d'incontro.
const (
	MaxPeers        = 8
	MaxChannels     = 16
	MaxOfferBytes   = 64 << 10
	GatherTimeout   = 5 * time.Second
	channelReadSize = 64 << 10
)

// BootLabel è il canale che il telefono apre per avere i dati nell'offerta.
const BootLabel = "boot"

// DefaultSTUN è il server STUN gratuito di Cloudflare: dice al PC il suo
// indirizzo pubblico, non vede altro.
var DefaultSTUN = []string{"stun:stun.cloudflare.com:3478"}

var idPattern = regexp.MustCompile(`^[A-Za-z0-9_-]{1,64}$`)

// Errori che il cuore Dart riporta al telefono.
var (
	ErrBadID     = errors.New("p2p: id non valido")
	ErrTooLarge  = errors.New("p2p: offerta troppo grande")
	ErrTooMany   = errors.New("p2p: troppi telefoni in diretta")
	ErrNoGather  = errors.New("p2p: candidati non raccolti in tempo")
	ErrDuplicate = errors.New("p2p: id già in uso")
)

// Config dice dove portare i canali e come raggiungere la rete.
type Config struct {
	// Target è l'unico indirizzo che i canali raggiungono: la porta dei
	// telefoni sul loopback.
	Target string
	// STUN, vuoto = solo indirizzi locali (i test).
	STUN []string
	// IncludeLoopback aggiunge i candidati sul loopback (solo i test).
	IncludeLoopback bool
	// Dial apre la connessione verso Target; nil = net.Dialer.
	Dial func(ctx context.Context, network, addr string) (net.Conn, error)
	// OnState riceve i cambi di stato di ogni telefono.
	OnState func(id, state string)
}

// Answerer risponde alle offerte e tiene i collegamenti aperti.
type Answerer struct {
	cfg   Config
	api   *webrtc.API
	mu    sync.Mutex
	peers map[string]*webrtc.PeerConnection
}

// NewAnswerer prepara le risposte; Close chiude tutto.
func NewAnswerer(cfg Config) *Answerer {
	se := webrtc.SettingEngine{}
	// Canali come flussi di byte: Read e Write, senza callback per messaggio.
	se.DetachDataChannels()
	se.SetIncludeLoopbackCandidate(cfg.IncludeLoopback)
	if cfg.Dial == nil {
		var d net.Dialer
		cfg.Dial = d.DialContext
	}
	return &Answerer{
		cfg:   cfg,
		api:   webrtc.NewAPI(webrtc.WithSettingEngine(se)),
		peers: map[string]*webrtc.PeerConnection{},
	}
}

// Answer risponde all'offerta del telefono [id] con la risposta completa
// (candidati compresi: niente trickle, un giro solo dentro la sessione).
func (a *Answerer) Answer(ctx context.Context, id, offer string) (string, error) {
	if !idPattern.MatchString(id) {
		return "", ErrBadID
	}
	if len(offer) > MaxOfferBytes {
		return "", ErrTooLarge
	}
	a.mu.Lock()
	if _, dup := a.peers[id]; dup {
		a.mu.Unlock()
		return "", ErrDuplicate
	}
	if len(a.peers) >= MaxPeers {
		a.mu.Unlock()
		return "", ErrTooMany
	}
	ice := []webrtc.ICEServer{}
	if len(a.cfg.STUN) > 0 {
		ice = append(ice, webrtc.ICEServer{URLs: a.cfg.STUN})
	}
	pc, err := a.api.NewPeerConnection(webrtc.Configuration{ICEServers: ice})
	if err != nil {
		a.mu.Unlock()
		return "", err
	}
	a.peers[id] = pc
	a.mu.Unlock()

	fail := func(err error) (string, error) {
		a.Close(id)
		return "", err
	}

	var (
		chMu     sync.Mutex
		channels int
	)
	pc.OnDataChannel(func(dc *webrtc.DataChannel) {
		// «boot» serve solo a mettere i dati nell'offerta: non va da nessuna parte.
		if dc.Label() == BootLabel {
			return
		}
		chMu.Lock()
		channels++
		over := channels > MaxChannels
		chMu.Unlock()
		if over {
			_ = dc.Close()
			return
		}
		dc.OnOpen(func() {
			raw, err := dc.Detach()
			if err != nil {
				_ = dc.Close()
				return
			}
			go a.pipe(raw, func() {
				chMu.Lock()
				channels--
				chMu.Unlock()
			})
		})
	})
	pc.OnConnectionStateChange(func(s webrtc.PeerConnectionState) {
		if a.cfg.OnState != nil {
			a.cfg.OnState(id, s.String())
		}
		if s == webrtc.PeerConnectionStateFailed || s == webrtc.PeerConnectionStateClosed {
			a.Close(id)
		}
	})

	if err := pc.SetRemoteDescription(webrtc.SessionDescription{Type: webrtc.SDPTypeOffer, SDP: offer}); err != nil {
		return fail(fmt.Errorf("p2p: offerta: %w", err))
	}
	answer, err := pc.CreateAnswer(nil)
	if err != nil {
		return fail(err)
	}
	gathered := webrtc.GatheringCompletePromise(pc)
	if err := pc.SetLocalDescription(answer); err != nil {
		return fail(err)
	}
	timer := time.NewTimer(GatherTimeout)
	defer timer.Stop()
	select {
	case <-gathered:
	case <-timer.C:
		return fail(ErrNoGather)
	case <-ctx.Done():
		return fail(ctx.Err())
	}
	return pc.LocalDescription().SDP, nil
}

// pipe porta i byte di un canale alla porta dei telefoni e indietro.
func (a *Answerer) pipe(ch io.ReadWriteCloser, done func()) {
	defer done()
	ctx, cancel := context.WithTimeout(context.Background(), 10*time.Second)
	conn, err := a.cfg.Dial(ctx, "tcp", a.cfg.Target)
	cancel()
	if err != nil {
		_ = ch.Close()
		return
	}
	var once sync.Once
	closeBoth := func() {
		once.Do(func() {
			_ = conn.Close()
			_ = ch.Close()
		})
	}
	go func() {
		defer closeBoth()
		// Un messaggio del canale per volta: il buffer deve stare largo.
		buf := make([]byte, channelReadSize)
		_, _ = io.CopyBuffer(conn, ch, buf)
	}()
	defer closeBoth()
	// Scritture da 16 KiB: un messaggio SCTP che ogni pila legge.
	buf := make([]byte, 16<<10)
	for {
		n, err := conn.Read(buf)
		if n > 0 {
			if _, werr := ch.Write(buf[:n]); werr != nil {
				return
			}
		}
		if err != nil {
			return
		}
	}
}

// Close chiude il collegamento del telefono [id], se c'è.
func (a *Answerer) Close(id string) {
	a.mu.Lock()
	pc := a.peers[id]
	delete(a.peers, id)
	a.mu.Unlock()
	if pc != nil {
		_ = pc.Close()
	}
}

// CloseAll chiude tutti i collegamenti.
func (a *Answerer) CloseAll() {
	a.mu.Lock()
	all := a.peers
	a.peers = map[string]*webrtc.PeerConnection{}
	a.mu.Unlock()
	for _, pc := range all {
		_ = pc.Close()
	}
}

// Peers dice quanti telefoni sono collegati adesso.
func (a *Answerer) Peers() int {
	a.mu.Lock()
	defer a.mu.Unlock()
	return len(a.peers)
}
