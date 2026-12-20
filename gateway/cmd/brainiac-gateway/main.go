// Comando brainiac-gateway: il gateway HTTP loopback, figlio dell'app Dart.
// stdin/stdout sono il canale JSON-RPC verso il cuore, stderr è il log.
package main

import (
	"context"
	"encoding/json"
	"errors"
	"flag"
	"fmt"
	"io"
	"net"
	"net/http"
	"os"
	"os/signal"
	"path/filepath"
	"strconv"
	"sync"
	"syscall"
	"time"

	"brainiacplus/gateway/internal/bridge"
	"brainiacplus/gateway/internal/clients"
	"brainiacplus/gateway/internal/core"
	"brainiacplus/gateway/internal/edge"
	"brainiacplus/gateway/internal/mcpfront"
	"brainiacplus/gateway/internal/p2p"
)

// Version è la versione del gateway.
const Version = "0.3.0"

const (
	exitOK       = 0
	exitFailure  = 1
	exitUsage    = 2
	exitProtocol = 3
	exitPortBusy = 4
)

// coreStepTimeout è l'attesa massima di hello e della prima sincronizzazione
// degli strumenti: un cuore che tace non lascia il gateway «acceso» e muto.
// Variabile solo perché il test la accorci.
var coreStepTimeout = 15 * time.Second

// afterReply: il risultato di `shutdown`; il canale si chiude quando la
// risposta è stata scritta (core.Conn chiama AfterReply).
type afterReply struct {
	done chan struct{}
	once *sync.Once
}

func (a afterReply) AfterReply()                { a.once.Do(func() { close(a.done) }) }
func (afterReply) MarshalJSON() ([]byte, error) { return []byte("{}"), nil }

type healthBody struct {
	OK       bool   `json:"ok"`
	Gateway  string `json:"gateway"`
	Protocol int    `json:"protocol"`
}

func main() {
	signal.Ignore(syscall.SIGPIPE)
	os.Exit(run(os.Args[1:], os.Stdin, os.Stdout, os.Stderr))
}

// shutdownGrace è il tempo per le richieste in corso prima di chiudere le
// connessioni (SSE comprese). Sta sotto il secondo, tetto dell'uscita.
const shutdownGrace = 500 * time.Millisecond

func run(args []string, stdin io.Reader, stdout, stderr io.Writer) int {
	if len(args) > 0 && args[0] == "bridge" {
		return runBridge(args[1:], stderr)
	}
	if len(args) > 0 && args[0] == "p2p" {
		return runP2P(args[1:], stdin, stdout, stderr)
	}
	if len(args) > 0 && args[0] == "landlock-abi" {
		return runLandlockABI(stdout)
	}
	if len(args) > 0 && args[0] == "landlock-exec" {
		return runLandlockExec(args[1:], stderr)
	}
	fs := flag.NewFlagSet("brainiac-gateway", flag.ContinueOnError)
	fs.SetOutput(stderr)
	port := fs.Int("port", 9466, "porta loopback")
	version := fs.Bool("version", false, "stampa la versione")
	if err := fs.Parse(args); err != nil {
		return exitUsage
	}
	if fs.NArg() > 0 || *port < 0 || *port > 65535 {
		fmt.Fprintln(stderr, "uso: brainiac-gateway [--port N] [--version]")
		return exitUsage
	}
	if *version {
		fmt.Fprintln(stdout, Version)
		return exitOK
	}

	ln, err := edge.ListenLoopback(*port)
	if err != nil {
		fmt.Fprintln(stderr, "listen:", err)
		if errors.Is(err, edge.ErrPortBusy) {
			return exitPortBusy
		}
		return exitFailure
	}
	defer ln.Close()
	boundPort := ln.Addr().(*net.TCPAddr).Port

	ctx, cancel := context.WithCancel(context.Background())
	defer cancel()

	conn := core.NewConn(stdin, stdout)
	reg := clients.NewRegistry()
	conn.Handle("clients.set", reg.HandleSet)
	shutdownCh := make(chan struct{}, 1)
	replied := make(chan struct{})
	var once, closeOnce sync.Once
	conn.Handle("shutdown", func(context.Context, json.RawMessage) (any, error) {
		once.Do(func() { shutdownCh <- struct{}{} })
		return afterReply{done: replied, once: &closeOnce}, nil
	})

	runDone := make(chan error, 1)
	go func() { runDone <- conn.Run(ctx) }()
	go watchParent(ctx, 2*time.Second, os.Getppid, cancel)

	hctx, hcancel := context.WithTimeout(ctx, coreStepTimeout)
	_, err = core.Hello(hctx, conn, Version)
	hcancel()
	if err != nil {
		switch {
		case errors.Is(err, context.DeadlineExceeded) && ctx.Err() == nil:
			// Un cuore che non risponde: si esce come per un guasto (1), così
			// il lato Dart conta il crash e riavvia.
			fmt.Fprintf(stderr, "core: nessuna risposta a hello entro %s\n", coreStepTimeout)
			return exitFailure
		case errors.Is(err, core.ErrProtocolMismatch):
			fmt.Fprintln(stderr, "hello:", err)
			return exitProtocol
		case errors.Is(err, core.ErrCoreGone), errors.Is(err, context.Canceled):
			return exitOK
		default:
			fmt.Fprintln(stderr, "hello:", err)
			return exitFailure
		}
	}

	front := mcpfront.New(conn, Version)
	front.SetLog(stderr)
	sctx, scancel := context.WithTimeout(ctx, coreStepTimeout)
	err = front.Sync(sctx)
	scancel()
	if err != nil {
		switch {
		case errors.Is(err, context.DeadlineExceeded) && ctx.Err() == nil:
			fmt.Fprintf(stderr, "core: nessuna risposta entro %s (%v)\n", coreStepTimeout, err)
			return exitFailure
		case errors.Is(err, core.ErrCoreGone), errors.Is(err, context.Canceled):
			return exitOK
		default:
			fmt.Fprintln(stderr, "sync:", err)
			return exitFailure
		}
	}

	srv := newServer(boundPort, front, reg)
	serveErr := make(chan error, 1)
	go func() { serveErr <- srv.Serve(ln) }()

	graceful := func() {
		// Uno stream SSE tiene aperta la connessione: Shutdown non la chiude da
		// sé, quindi dopo poco si chiude tutto, perché il processo esca svelto.
		sctx, scancel := context.WithTimeout(context.Background(), shutdownGrace)
		defer scancel()
		_ = srv.Shutdown(sctx)
		_ = srv.Close()
	}

	select {
	case <-runDone:
		graceful()
		return exitOK
	case <-ctx.Done():
		graceful()
		return exitOK
	case <-shutdownCh:
		// Esci solo dopo che la risposta di `shutdown` è stata scritta.
		graceful()
		select {
		case <-replied:
		case <-time.After(2 * time.Second):
		}
		return exitOK
	case err := <-serveErr:
		fmt.Fprintln(stderr, "serve:", err)
		return exitFailure
	}
}

// buildHandler è ciò che il server espone: /mcp dietro il bearer, /health, le
// guardie di Host e Origin. Il tempo massimo di scrittura di ogni risposta a un
// client senza token lo mette edge.NewServer; /mcp lo toglie dopo il bearer.
func buildHandler(port int, front *mcpfront.Front, reg *clients.Registry) http.Handler {
	mux := http.NewServeMux()
	mux.Handle("/mcp", front.Handler(reg))
	mux.Handle("GET /health", http.HandlerFunc(func(w http.ResponseWriter, _ *http.Request) {
		w.Header().Set("Content-Type", "application/json")
		_ = json.NewEncoder(w).Encode(healthBody{OK: true, Gateway: Version, Protocol: core.ProtocolVersion})
	}))
	return edge.Guard(port, mux)
}

// newServer è il server che run avvia e che i test provano: un costruttore solo.
func newServer(port int, front *mcpfront.Front, reg *clients.Registry) *http.Server {
	return edge.NewServer(buildHandler(port, front, reg))
}

// watchParent chiama gone quando ppid() cambia rispetto al valore iniziale.
func watchParent(ctx context.Context, every time.Duration, ppid func() int, gone func()) {
	start := ppid()
	t := time.NewTicker(every)
	defer t.Stop()
	for {
		select {
		case <-ctx.Done():
			return
		case <-t.C:
			if ppid() != start {
				gone()
				return
			}
		}
	}
}

// parseBridgeFlags legge `bridge [--token-file <percorso>] [--fallback <brainiac-mcp>]`.
// Il token è per difetto ~/.brainiac/gateway/claude-desktop.token, così il
// comando del .mcpb (`bridge --fallback <percorso>`) non cambia; i ponti
// 1.1.0/1.2.0 cercano desktop.token, che l'app cancella, e usano la riserva. exitOK dà la
// configurazione; ogni altro codice è l'uscita da usare.
func parseBridgeFlags(args []string, home string, stderr io.Writer) (bridge.Config, int) {
	fs := flag.NewFlagSet("brainiac-gateway bridge", flag.ContinueOnError)
	fs.SetOutput(stderr)
	tokenFile := fs.String("token-file", filepath.Join(home, ".brainiac", "gateway", "claude-desktop.token"),
		"file del token del client (0600)")
	fallback := fs.String("fallback", "", "percorso di brainiac-mcp, usato se il gateway non c'è")
	if err := fs.Parse(args); err != nil {
		return bridge.Config{}, exitUsage
	}
	if fs.NArg() > 0 {
		fmt.Fprintln(stderr, "uso: brainiac-gateway bridge [--token-file <percorso>] [--fallback <percorso di brainiac-mcp>]")
		return bridge.Config{}, exitUsage
	}
	return bridge.Config{
		GatewayURL:   bridge.DefaultGatewayURL,
		TokenFile:    *tokenFile,
		Version:      Version,
		Fallback:     *fallback,
		Stderr:       stderr,
		Exec:         syscall.Exec,
		ProbeTimeout: bridge.DefaultProbeTimeout,
	}, exitOK
}

// runBridge: il comando che Claude Desktop e Claude Code lanciano come server
// MCP stdio. Stdio è quello del processo (la riserva lo eredita con
// syscall.Exec); senza riserva e con il gateway spento esce con 1.
func runBridge(args []string, stderr io.Writer) int {
	home, err := os.UserHomeDir()
	if err != nil {
		fmt.Fprintln(stderr, "bridge: home non trovata:", err)
		return exitFailure
	}
	cfg, code := parseBridgeFlags(args, home, stderr)
	if code != exitOK {
		return code
	}
	ctx, stop := signal.NotifyContext(context.Background(), os.Interrupt, syscall.SIGTERM)
	defer stop()
	if err := bridge.Run(ctx, cfg); err != nil {
		if !errors.Is(err, bridge.ErrNotOpen) { // il messaggio l'ha già scritto Run
			fmt.Fprintln(stderr, "bridge:", err)
		}
		return exitFailure
	}
	return exitOK
}

// runP2P è `p2p [--port 9465]`: risponde alle offerte WebRTC dei telefoni
// (righe JSON su stdin e stdout, vedi internal/p2p) e porta i loro canali
// alla porta dei telefoni, solo su 127.0.0.1. Esce quando stdin si chiude.
func runP2P(args []string, stdin io.Reader, stdout, stderr io.Writer) int {
	fs := flag.NewFlagSet("brainiac-gateway p2p", flag.ContinueOnError)
	fs.SetOutput(stderr)
	port := fs.Int("port", 9465, "porta dei telefoni sul loopback")
	if err := fs.Parse(args); err != nil {
		return exitUsage
	}
	if fs.NArg() > 0 || *port < 1 || *port > 65535 {
		fmt.Fprintln(stderr, "uso: brainiac-gateway p2p [--port <porta dei telefoni>]")
		return exitUsage
	}
	ctx, stop := signal.NotifyContext(context.Background(), os.Interrupt, syscall.SIGTERM)
	defer stop()
	cfg := p2p.Config{
		Target: net.JoinHostPort("127.0.0.1", strconv.Itoa(*port)),
		STUN:   p2p.DefaultSTUN,
	}
	if err := p2p.Run(ctx, stdin, stdout, cfg); err != nil {
		fmt.Fprintln(stderr, "p2p:", err)
		return 1
	}
	return 0
}
