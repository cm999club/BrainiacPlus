//go:build linux

package landlock

import (
	"errors"
	"fmt"
	"runtime"
	"unsafe"

	"golang.org/x/sys/unix"
)

// rulesetAttr è struct landlock_ruleset_attr fino a `scoped` (ABI 6): il
// kernel accetta una struttura più corta della sua.
type rulesetAttr struct {
	handledAccessFs  uint64
	handledAccessNet uint64
	scoped           uint64
}

// ABI è la versione di Landlock del kernel in esecuzione; 0 se manca.
func ABI() int {
	v, _, errno := unix.Syscall(unix.SYS_LANDLOCK_CREATE_RULESET, 0, 0,
		unix.LANDLOCK_CREATE_RULESET_VERSION)
	if errno != 0 {
		return 0
	}
	return int(v)
}

// Apply applica [Policy] al thread che chiama, che deve essere quello che
// poi esegue il comando (runtime.LockOSThread, poi syscall.Exec): Landlock
// e no_new_privs valgono per thread, ed execve tiene solo il chiamante.
// Accende no_new_privs. Un percorso che manca si salta; ogni altro errore
// ferma tutto e niente è applicato a metà: il chiamante non esegue.
func Apply(p Policy) (Applied, error) {
	abi := ABI()
	if abi < 1 {
		return Applied{}, ErrUnsupported
	}
	pl := planFor(abi, p)
	attr := rulesetAttr{handledAccessFs: pl.handled, scoped: pl.scoped}
	// Sempre la struttura intera: un kernel più vecchio accetta i campi che
	// non conosce se valgono zero (copy_struct_from_user), e sotto l'ABI 6
	// `scoped` è zero.
	size := unsafe.Sizeof(attr)
	fd, _, errno := unix.Syscall(unix.SYS_LANDLOCK_CREATE_RULESET,
		uintptr(unsafe.Pointer(&attr)), size, 0)
	runtime.KeepAlive(&attr)
	if errno != 0 {
		return Applied{}, fmt.Errorf("landlock: regole non create: %w", errno)
	}
	ruleset := int(fd)
	defer unix.Close(ruleset)

	out := Applied{ABI: abi, ResolveUnix: pl.unix != 0, Scoped: pl.scoped != 0}
	rights := map[string]uint64{}
	var order []string
	add := func(paths []string, access uint64) {
		for _, path := range paths {
			if access == 0 || path == "" {
				continue
			}
			if _, ok := rights[path]; !ok {
				order = append(order, path)
			}
			rights[path] |= access
		}
	}
	add(p.Write, pl.write)
	add(p.Unix, pl.unix)
	for _, path := range order {
		added, err := addPathRule(ruleset, path, rights[path])
		if err != nil {
			return Applied{}, err
		}
		if added {
			out.Rules++
		}
	}
	if err := unix.Prctl(unix.PR_SET_NO_NEW_PRIVS, 1, 0, 0, 0); err != nil {
		return Applied{}, fmt.Errorf("landlock: no_new_privs: %w", err)
	}
	if _, _, errno := unix.Syscall(unix.SYS_LANDLOCK_RESTRICT_SELF,
		uintptr(ruleset), 0, 0); errno != 0 {
		return Applied{}, fmt.Errorf("landlock: regole non applicate: %w", errno)
	}
	return out, nil
}

func addPathRule(ruleset int, path string, access uint64) (bool, error) {
	fd, err := unix.Open(path, unix.O_PATH|unix.O_CLOEXEC, 0)
	if err != nil {
		if errors.Is(err, unix.ENOENT) || errors.Is(err, unix.ENOTDIR) {
			return false, nil
		}
		return false, fmt.Errorf("landlock: %s: %w", path, err)
	}
	defer unix.Close(fd)
	var st unix.Stat_t
	if err := unix.Fstat(fd, &st); err != nil {
		return false, fmt.Errorf("landlock: %s: %w", path, err)
	}
	if st.Mode&unix.S_IFMT != unix.S_IFDIR {
		access &= fileOnly
		if access == 0 {
			return false, nil
		}
	}
	attr := unix.LandlockPathBeneathAttr{
		Allowed_access: access,
		Parent_fd:      int32(fd),
	}
	_, _, errno := unix.Syscall6(unix.SYS_LANDLOCK_ADD_RULE, uintptr(ruleset),
		unix.LANDLOCK_RULE_PATH_BENEATH, uintptr(unsafe.Pointer(&attr)), 0, 0, 0)
	runtime.KeepAlive(&attr)
	if errno != 0 {
		return false, fmt.Errorf("landlock: regola per %s: %w", path, errno)
	}
	return true, nil
}
