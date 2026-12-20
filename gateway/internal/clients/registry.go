// Package clients è il registro dei client del gateway (Claude Code, Claude
// Desktop): il cuore Dart ne è il proprietario e manda solo le impronte
// SHA-256 dei token; qui si verifica il token presentato.
package clients

import (
	"context"
	"crypto/sha256"
	"crypto/subtle"
	"encoding/hex"
	"encoding/json"
	"errors"
	"sync"

	"brainiacplus/gateway/internal/core"
)

// Permissions sono spenti per difetto.
type Permissions struct {
	SocialPublish bool `json:"socialPublish"`
	RunAgent      bool `json:"runAgent"`
}

// Client è una riga del registro.
type Client struct {
	ID          string      `json:"id"`
	Name        string      `json:"name"`
	Kind        string      `json:"kind"`
	TokenSHA256 string      `json:"tokenSha256"`
	Permissions Permissions `json:"permissions"`
}

// Registry è il registro corrente, sostituito per intero da ogni Set.
type Registry struct {
	mu      sync.RWMutex
	clients []Client
}

// NewRegistry crea un registro vuoto: nessun token è valido.
func NewRegistry() *Registry { return &Registry{} }

var errBadHash = errors.New("clients: tokenSha256 must be 64 lowercase hex digits")

func validHash(h string) bool {
	if len(h) != 64 {
		return false
	}
	for i := 0; i < len(h); i++ {
		c := h[i]
		if !(c >= '0' && c <= '9' || c >= 'a' && c <= 'f') {
			return false
		}
	}
	return true
}

// Set sostituisce il registro. Se una impronta non è di 64 cifre
// esadecimali minuscole, restituisce errore e il registro resta invariato.
func (r *Registry) Set(cs []Client) error {
	for _, c := range cs {
		if !validHash(c.TokenSHA256) {
			return errBadHash
		}
	}
	next := append([]Client(nil), cs...)
	r.mu.Lock()
	r.clients = next
	r.mu.Unlock()
	return nil
}

// Verify cerca il client del token presentato. Confronta a tempo costante
// con tutte le voci, senza uscire alla prima corrispondenza.
func (r *Registry) Verify(token string) (Client, bool) {
	sum := sha256.Sum256([]byte(token))
	presented := []byte(hex.EncodeToString(sum[:]))

	r.mu.RLock()
	defer r.mu.RUnlock()
	var found Client
	ok := 0
	for _, c := range r.clients {
		if subtle.ConstantTimeCompare(presented, []byte(c.TokenSHA256)) == 1 {
			found = c
			ok = 1
		}
	}
	return found, ok == 1
}

// HandleSet serve `clients.set {clients: [...]}`.
func (r *Registry) HandleSet(_ context.Context, params json.RawMessage) (any, error) {
	var p struct {
		Clients []Client `json:"clients"`
	}
	if err := json.Unmarshal(params, &p); err != nil || p.Clients == nil {
		return nil, &core.Error{Code: "badRequest", Message: "Registro dei client non valido."}
	}
	if err := r.Set(p.Clients); err != nil {
		return nil, &core.Error{Code: "badRequest", Message: "Impronta del token non valida."}
	}
	return map[string]int{"clients": len(p.Clients)}, nil
}
