// Package bridge è il ponte di Claude Desktop: un server MCP su stdio che, se
// il gateway è in piedi, ne rispecchia strumenti e risorse e gli inoltra le
// chiamate; altrimenti sostituisce il processo con il server stdio di Dart
// (riserva), che eredita lo stesso stdin/stdout. La scelta si prende una volta
// sola, all'avvio. Dopo, ogni connessione verso il gateway è controllata
// (owned_dial.go) e la sessione a monte resta viva e si riapre da sola.
// stdout è il canale MCP: i log vanno solo su stderr e il token non compare mai.
package bridge

import (
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"net/http"
	"net/url"
	"os"
	"strconv"
	"strings"
	"sync"
	"sync/atomic"
	"time"
	"unicode"

	"github.com/modelcontextprotocol/go-sdk/jsonrpc"
	"github.com/modelcontextprotocol/go-sdk/mcp"
)

// protocolVersion è il protocollo del cuore che /health deve dichiarare.
const protocolVersion = 1

// DefaultGatewayURL è l'indirizzo fisso del gateway.
const DefaultGatewayURL = "http://127.0.0.1:9466"

// DefaultProbeTimeout è l'attesa massima di /health.
const DefaultProbeTimeout = 300 * time.Millisecond

// Config: tutto ciò che serve a Run; i campi vuoti hanno un default di produzione
// (Stdin nil = stdio del processo, Stderr nil = os.Stderr).
type Config struct {
	GatewayURL, TokenFile, Fallback string
	// Version è la versione del gateway che il ponte annuncia come
	// clientInfo; vuota = "dev".
	Version string
	Stdin   io.Reader
	Stdout  io.Writer
	Stderr  io.Writer
	// Exec sostituisce il processo (syscall.Exec in produzione).
	Exec         func(path string, argv, env []string) error
	ProbeTimeout time.Duration
	// SetupTimeout limita connect, initialize e gli elenchi dello specchio,
	// dalla fine della sonda all'avvio dello stdio; 0 = 5 s.
	SetupTimeout time.Duration
	// ProcNetTCP è la tabella dei socket da cui si legge di chi è la porta del
	// gateway; vuoto = /proc/net/tcp (solo Linux).
	ProcNetTCP string
	// KeepAlive è l'intervallo dei ping verso il gateway, che azzerano la sua
	// scadenza per inattività; 0 = 5 minuti.
	KeepAlive time.Duration
	// procRead sostituisce os.ReadFile per la tabella dei socket (solo test).
	procRead func(path string) ([]byte, error)
	// onReopen riceve il motivo di ogni riapertura della sessione: "missing"
	// (404) o "dead" (sessione già finita); solo test.
	onReopen func(reason string)
}

// ErrNotOpen: il gateway non è usabile e non c'è una riserva da avviare.
var ErrNotOpen = errors.New("BrainiacPlus non è aperto: avvia l'app e riprova")

// DefaultProcNetTCP è la tabella dei socket TCP IPv4 del kernel.
const DefaultProcNetTCP = "/proc/net/tcp"

// DefaultSetupTimeout è il tetto dell'allestimento prima di servire.
const DefaultSetupTimeout = 5 * time.Second

// DefaultKeepAlive: il gateway chiude le sessioni ferme da 30 minuti; un ping
// ogni 5 le tiene vive.
const DefaultKeepAlive = 5 * time.Minute

// codeRejected è il codice con cui l'SDK segna un errore del trasporto
// (jsonrpc2.ErrRejected: connessione rifiutata, rifiutata dal controllo del
// proprietario, ecc.): non è una risposta del gateway.
const codeRejected = -32005

// closeTimeout limita la chiusura della sessione a monte (il DELETE) all'uscita.
const closeTimeout = 2 * time.Second

// Run decide e poi serve o passa alla riserva.
func Run(ctx context.Context, cfg Config) error {
	if cfg.Stderr == nil {
		cfg.Stderr = os.Stderr
	}
	if cfg.GatewayURL == "" {
		cfg.GatewayURL = DefaultGatewayURL
	}
	if cfg.ProbeTimeout <= 0 {
		cfg.ProbeTimeout = DefaultProbeTimeout
	}
	if cfg.SetupTimeout <= 0 {
		cfg.SetupTimeout = DefaultSetupTimeout
	}
	if cfg.ProcNetTCP == "" {
		cfg.ProcNetTCP = DefaultProcNetTCP
	}
	if cfg.KeepAlive <= 0 {
		cfg.KeepAlive = DefaultKeepAlive
	}
	cfg.GatewayURL = strings.TrimRight(cfg.GatewayURL, "/")

	token, why := decide(ctx, cfg)
	if why.msg != "" {
		if cfg.Fallback != "" {
			fmt.Fprintln(cfg.Stderr, "bridge: "+why.msg+"; passo alla riserva")
		}
		return execFallback(cfg, why.hint)
	}
	err := serve(ctx, cfg, token)
	var up *upstreamError
	if errors.As(err, &up) {
		// Il gateway ha smesso di rispondere prima di servire: ancora niente
		// di scritto su stdout, quindi la riserva è ancora possibile.
		if cfg.Fallback != "" {
			fmt.Fprintln(cfg.Stderr, "bridge: "+up.Error()+"; passo alla riserva")
		}
		hint := hintNotOpen
		if up.unauthorized {
			hint = hintTokenRevoked
		}
		return execFallback(cfg, hint)
	}
	return err
}

// Gli avvisi per chi legge lo stderr del ponte quando non c'è una riserva:
// dicono il motivo vero, non sempre «l'app non è aperta».
const (
	hintTokenRevoked = "Il token non vale più (revocato o sostituito): in BrainiacPlus, Connessioni, Client collegati, premi di nuovo «Aggiungi Claude Code» o «Aggiungi Claude Desktop» e riavvia il client"
	hintNotOpen      = "BrainiacPlus non è aperto: avvia l'app e riprova"
	hintNoToken      = "Manca il file del token di Claude Code: in BrainiacPlus, Connessioni, Client collegati, premi «Aggiungi Claude Code» e riprova"
	hintBadMode      = "Il file del token non è valido (serve un file normale 0600): in BrainiacPlus premi di nuovo «Aggiungi Claude Code» e riprova"
	hintForeignOn    = "La porta del gateway non è di questo utente: il token non viene inviato; chiudi quel programma e riavvia BrainiacPlus"
	hintBadAddr      = "L'indirizzo del gateway non è valido: il token non viene inviato"
	hintNoProc       = "Non riesco a verificare di chi è la porta del gateway: il token non viene inviato"
)

func execFallback(cfg Config, hint string) error {
	if cfg.Fallback == "" {
		if hint == "" {
			hint = hintNotOpen
		}
		fmt.Fprintln(cfg.Stderr, hint)
		return fmt.Errorf("%w: %s", ErrNotOpen, hint)
	}
	if cfg.Exec == nil {
		return errors.New("bridge: nessun modo di avviare la riserva")
	}
	return cfg.Exec(cfg.Fallback, []string{cfg.Fallback}, os.Environ())
}

// reason è il motivo della riserva: msg breve per lo stderr con la riserva,
// hint per chi legge quando una riserva non c'è.
type reason struct{ msg, hint string }

// decide dà il token se si può inoltrare, altrimenti il motivo della riserva.
func decide(ctx context.Context, cfg Config) (token string, why reason) {
	if !probe(ctx, cfg) {
		return "", reason{"il gateway non risponde", hintNotOpen}
	}
	tok, err := readToken(cfg.TokenFile)
	if err != nil {
		hint := hintBadMode
		if errors.Is(err, errTokenMissing) {
			hint = hintNoToken
		}
		return "", reason{err.Error(), hint}
	}
	// Il token parte solo dopo aver visto che la porta è di questo utente.
	if why := checkListenerOwner(cfg); why.msg != "" {
		return "", why
	}
	return tok, reason{}
}

// checkListenerOwner dà il motivo della riserva (zero se va bene) se su 127.0.0.1:<porta> non
// ascolta solo un socket del nostro uid. Il confine vero è
// l'uid: un processo dello stesso utente leggerebbe comunque il file 0600 del
// token; /health da solo lo può imitare chiunque.
func checkListenerOwner(cfg Config) reason {
	u, err := url.Parse(cfg.GatewayURL)
	if err != nil || u.Port() == "" {
		return reason{"indirizzo del gateway non valido", hintBadAddr}
	}
	port, err := strconv.Atoi(u.Port())
	if err != nil || port < 1 || port > 65535 {
		return reason{"indirizzo del gateway non valido", hintBadAddr}
	}
	read := cfg.procRead
	if read == nil {
		read = os.ReadFile
	}
	b, err := read(cfg.ProcNetTCP)
	if err != nil {
		return reason{fmt.Sprintf("la tabella dei socket (%s) non si legge", cfg.ProcNetTCP), hintNoProc}
	}
	want := fmt.Sprintf("0100007F:%04X", port)
	uid := strconv.Itoa(os.Getuid())
	found := false
	for _, line := range strings.Split(string(b), "\n") {
		f := strings.Fields(line)
		// sl local rem st tx:rx tr:tm retrnsmt uid ...
		if len(f) < 8 || f[1] != want || f[3] != "0A" {
			continue
		}
		if f[7] != uid {
			return reason{fmt.Sprintf("la porta %d non è di questo utente", port), hintForeignOn}
		}
		found = true
	}
	if !found {
		return reason{fmt.Sprintf("la porta %d non è di questo utente", port), hintForeignOn}
	}
	return reason{}
}

func probe(ctx context.Context, cfg Config) bool {
	ctx, cancel := context.WithTimeout(ctx, cfg.ProbeTimeout)
	defer cancel()
	req, err := http.NewRequestWithContext(ctx, http.MethodGet, cfg.GatewayURL+"/health", nil)
	if err != nil {
		return false
	}
	resp, err := (&http.Client{CheckRedirect: noRedirect}).Do(req)
	if err != nil {
		return false
	}
	defer resp.Body.Close()
	if resp.StatusCode != http.StatusOK {
		return false
	}
	var h struct {
		OK       bool   `json:"ok"`
		Gateway  string `json:"gateway"`
		Protocol int    `json:"protocol"`
	}
	if err := json.NewDecoder(io.LimitReader(resp.Body, 4096)).Decode(&h); err != nil {
		return false
	}
	return h.OK && h.Gateway != "" && h.Protocol == protocolVersion
}

var errTokenMissing = errors.New("token del gateway non trovato")

// readToken controlla il percorso con lstat (niente link, solo file normali,
// modo 0600) prima di aprirlo, e apre senza seguire link e senza bloccarsi:
// una FIFO nel percorso non deve fermare il ponte. Il modo si ricontrolla
// sullo stesso descrittore.
func readToken(path string) (string, error) {
	if err := tokenPlatformRefusal(); err != nil {
		return "", err
	}
	li, err := os.Lstat(path)
	if err != nil {
		if errors.Is(err, os.ErrNotExist) {
			return "", errTokenMissing
		}
		return "", errors.New("token del gateway non leggibile")
	}
	if !li.Mode().IsRegular() {
		return "", errors.New("token del gateway non è un file normale")
	}
	if li.Mode().Perm()&0o077 != 0 {
		return "", errors.New("il file del token è leggibile da altri (serve 0600)")
	}
	f, err := openToken(path)
	if err != nil {
		return "", errors.New("token del gateway non leggibile")
	}
	defer f.Close()
	st, err := f.Stat()
	if err != nil || !st.Mode().IsRegular() {
		return "", errors.New("token del gateway non è un file normale")
	}
	if st.Mode().Perm()&0o077 != 0 {
		return "", errors.New("il file del token è leggibile da altri (serve 0600)")
	}
	b, err := io.ReadAll(io.LimitReader(f, 4096))
	if err != nil {
		return "", errors.New("token del gateway non leggibile")
	}
	// Conta la prima riga, senza spazi attorno: una riga aggiunta in fondo non
	// rompe il ponte. Dentro non ci possono essere spazi né NUL, e la forma del
	// token non si controlla (la stessa regola vale per i token Meta).
	first, _, _ := strings.Cut(string(b), "\n")
	tok := strings.TrimSpace(first)
	if tok == "" {
		return "", errors.New("il file del token è vuoto")
	}
	if strings.ContainsFunc(tok, func(r rune) bool { return r == 0 || unicode.IsSpace(r) }) {
		return "", errors.New("il token contiene spazi o caratteri nulli")
	}
	return tok, nil
}

type upstreamError struct {
	err error
	// unauthorized: il gateway ha risposto 401 (token revocato o ruotato).
	unauthorized bool
}

func (e *upstreamError) Error() string { return "gateway non utilizzabile: " + e.err.Error() }
func (e *upstreamError) Unwrap() error { return e.err }

// noRedirect: il token non segue mai un reindirizzamento.
func noRedirect(*http.Request, []*http.Request) error { return http.ErrUseLastResponse }

// bearer aggiunge il token a ogni richiesta; il trasporto sotto è quello a
// connessione controllata, quindi il token non esce su un socket non verificato.
type bearer struct {
	token string
	next  http.RoundTripper
	// unauth segue l'ultima risposta: vero se il gateway ha risposto 401.
	unauth *atomic.Bool
}

func (b bearer) RoundTrip(r *http.Request) (*http.Response, error) {
	r = r.Clone(r.Context())
	r.Header.Set("Authorization", "Bearer "+b.token)
	resp, err := b.next.RoundTrip(r)
	if err == nil && b.unauth != nil {
		b.unauth.Store(resp.StatusCode == http.StatusUnauthorized)
	}
	return resp, err
}

func serve(ctx context.Context, cfg Config, token string) error {
	ctx, cancel := context.WithCancel(ctx)
	defer cancel()

	up := newUpstream(ctx, cfg, token)
	defer up.close()

	// L'allestimento (connect, initialize, elenchi) gira a parte e ha un tetto:
	// allo scadere si annulla e si lascia il lavoro a un goroutine che chiude
	// ciò che resta. Una volta riuscito, la sessione non ha scadenze.
	type setupResult struct {
		srv *mcp.Server
		err error
	}
	resCh := make(chan setupResult, 1)
	setupCtx, setupCancel := context.WithCancel(ctx)
	defer setupCancel()
	go func() {
		srv, err := setup(setupCtx, up)
		resCh <- setupResult{srv, err}
	}()
	timer := time.NewTimer(cfg.SetupTimeout)
	defer timer.Stop()
	var srv *mcp.Server
	select {
	case r := <-resCh:
		if r.err != nil {
			return &upstreamError{r.err, up.unauth.Load()}
		}
		srv = r.srv
	case <-timer.C:
		setupCancel()
		return &upstreamError{err: errors.New("allestimento oltre il tempo massimo")}
	}

	var t mcp.Transport = &mcp.StdioTransport{}
	if cfg.Stdin != nil {
		rc, ok := cfg.Stdin.(io.ReadCloser)
		if !ok {
			rc = io.NopCloser(cfg.Stdin)
		}
		wc, ok := cfg.Stdout.(io.WriteCloser)
		if !ok {
			wc = nopWriteCloser{cfg.Stdout}
		}
		t = &mcp.IOTransport{Reader: rc, Writer: wc}
	}
	err := srv.Run(ctx, t)
	if err != nil && ctx.Err() != nil {
		return nil
	}
	return err
}

type nopWriteCloser struct{ io.Writer }

func (nopWriteCloser) Close() error { return nil }

// errUnreachable è ciò che vede chi chiama quando il gateway non c'è, si sta
// riavviando o ha cambiato proprietario; la causa va solo su stderr.
const unreachableMsg = "BrainiacPlus non risponde: è chiuso o si sta riavviando"

// unauthorizedMsg: il gateway c'è ma rifiuta il token (401). Non nomina il
// client: il ponte non sa quale dei due è, e il token non compare mai.
const unauthorizedMsg = "BrainiacPlus rifiuta il token di questo client: non vale più (revocato o sostituito). Premi di nuovo «Aggiungi Claude Code» o «Aggiungi Claude Desktop» in BrainiacPlus, Connessioni, Client collegati, e riavvia il client"

type unreachable struct {
	cause        error
	unauthorized bool
}

func (e *unreachable) Error() string {
	if e.unauthorized {
		return unauthorizedMsg
	}
	return unreachableMsg
}
func (e *unreachable) Unwrap() error { return e.cause }

// session è una sessione MCP a monte; dead si chiude quando finisce.
type session struct {
	cs     *mcp.ClientSession
	dead   chan struct{}
	cancel context.CancelFunc
}

func (s *session) isDead() bool {
	select {
	case <-s.dead:
		return true
	default:
		return false
	}
}

// upstream tiene la sessione corrente verso il gateway: la riapre dopo una
// scadenza o un riavvio, sempre dallo stesso trasporto controllato.
type upstream struct {
	ctx     context.Context
	cfg     Config
	client  *mcp.Client
	http    *http.Client
	mu      sync.Mutex // serializza le riaperture e protegge cur
	cur     *session
	logMu   sync.Mutex
	timeout time.Duration
	unauth  atomic.Bool // l'ultima risposta del gateway è stata 401
}

func newUpstream(ctx context.Context, cfg Config, token string) *upstream {
	version := cfg.Version
	if version == "" {
		version = "dev"
	}
	u := &upstream{ctx: ctx, cfg: cfg, timeout: cfg.SetupTimeout}
	u.client = mcp.NewClient(&mcp.Implementation{Name: "brainiac-bridge", Version: version},
		&mcp.ClientOptions{KeepAlive: cfg.KeepAlive})
	u.http = &http.Client{
		Transport:     bearer{token: token, next: newOwnedTransport(cfg), unauth: &u.unauth},
		CheckRedirect: noRedirect,
	}
	return u
}

func (u *upstream) logf(format string, a ...any) {
	u.logMu.Lock()
	defer u.logMu.Unlock()
	fmt.Fprintf(u.cfg.Stderr, "bridge: "+format+"\n", a...)
}

// open apre una sessione nuova (connect + initialize) entro il tetto.
func (u *upstream) open() (*session, error) {
	sctx, cancel := context.WithCancel(u.ctx)
	type res struct {
		cs  *mcp.ClientSession
		err error
	}
	ch := make(chan res, 1)
	go func() {
		cs, err := u.client.Connect(sctx, &mcp.StreamableClientTransport{
			Endpoint:             u.cfg.GatewayURL + "/mcp",
			HTTPClient:           u.http,
			DisableStandaloneSSE: true,
			MaxRetries:           -1,
		}, nil)
		ch <- res{cs, err}
	}()
	timer := time.NewTimer(u.timeout)
	defer timer.Stop()
	select {
	case r := <-ch:
		if r.err != nil {
			cancel()
			return nil, r.err
		}
		if init := r.cs.InitializeResult(); init == nil || init.ServerInfo == nil {
			_ = r.cs.Close()
			cancel()
			return nil, errors.New("risposta di initialize senza identità")
		}
		s := &session{cs: r.cs, dead: make(chan struct{}), cancel: cancel}
		go func() { _ = r.cs.Wait(); close(s.dead) }()
		return s, nil
	case <-timer.C:
		cancel()
		go func() {
			if r := <-ch; r.cs != nil {
				_ = r.cs.Close()
			}
		}()
		return nil, errors.New("allestimento oltre il tempo massimo")
	}
}

func (u *upstream) session() *session {
	u.mu.Lock()
	defer u.mu.Unlock()
	return u.cur
}

// reopen sostituisce la sessione stale con una nuova; se un altro chiamante
// l'ha già fatto restituisce la sua.
func (u *upstream) reopen(stale *session) (*session, error) {
	u.mu.Lock()
	defer u.mu.Unlock()
	if u.cur != nil && u.cur != stale {
		return u.cur, nil
	}
	s, err := u.open()
	if err != nil {
		return nil, err
	}
	u.cur = s
	if stale != nil {
		go func() { _ = stale.cs.Close(); stale.cancel() }()
	}
	return s, nil
}

func (u *upstream) noteReopen(reason string) {
	if u.cfg.onReopen != nil {
		u.cfg.onReopen(reason)
	}
}

// close chiude la sessione corrente (il DELETE passa dal trasporto controllato).
func (u *upstream) close() {
	s := u.session()
	if s == nil {
		return
	}
	done := make(chan struct{})
	go func() { _ = s.cs.Close(); close(done) }()
	select {
	case <-done:
	case <-time.After(closeTimeout):
	}
	s.cancel()
}

// do esegue fn sulla sessione corrente. Se la sessione è finita o il gateway
// dice 404 (scadenza, riavvio) ne apre una nuova e ripete fn una volta; se il
// gateway non c'è dà *unreachable e il ponte resta su.
func (u *upstream) do(ctx context.Context, fn func(*mcp.ClientSession) error) error {
	s := u.session()
	if s == nil || s.isDead() {
		if s != nil {
			u.noteReopen("dead")
		}
		var err error
		if s, err = u.reopen(s); err != nil {
			u.logf("sessione a monte non riaperta: %v", err)
			return &unreachable{err, u.unauth.Load()}
		}
	}
	err := fn(s.cs)
	if err == nil || ctx.Err() != nil {
		return err
	}
	if missing := errors.Is(err, mcp.ErrSessionMissing); missing || s.isDead() {
		if missing {
			u.noteReopen("missing")
		} else {
			u.noteReopen("dead")
		}
		s2, rerr := u.reopen(s)
		if rerr != nil {
			u.logf("sessione a monte non riaperta: %v", rerr)
			return &unreachable{rerr, u.unauth.Load()}
		}
		err = fn(s2.cs)
		if err == nil || ctx.Err() != nil {
			return err
		}
	}
	var je *jsonrpc.Error
	if errors.As(err, &je) && je.Code != codeRejected {
		return err // il gateway ha risposto: è un errore suo, non di rete
	}
	u.logf("gateway non raggiungibile: %v", err)
	return &unreachable{err, u.unauth.Load()}
}

// mirror copia strumenti, risorse e modelli del gateway nel server locale.
// L'elenco resta quello letto all'avvio; le chiamate usano la sessione corrente.
func mirror(ctx context.Context, srv *mcp.Server, up *upstream, init *mcp.InitializeResult) error {
	caps := init.Capabilities
	call := func(ctx context.Context, req *mcp.CallToolRequest) (*mcp.CallToolResult, error) {
		var res *mcp.CallToolResult
		err := up.do(ctx, func(cs *mcp.ClientSession) (e error) {
			res, e = cs.CallTool(ctx, &mcp.CallToolParams{Name: req.Params.Name, Arguments: req.Params.Arguments})
			return e
		})
		var un *unreachable
		if errors.As(err, &un) {
			return &mcp.CallToolResult{IsError: true, Content: []mcp.Content{&mcp.TextContent{Text: un.Error()}}}, nil
		}
		return res, err
	}
	read := func(ctx context.Context, req *mcp.ReadResourceRequest) (*mcp.ReadResourceResult, error) {
		var res *mcp.ReadResourceResult
		err := up.do(ctx, func(cs *mcp.ClientSession) (e error) {
			res, e = cs.ReadResource(ctx, &mcp.ReadResourceParams{URI: req.Params.URI})
			return e
		})
		return res, err
	}
	list := func(f func(*mcp.ClientSession) error) error {
		return up.do(ctx, f)
	}
	if caps == nil || caps.Tools != nil {
		for cursor := ""; ; {
			var r *mcp.ListToolsResult
			if err := list(func(cs *mcp.ClientSession) (e error) {
				r, e = cs.ListTools(ctx, &mcp.ListToolsParams{Cursor: cursor})
				return e
			}); err != nil {
				return err
			}
			for _, tl := range r.Tools {
				srv.AddTool(tl, call)
			}
			if cursor = r.NextCursor; cursor == "" {
				break
			}
		}
	}
	if caps == nil || caps.Resources != nil {
		for cursor := ""; ; {
			var r *mcp.ListResourcesResult
			if err := list(func(cs *mcp.ClientSession) (e error) {
				r, e = cs.ListResources(ctx, &mcp.ListResourcesParams{Cursor: cursor})
				return e
			}); err != nil {
				return err
			}
			for _, res := range r.Resources {
				srv.AddResource(res, read)
			}
			if cursor = r.NextCursor; cursor == "" {
				break
			}
		}
		for cursor := ""; ; {
			var r *mcp.ListResourceTemplatesResult
			if err := list(func(cs *mcp.ClientSession) (e error) {
				r, e = cs.ListResourceTemplates(ctx, &mcp.ListResourceTemplatesParams{Cursor: cursor})
				return e
			}); err != nil {
				return err
			}
			for _, tpl := range r.ResourceTemplates {
				srv.AddResourceTemplate(tpl, read)
			}
			if cursor = r.NextCursor; cursor == "" {
				break
			}
		}
	}
	return nil
}

// setup apre la prima sessione e monta il server che rispecchia il gateway.
func setup(ctx context.Context, up *upstream) (*mcp.Server, error) {
	s, err := up.reopen(nil)
	if err != nil {
		return nil, err
	}
	init := s.cs.InitializeResult()
	srv := mcp.NewServer(&mcp.Implementation{Name: init.ServerInfo.Name, Version: init.ServerInfo.Version},
		&mcp.ServerOptions{Instructions: init.Instructions})
	if err := mirror(ctx, srv, up, init); err != nil {
		return nil, err
	}
	return srv, nil
}
