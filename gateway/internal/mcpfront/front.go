// Package mcpfront serve gli strumenti MCP dell'app su HTTP (Streamable HTTP,
// SDK ufficiale Go) con un token bearer per client. Gli strumenti non sono
// reimplementati qui: nome, schema ed esiti vengono dal cuore Dart, che li
// passa così come li produce `dart_mcp`.
package mcpfront

import (
	"bytes"
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"net/http"
	"reflect"
	"regexp"
	"strconv"
	"strings"
	"sync"
	"time"
	"unicode/utf8"

	"github.com/modelcontextprotocol/go-sdk/auth"
	"github.com/modelcontextprotocol/go-sdk/jsonrpc"
	"github.com/modelcontextprotocol/go-sdk/mcp"

	"brainiacplus/gateway/internal/clients"
	"brainiacplus/gateway/internal/core"
	"brainiacplus/gateway/internal/edge"
)

// CoreCaller è ciò che serve del canale verso il cuore (core.Conn lo è).
type CoreCaller interface {
	Call(ctx context.Context, method string, params, result any) error
}

// notifier è facoltativo: core.Conn lo ha, i finti dei test possono non averlo.
type notifier interface {
	Notify(method string, params any) error
}

// DefaultToolTimeout è l'attesa massima di una chiamata a uno strumento: più
// dei 2 minuti in cui un comando aspetta il clic della persona sul PC, così
// un cuore bloccato non lascia il client appeso per sempre.
const DefaultToolTimeout = 5 * time.Minute

// seenEvery: al più una notifica `client.seen` al minuto per client.
const seenEvery = 60 * time.Second

// Front è il server MCP del gateway.
type Front struct {
	core    CoreCaller
	version string
	now     func() time.Time

	// toolTimeout è DefaultToolTimeout; i test lo accorciano.
	toolTimeout time.Duration
	// log riceve una riga per chiamata (nil: nessun log). SetLog lo imposta.
	log   io.Writer
	logMu sync.Mutex

	mu     sync.RWMutex
	server *mcp.Server

	seenMu   sync.Mutex
	lastSeen map[string]time.Time
}

// New crea il fronte; Sync lo riempie.
func New(core CoreCaller, version string) *Front {
	return &Front{core: core, version: version, now: time.Now, toolTimeout: DefaultToolTimeout,
		lastSeen: map[string]time.Time{}}
}

// SetLog manda a w una riga per ogni chiamata a uno strumento (stderr del
// gateway, cioè ~/.brainiac/logs/gateway.log). Da chiamare prima di servire.
func (f *Front) SetLog(w io.Writer) { f.log = w }

type serverInfo struct {
	Name         string `json:"name"`
	Version      string `json:"version"`
	Instructions string `json:"instructions"`
}

// Sync chiede al cuore identità, strumenti, risorse e modelli di risorsa e
// monta un nuovo server con tutto; da chiamare prima di servire.
func (f *Front) Sync(ctx context.Context) error {
	var info serverInfo
	if err := f.core.Call(ctx, "mcp.server.info", struct{}{}, &info); err != nil {
		return fmt.Errorf("mcp.server.info: %w", err)
	}
	// Tutto ciò che il fronte copia dal cuore passa dal secondo strato:
	// istruzioni, elenco delle risorse e modelli (nomi, titoli, descrizioni).
	if err := redact(&info.Instructions); err != nil {
		return err
	}
	var tools struct {
		Tools []json.RawMessage `json:"tools"`
	}
	if err := f.core.Call(ctx, "mcp.tools.list", struct{}{}, &tools); err != nil {
		return fmt.Errorf("mcp.tools.list: %w", err)
	}
	var resources struct {
		Resources []*mcp.Resource `json:"resources"`
	}
	if err := f.core.Call(ctx, "mcp.resources.list", struct{}{}, &resources); err != nil {
		return fmt.Errorf("mcp.resources.list: %w", err)
	}
	var templates struct {
		ResourceTemplates []*mcp.ResourceTemplate `json:"resourceTemplates"`
	}
	if err := f.core.Call(ctx, "mcp.resources.templates", struct{}{}, &templates); err != nil {
		return fmt.Errorf("mcp.resources.templates: %w", err)
	}

	if err := redact(&resources.Resources); err != nil {
		return err
	}
	if err := redact(&templates.ResourceTemplates); err != nil {
		return err
	}

	name, version := info.Name, info.Version
	if name == "" {
		name = "brainiacplus"
	}
	if version == "" {
		version = f.version
	}
	srv := mcp.NewServer(&mcp.Implementation{Name: name, Version: version},
		&mcp.ServerOptions{Instructions: info.Instructions})

	for _, raw := range tools.Tools {
		t, err := decodeTool(raw)
		if err != nil {
			return err
		}
		srv.AddTool(t, f.toolHandler)
	}
	for _, r := range resources.Resources {
		srv.AddResource(r, f.readHandler)
	}
	for _, r := range templates.ResourceTemplates {
		srv.AddResourceTemplate(r, f.readHandler)
	}

	f.mu.Lock()
	f.server = srv
	f.mu.Unlock()
	return nil
}

// decodeTool legge uno strumento del cuore tenendo gli schemi grezzi.
func decodeTool(raw json.RawMessage) (*mcp.Tool, error) {
	var t mcp.Tool
	var schemas struct {
		In  json.RawMessage `json:"inputSchema"`
		Out json.RawMessage `json:"outputSchema"`
	}
	if err := json.Unmarshal(raw, &t); err != nil {
		return nil, err
	}
	if err := json.Unmarshal(raw, &schemas); err != nil {
		return nil, err
	}
	if len(schemas.In) == 0 || string(schemas.In) == "null" {
		schemas.In = json.RawMessage(`{"type":"object"}`)
	}
	t.InputSchema = schemas.In
	if len(schemas.Out) > 0 && string(schemas.Out) != "null" {
		t.OutputSchema = schemas.Out
	} else {
		t.OutputSchema = nil
	}
	return &t, nil
}

// clientTokenRE è un token di client del gateway: `bpgw_` e 43 caratteri
// base64url. Nessun risultato verso un client lo contiene (secondo strato:
// il cuore Dart lo oscura già alla fonte).
var clientTokenRE = regexp.MustCompile(`bpgw_[A-Za-z0-9_-]{43}`)

// githubTokenRE è un token di GitHub, con la stessa forma che nasconde il
// cuore Dart (`_githubToken` in gateway_secret_scrubber.dart): `ghu_` (il
// token della GitHub App di BrainiacPlus), `ghr_`, `gho_`, `ghp_`, `ghs_` e
// 36 o più caratteri, o `github_pat_` e 60 o più. `\b` davanti, come in Dart.
var githubTokenRE = regexp.MustCompile(`\b(?:gh[uorps]_[A-Za-z0-9]{36,}|github_pat_[A-Za-z0-9_]{60,})`)

// gitlabTokenRE è un token di GitLab, con la stessa forma che nasconde il
// cuore Dart (`_gitlabToken` in gateway_secret_scrubber.dart): `glpat-` e gli
// altri prefissi `gl…-` di docs.gitlab.com/security/tokens, 20 o più caratteri
// e, nei più nuovi, una parte dopo il punto.
var gitlabTokenRE = regexp.MustCompile(`\bgl(?:pat|oas|dt|rtr?|cbt|ptt|ft|imt|agent|wt|soat|ffct|hcat|jsrt)-[A-Za-z0-9_-]{20,}(?:\.[A-Za-z0-9_-]+)*`)

// ageKeyRE è una chiave segreta age (`AGE-SECRET-KEY-1` e 58 caratteri
// Bech32), in qualunque maiuscola/minuscola, come fa il cuore Dart.
var ageKeyRE = regexp.MustCompile(`(?i)AGE-SECRET-KEY-1[qpzry9x8gf2tvdw0s3jn54khce6mua7l]{58}`)

const (
	redactedToken  = "[valore nascosto: token]"
	redactedAgeKey = "[valore nascosto: chiave age]"
	redactedPEM    = "[valore nascosto: chiave privata]"
)

// La chiave privata PEM ha una regola sola, scritta a mano e uguale a quella
// del cuore Dart (`_pemPrivateKeys` in
// lib/features/ai_assistant/vault/vault_privacy.dart): i casi che leggono
// entrambi sono in gateway/contract/pem_cases.json.
//
//   - Intestazione `-----BEGIN <etichetta>-----` con PRIVATE KEY in fondo
//     all'etichetta (RSA, EC, OPENSSH, ENCRYPTED, PGP…): chiavi pubbliche e
//     certificati restano.
//   - Una riga finisce con un a capo vero (`\n`, `\r\n`) o scritto come testo
//     (backslash-n, backslash-r-backslash-n, come nel JSON di un service
//     account) e può avere spazi e tabulazioni prima e dopo.
//   - Blocco intero: dopo la riga della BEGIN le sue righe di intestazione RFC
//     1421, poi solo base64, spazi, tabulazioni e a capo (al più pemMaxBody
//     byte, con una sequenza base64 di almeno pemMinRun caratteri) fino a
//     `-----END <stessa etichetta>-----`: si nasconde da BEGIN a END, anche
//     rientrato, con spazi in fondo alle righe o su una riga sola. I letterali
//     HEADER/FOOTER restano (fra i due c'è codice), e così una frase che nomina
//     la BEGIN e la END o una coppia BEGIN/END vuota.
//   - Chiave troncata, senza quella END: la riga della BEGIN, le intestazioni
//     e le righe base64 di almeno pemMinRun caratteri che seguono; anche
//     l'ultima riga corta e la riga END, se vengono subito dopo.
//   - Tempo lineare: ciò che legge una BEGIN si ferma alla BEGIN seguente, che
//     comincia con `-` (mai materiale di chiave, mai dentro un'intestazione
//     valida), salvo un tratto limitato (un'intestazione rifiutata): ogni byte
//     si rilegge un numero costante di volte.

var (
	pemBegin  = []byte("-----BEGIN ")
	pemEnd    = []byte("-----END ")
	pemDashes = []byte("-----")
)

const (
	pemMaxHeaders     = 8        // righe di intestazione RFC 1421
	pemMaxHeaderValue = 256      // byte del valore di una riga di intestazione
	pemMaxHeaderName  = 64       // caratteri del suo nome
	pemMinRun         = 12       // caratteri base64 di una riga di chiave, almeno
	pemMaxBody        = 64 << 10 // byte di un blocco fra le intestazioni e la END
)

// sepLen è la lunghezza dell'a capo che comincia in b[i], 0 se non c'è: vero
// (`\n`, `\r\n`) oppure scritto come testo (backslash-n, backslash-r-backslash-n),
// com'è dentro il JSON di un service account incollato.
func sepLen(b []byte, i int) int {
	if i >= len(b) {
		return 0
	}
	switch b[i] {
	case '\n':
		return 1
	case '\r':
		if i+1 < len(b) && b[i+1] == '\n' {
			return 2
		}
	case '\\':
		j := i + 1
		if j < len(b) && b[j] == 'r' {
			j++
			if j >= len(b) || b[j] != '\\' {
				return 0
			}
			j++
		}
		if j < len(b) && b[j] == 'n' {
			return j + 1 - i
		}
	}
	return 0
}

func isB64(c byte) bool {
	return c >= 'A' && c <= 'Z' || c >= 'a' && c <= 'z' || c >= '0' && c <= '9' || c == '+' || c == '/' || c == '='
}

func isLetter(c byte) bool {
	return c >= 'A' && c <= 'Z' || c >= 'a' && c <= 'z'
}

// b64Run è la lunghezza della sequenza di caratteri base64 che comincia in b[i].
func b64Run(b []byte, i int) int {
	n := 0
	for i+n < len(b) && isB64(b[i+n]) {
		n++
	}
	return n
}

// skipBlanks è la prima posizione da b[i] in poi che non è uno spazio né una
// tabulazione.
func skipBlanks(b []byte, i int) int {
	for i < len(b) && (b[i] == ' ' || b[i] == '\t') {
		i++
	}
	return i
}

// pemNextLine: da b[i], passati gli spazi, un a capo e gli spazi della riga
// seguente, dove comincia il suo contenuto; -1 se lì non c'è un a capo.
func pemNextLine(b []byte, i int) int {
	j := skipBlanks(b, i)
	n := sepLen(b, j)
	if n == 0 {
		return -1
	}
	return skipBlanks(b, j+n)
}

// pemLabelEnd: in b[i], subito dopo `-----BEGIN `, l'etichetta di una chiave
// privata (`(?:[A-Z0-9]+ )*PRIVATE KEY(?: BLOCK)?`) seguita da `-----`; dà
// dove finisce l'etichetta, -1 se non c'è.
func pemLabelEnd(b []byte, i int) int {
	j := i
	for j < len(b) && (b[j] >= 'A' && b[j] <= 'Z' || b[j] >= '0' && b[j] <= '9' || b[j] == ' ') {
		j++
	}
	if !bytes.HasPrefix(b[j:], pemDashes) {
		return -1
	}
	words, ok := bytes.CutSuffix(bytes.TrimSuffix(b[i:j], []byte(" BLOCK")), []byte("PRIVATE KEY"))
	if !ok {
		return -1
	}
	// Prima di PRIVATE KEY, parole di maiuscole e cifre, ognuna con uno spazio.
	if len(words) > 0 && (words[0] == ' ' || words[len(words)-1] != ' ' || bytes.Contains(words, []byte("  "))) {
		return -1
	}
	return j
}

// pemEndLine è la lunghezza di `-----END <label>-----` in b[i], 0 se non c'è.
func pemEndLine(b []byte, i int, label []byte) int {
	rest, ok := bytes.CutPrefix(b[i:], pemEnd)
	if !ok {
		return 0
	}
	rest, ok = bytes.CutPrefix(rest, label)
	if !ok || !bytes.HasPrefix(rest, pemDashes) {
		return 0
	}
	return len(pemEnd) + len(label) + len(pemDashes)
}

// pemHeaderLine legge in b[i] una riga di intestazione RFC 1421
// (`Proc-Type: 4,ENCRYPTED`: un nome di lettere e `-` di al più
// pemMaxHeaderName caratteri, `: `, un valore di al più pemMaxHeaderValue byte
// senza `-----`) e dà la posizione dopo il suo a capo; -1 se non c'è.
func pemHeaderLine(b []byte, i int) int {
	j := i
	if j >= len(b) || !isLetter(b[j]) {
		return -1
	}
	for j < len(b) && j-i <= pemMaxHeaderName && (isLetter(b[j]) || b[j] == '-') {
		j++
	}
	if j-i > pemMaxHeaderName || j+1 >= len(b) || b[j] != ':' || b[j+1] != ' ' {
		return -1
	}
	start := j + 2
	for k := start; k <= start+pemMaxHeaderValue && k < len(b); k++ {
		if n := sepLen(b, k); n > 0 {
			if bytes.Contains(b[start:k], pemDashes) {
				return -1
			}
			return k + n
		}
	}
	return -1
}

// pemAfterHeaders: oltre la riga della BEGIN i cui trattini finiscono in b[i],
// il suo a capo e le righe di intestazione RFC 1421 che seguono (spazi davanti
// ammessi); i stessa se la riga della BEGIN non finisce lì (una chiave su una
// riga sola).
func pemAfterHeaders(b []byte, i int) int {
	j := skipBlanks(b, i)
	n := sepLen(b, j)
	if n == 0 {
		return i
	}
	k := j + n
	for h := 0; h < pemMaxHeaders; h++ {
		next := pemHeaderLine(b, skipBlanks(b, k))
		if next < 0 {
			break
		}
		k = next
	}
	return k
}

// pemWholeEnd dice dove finisce, riga END compresa, il blocco intero la cui
// riga BEGIN ha i trattini che finiscono in b[i]; -1 se non c'è.
func pemWholeEnd(b []byte, i int, label []byte) int {
	start := pemAfterHeaders(b, i)
	j, run, longest := start, 0, 0
	for j < len(b) && j-start < pemMaxBody {
		if isB64(b[j]) {
			run++
			longest = max(longest, run)
			j++
			continue
		}
		run = 0
		n := 1
		if b[j] != ' ' && b[j] != '\t' {
			n = sepLen(b, j)
		}
		if n == 0 {
			break
		}
		j += n
	}
	if longest < pemMinRun || j-start > pemMaxBody {
		return -1
	}
	n := pemEndLine(b, j, label)
	if n == 0 {
		return -1
	}
	return j + n
}

// pemTruncatedEnd dice dove finisce una chiave senza blocco intero la cui riga
// BEGIN ha i trattini che finiscono in b[i]; -1 se dopo la riga della BEGIN
// non viene nessuna riga base64.
func pemTruncatedEnd(b []byte, i int, label []byte) int {
	if sepLen(b, skipBlanks(b, i)) == 0 {
		return -1
	}
	j := pemAfterHeaders(b, i)
	// Una riga vuota può chiudere le intestazioni.
	blank := skipBlanks(b, j)
	if n := sepLen(b, blank); n > 0 {
		j = blank + n
	}
	j = skipBlanks(b, j)
	first := b64Run(b, j)
	if first < pemMinRun {
		return -1
	}
	end := j + first
	for {
		next := pemNextLine(b, end)
		if next < 0 {
			break
		}
		run := b64Run(b, next)
		if run < pemMinRun {
			break
		}
		end = next + run
	}
	// L'ultima riga corta di una chiave, se la segue una riga END.
	if last := pemNextLine(b, end); last >= 0 {
		if run := b64Run(b, last); run >= 1 && run < pemMinRun {
			if after := pemNextLine(b, last+run); after >= 0 && bytes.HasPrefix(b[after:], pemEnd) {
				end = last + run
			}
		}
	}
	if endLine := pemNextLine(b, end); endLine >= 0 {
		if n := pemEndLine(b, endLine, label); n > 0 {
			end = endLine + n
		}
	}
	return end
}

// redactPEM oscura ogni chiave privata PEM di [raw], un testo semplice (mai
// JSON serializzato). Una BEGIN che non apre una chiave si salta e la ricerca
// riprende subito dopo `-----BEGIN `: una BEGIN che comincia nei suoi trattini
// di chiusura si vede ancora.
func redactPEM(raw []byte) []byte {
	var out []byte
	from, last := 0, 0
	for {
		k := bytes.Index(raw[from:], pemBegin)
		if k < 0 {
			break
		}
		begin := from + k
		labelStart := begin + len(pemBegin)
		end := -1
		if labelEnd := pemLabelEnd(raw, labelStart); labelEnd >= 0 {
			label := raw[labelStart:labelEnd]
			after := labelEnd + len(pemDashes)
			if end = pemWholeEnd(raw, after, label); end < 0 {
				end = pemTruncatedEnd(raw, after, label)
			}
		}
		if end < 0 {
			from = labelStart
			continue
		}
		out = append(out, raw[last:begin]...)
		out = append(out, redactedPEM...)
		last, from = end, end
	}
	if out == nil {
		return raw
	}
	return append(out, raw[last:]...)
}

// secretMarks: ogni forma che il secondo strato nasconde contiene almeno uno
// di questi byte (`bpgw_`, `ghp_`…, `github_pat_`, `glpat-`…, `AGE-SECRET-KEY-1`,
// `-----BEGIN `). Un testo che non ne ha, come il base64 standard di
// un'immagine (A-Z a-z 0-9 + / =), non può contenerne nessuna e non si scorre
// con le regole: uno screenshot da qualche MB non paga centinaia di ms.
// Lo fissa TestSecretMarksCoverEveryRule.
const secretMarks = "_-"

// scrubString applica a un testo semplice tutte le regole del secondo strato.
func scrubString(s string) string {
	if !strings.ContainsAny(s, secretMarks) {
		return s
	}
	s = clientTokenRE.ReplaceAllString(s, redactedToken)
	s = githubTokenRE.ReplaceAllString(s, redactedToken)
	s = gitlabTokenRE.ReplaceAllString(s, redactedToken)
	s = ageKeyRE.ReplaceAllString(s, redactedAgeKey)
	return string(redactPEM([]byte(s)))
}

// scrubTree oscura ogni stringa (e ogni chiave) di un albero JSON generico;
// changed diventa vero se qualcosa è cambiato.
func scrubTree(v any, changed *bool) any {
	switch x := v.(type) {
	case string:
		if c := scrubString(x); c != x {
			*changed = true
			return c
		}
	case []any:
		for i := range x {
			x[i] = scrubTree(x[i], changed)
		}
	case map[string]any:
		out := make(map[string]any, len(x))
		for k, e := range x {
			ck := scrubString(k)
			if ck != k {
				*changed = true
			}
			out[ck] = scrubTree(e, changed)
		}
		return out
	}
	return v
}

// redact riscrive [res] (un puntatore) con ogni token di client, ogni chiave
// age e ogni chiave privata PEM oscurati. Si lavora sulle stringhe già
// decodificate, una per una (mai sul JSON serializzato: un blocco non può
// attraversare i confini di due stringhe), e il risultato si decodifica in un
// valore nuovo, mai sopra quello vecchio: un campo non può restare com'era.
func redact(res any) error {
	raw, err := json.Marshal(res)
	if err != nil {
		return err
	}
	dec := json.NewDecoder(bytes.NewReader(raw))
	dec.UseNumber()
	var tree any
	if err := dec.Decode(&tree); err != nil {
		return err
	}
	changed := false
	tree = scrubTree(tree, &changed)
	if !changed {
		return nil
	}
	clean, err := json.Marshal(tree)
	if err != nil {
		return err
	}
	rv := reflect.ValueOf(res)
	if rv.Kind() != reflect.Pointer || rv.IsNil() {
		return errors.New("redact: serve un puntatore")
	}
	fresh := reflect.New(rv.Elem().Type())
	if err := json.Unmarshal(clean, fresh.Interface()); err != nil {
		return err
	}
	rv.Elem().Set(fresh.Elem())
	return nil
}

// redactValue è redact; una variabile solo perché un test la faccia fallire.
var redactValue = redact

// redactErr oscura il messaggio di un errore del cuore: arriva al client così
// com'è, e un errore può citare un segreto. Un errore senza segreti passa
// intatto (resta dello stesso tipo). Se il filtro stesso fallisce, al client
// arriva un messaggio fisso, mai l'errore non filtrato.
func redactErr(err error) error {
	msg := err.Error()
	if redactValue(&msg) != nil {
		return errors.New("errore del cuore (messaggio non disponibile)")
	}
	if msg == err.Error() {
		return err
	}
	return errors.New(msg)
}

func clientOf(extra *mcp.RequestExtra) (string, error) {
	if extra == nil || extra.TokenInfo == nil || extra.TokenInfo.UserID == "" {
		return "", errors.New("unauthenticated")
	}
	return extra.TokenInfo.UserID, nil
}

func (f *Front) toolHandler(ctx context.Context, req *mcp.CallToolRequest) (*mcp.CallToolResult, error) {
	id, err := clientOf(req.Extra)
	if err != nil {
		return nil, err
	}
	if !utf8.Valid(req.Params.Arguments) {
		// Il cuore scarterebbe la riga in silenzio (e il client aspetterebbe
		// per sempre): l'errore si dà qui, prima di inoltrare.
		return nil, &jsonrpc.Error{Code: jsonrpc.CodeInvalidParams, Message: "argomenti non validi: non sono UTF-8"}
	}
	params := struct {
		Client    string          `json:"client"`
		Name      string          `json:"name"`
		Arguments json.RawMessage `json:"arguments"`
	}{id, req.Params.Name, req.Params.Arguments}
	if len(params.Arguments) == 0 {
		params.Arguments = json.RawMessage("{}")
	}
	start := f.now()
	cctx, cancel := context.WithTimeout(ctx, f.toolTimeout)
	defer cancel()
	var res mcp.CallToolResult
	err = f.core.Call(cctx, "mcp.tools.call", params, &res)
	f.logCall(id, req.Params.Name, start, err, res.IsError)
	if err != nil {
		if ctx.Err() != nil {
			// Il client ha rinunciato (o la sessione è chiusa): nessuno legge.
			return nil, ctx.Err()
		}
		return failedCall(err, f.toolTimeout), nil
	}
	if err := redact(&res); err != nil {
		return nil, err
	}
	return &res, nil
}

// failedCall trasforma un guasto del cuore in un risultato con isError: il
// modello lo legge (un errore di protocollo spesso no) e sa cosa fare. Il
// messaggio di un errore del cuore passa dal filtro dei segreti.
func failedCall(err error, timeout time.Duration) *mcp.CallToolResult {
	var msg string
	switch {
	case errors.Is(err, core.ErrCoreGone):
		msg = "BrainiacPlus non risponde: l'app si sta chiudendo o riavviando. Riprova fra qualche secondo."
	case errors.Is(err, context.DeadlineExceeded):
		msg = fmt.Sprintf("BrainiacPlus non ha risposto entro %s: lo strumento è stato lasciato andare. "+
			"Se aspettava un clic sul PC, nessuno l'ha dato.", timeout)
	default:
		msg = "Errore di BrainiacPlus: " + redactErr(err).Error()
	}
	return &mcp.CallToolResult{IsError: true, Content: []mcp.Content{&mcp.TextContent{Text: msg}}}
}

// logCall scrive una riga per chiamata nel log del gateway: client, nome
// dello strumento, durata ed esito. Mai gli argomenti né il risultato.
func (f *Front) logCall(client, tool string, start time.Time, err error, isError bool) {
	if f.log == nil {
		return
	}
	outcome := "ok"
	switch {
	case err != nil:
		outcome = "guasto: " + callFailure(err)
	case isError:
		outcome = "isError"
	}
	ms := f.now().Sub(start).Milliseconds()
	f.logMu.Lock()
	defer f.logMu.Unlock()
	fmt.Fprintf(f.log, "tool %s client=%s %d ms %s\n", strconv.Quote(tool), client, ms, outcome)
}

// callFailure dà il tipo di un guasto, senza il suo testo (che può citare
// argomenti o percorsi).
func callFailure(err error) string {
	var ce *core.Error
	switch {
	case errors.Is(err, core.ErrCoreGone):
		return "cuore chiuso"
	case errors.Is(err, context.DeadlineExceeded):
		return "tempo scaduto"
	case errors.Is(err, context.Canceled):
		return "annullata dal client"
	case errors.As(err, &ce):
		return "errore del cuore (" + strconv.Quote(ce.Code) + ")"
	default:
		return "errore"
	}
}

func (f *Front) readHandler(ctx context.Context, req *mcp.ReadResourceRequest) (*mcp.ReadResourceResult, error) {
	id, err := clientOf(req.Extra)
	if err != nil {
		return nil, err
	}
	params := struct {
		Client string `json:"client"`
		URI    string `json:"uri"`
	}{id, req.Params.URI}
	var res mcp.ReadResourceResult
	if err := f.core.Call(ctx, "mcp.resources.read", params, &res); err != nil {
		return nil, redactErr(err)
	}
	if err := redact(&res); err != nil {
		return nil, err
	}
	return &res, nil
}

// markSeen manda `client.seen` al cuore, al più una volta al minuto per client.
func (f *Front) markSeen(id string) {
	n, ok := f.core.(notifier)
	if !ok {
		return
	}
	now := f.now()
	f.seenMu.Lock()
	last, seen := f.lastSeen[id]
	if seen && now.Sub(last) < seenEvery {
		f.seenMu.Unlock()
		return
	}
	f.lastSeen[id] = now
	f.seenMu.Unlock()
	_ = n.Notify("client.seen", map[string]string{"client": id, "at": now.UTC().Format(time.RFC3339)})
}

// Handler è l'endpoint MCP: bearer obbligatorio, il verificatore cerca il
// token nel registro e mette l'id del client in UserID. Il token non esce da
// qui, né verso il cuore né nei log.
func (f *Front) Handler(reg *clients.Registry) http.Handler {
	verify := func(_ context.Context, token string, _ *http.Request) (*auth.TokenInfo, error) {
		c, ok := reg.Verify(token)
		if !ok {
			return nil, auth.ErrInvalidToken
		}
		f.markSeen(c.ID)
		return &auth.TokenInfo{UserID: c.ID}, nil
	}
	mcpHandler := mcp.NewStreamableHTTPHandler(func(*http.Request) *mcp.Server {
		f.mu.RLock()
		defer f.mu.RUnlock()
		return f.server
	}, &mcp.StreamableHTTPOptions{SessionTimeout: 30 * time.Minute})
	// Le risposte a chi non ha il token (401) hanno il tempo massimo di
	// scrittura; passato il bearer, lo stream SSE non ne ha.
	authed := edge.WithoutWriteDeadline(mcpHandler)
	return edge.WithWriteDeadline(edge.HealthWriteTimeout,
		auth.RequireBearerToken(verify, &auth.RequireBearerTokenOptions{AllowMissingExpiration: true})(authed))
}
