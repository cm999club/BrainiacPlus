// Package landlock è il secondo muro dei comandi `run` dell'agente: regole
// Landlock del kernel applicate dentro bubblewrap, subito prima di eseguire
// il comando. Bubblewrap decide cosa si vede; Landlock decide dove si scrive
// e a quali socket ci si collega, anche dove un montaggio non arriva (un
// file nella home, un socket aperto dopo la scansione).
//
// Le regole crescono con l'ABI del kernel: sul 7.0 di Ubuntu meno, sul 7.4
// tutte quelle che il pacchetto conosce. Il pacchetto non ripiega mai da
// solo: se il kernel non ha Landlock, [Apply] fallisce e chi chiama non
// esegue il comando.
package landlock

import "errors"

// ErrUnsupported: il kernel non offre Landlock (assente, spento o senza
// l'LSM nella lista).
var ErrUnsupported = errors.New("landlock: il kernel non lo offre")

// Policy dice cosa resta permesso a un comando.
type Policy struct {
	// Write sono le cartelle (o i file) sotto cui si crea, scrive, rinomina
	// e cancella. Fuori da queste, niente scritture. I percorsi che non
	// esistono si saltano.
	Write []string
	// Unix sono le cartelle sotto cui ci si collega a un socket UNIX per
	// percorso creato fuori dal comando (ABI 9, RESOLVE_UNIX). Fuori da
	// queste, il collegamento è rifiutato. Ignorato sotto l'ABI 9.
	Unix []string
	// Scope limita socket UNIX astratti e segnali al dominio del comando
	// (ABI 6). Ignorato sotto l'ABI 6.
	Scope bool
}

// Applied dice cosa è stato applicato davvero.
type Applied struct {
	ABI         int
	ResolveUnix bool
	Scoped      bool
	Rules       int
}

// Diritti d'accesso ai file (uapi linux/landlock.h).
const (
	accessFsExecute     uint64 = 1 << 0
	accessFsWriteFile   uint64 = 1 << 1
	accessFsReadFile    uint64 = 1 << 2
	accessFsReadDir     uint64 = 1 << 3
	accessFsRemoveDir   uint64 = 1 << 4
	accessFsRemoveFile  uint64 = 1 << 5
	accessFsMakeChar    uint64 = 1 << 6
	accessFsMakeDir     uint64 = 1 << 7
	accessFsMakeReg     uint64 = 1 << 8
	accessFsMakeSock    uint64 = 1 << 9
	accessFsMakeFifo    uint64 = 1 << 10
	accessFsMakeBlock   uint64 = 1 << 11
	accessFsMakeSym     uint64 = 1 << 12
	accessFsRefer       uint64 = 1 << 13 // ABI 2
	accessFsTruncate    uint64 = 1 << 14 // ABI 3
	accessFsIoctlDev    uint64 = 1 << 15 // ABI 5
	accessFsResolveUnix uint64 = 1 << 16 // ABI 9

	scopeAbstractUnixSocket uint64 = 1 << 0 // ABI 6
	scopeSignal             uint64 = 1 << 1 // ABI 6
)

// fileOnly sono i diritti che valgono anche su un file (non una cartella):
// una regola su un file con altri diritti il kernel la rifiuta.
const fileOnly = accessFsExecute | accessFsWriteFile | accessFsReadFile |
	accessFsTruncate | accessFsIoctlDev | accessFsResolveUnix

// writeAccess sono i diritti di scrittura che il kernel di questa ABI
// conosce. Lettura ed esecuzione non si gestiscono: cosa si vede lo decide
// bubblewrap.
func writeAccess(abi int) uint64 {
	a := accessFsWriteFile | accessFsRemoveDir | accessFsRemoveFile |
		accessFsMakeChar | accessFsMakeDir | accessFsMakeReg |
		accessFsMakeSock | accessFsMakeFifo | accessFsMakeBlock |
		accessFsMakeSym
	if abi >= 2 {
		a |= accessFsRefer
	}
	if abi >= 3 {
		a |= accessFsTruncate
	}
	return a
}

// plan è la parte pura di [Apply]: i diritti gestiti e lo scope per l'ABI.
type plan struct {
	handled uint64
	write   uint64
	unix    uint64
	scoped  uint64
}

func planFor(abi int, p Policy) plan {
	w := writeAccess(abi)
	pl := plan{handled: w, write: w}
	if abi >= 9 {
		pl.handled |= accessFsResolveUnix
		pl.unix = accessFsResolveUnix
	}
	if abi >= 6 && p.Scope {
		pl.scoped = scopeAbstractUnixSocket | scopeSignal
	}
	return pl
}
