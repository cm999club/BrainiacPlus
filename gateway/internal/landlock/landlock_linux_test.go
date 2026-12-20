//go:build linux

package landlock

import (
	"errors"
	"net"
	"os"
	"os/exec"
	"path/filepath"
	"runtime"
	"strings"
	"syscall"
	"testing"
)

// Il test applica le regole in un processo figlio (il binario stesso dei
// test): Landlock non si toglie, e il processo dei test deve restare libero.
const helperEnv = "LANDLOCK_TEST_HELPER"

func TestMain(m *testing.M) {
	if os.Getenv(helperEnv) != "" {
		os.Exit(helper(os.Getenv(helperEnv)))
	}
	os.Exit(m.Run())
}

func helper(mode string) int {
	runtime.LockOSThread()
	allowed, denied := os.Getenv("LL_ALLOWED"), os.Getenv("LL_DENIED")
	_, err := Apply(Policy{
		// Un percorso che manca si salta, non ferma le regole.
		Write: []string{allowed, filepath.Join(allowed, "manca", "ancora")},
		Unix:  []string{allowed},
		Scope: true,
	})
	if err != nil {
		os.Stdout.WriteString("apply: " + err.Error())
		return 3
	}
	switch mode {
	case "write":
		if err := os.WriteFile(filepath.Join(allowed, "ok"), []byte("x"), 0o600); err != nil {
			os.Stdout.WriteString("allowed: " + err.Error())
			return 4
		}
		err := os.WriteFile(filepath.Join(denied, "no"), []byte("x"), 0o600)
		if !errors.Is(err, syscall.EACCES) {
			os.Stdout.WriteString("denied: " + errString(err))
			return 5
		}
		// Leggere fuori resta permesso.
		if _, err := os.ReadFile(filepath.Join(denied, "seed")); err != nil {
			os.Stdout.WriteString("read: " + err.Error())
			return 6
		}
	case "unix":
		c, err := net.Dial("unix", os.Getenv("LL_SOCKET"))
		if err == nil {
			c.Close()
			os.Stdout.WriteString("socket fuori raggiunto")
			return 7
		}
	case "abstract":
		c, err := net.Dial("unix", "@"+os.Getenv("LL_SOCKET"))
		if err == nil {
			c.Close()
			os.Stdout.WriteString("socket astratto fuori raggiunto")
			return 8
		}
	}
	return 0
}

func errString(err error) string {
	if err == nil {
		return "nessun errore"
	}
	return err.Error()
}

func runHelper(t *testing.T, mode string, env ...string) {
	t.Helper()
	cmd := exec.Command(os.Args[0], "-test.run=^$")
	cmd.Env = append(os.Environ(), append([]string{helperEnv + "=" + mode}, env...)...)
	out, err := cmd.CombinedOutput()
	if err != nil {
		t.Fatalf("figlio %s: %v: %s", mode, err, strings.TrimSpace(string(out)))
	}
}

func dirs(t *testing.T) (string, string) {
	allowed, denied := t.TempDir(), t.TempDir()
	if err := os.WriteFile(filepath.Join(denied, "seed"), []byte("s"), 0o600); err != nil {
		t.Fatal(err)
	}
	return allowed, denied
}

func needABI(t *testing.T, min int) {
	t.Helper()
	if abi := ABI(); abi < min {
		t.Skipf("il kernel offre Landlock ABI %d, il test chiede la %d", abi, min)
	}
}

func TestApplyLimitsWritesToTheGivenFolders(t *testing.T) {
	needABI(t, 1)
	allowed, denied := dirs(t)
	runHelper(t, "write", "LL_ALLOWED="+allowed, "LL_DENIED="+denied)
	if _, err := os.Stat(filepath.Join(denied, "no")); err == nil {
		t.Fatal("il file vietato esiste")
	}
}

func TestApplyBlocksAbstractSocketsOutside(t *testing.T) {
	needABI(t, 6)
	name := "brainiac-landlock-test-" + filepath.Base(t.TempDir())
	ln, err := net.Listen("unix", "@"+name)
	if err != nil {
		t.Skipf("niente socket astratti qui: %v", err)
	}
	defer ln.Close()
	allowed, denied := dirs(t)
	runHelper(t, "abstract", "LL_ALLOWED="+allowed, "LL_DENIED="+denied, "LL_SOCKET="+name)
}

func TestApplyBlocksPathSocketsOutside(t *testing.T) {
	needABI(t, 9)
	allowed, denied := dirs(t)
	sock := filepath.Join(denied, "agent.sock")
	ln, err := net.Listen("unix", sock)
	if err != nil {
		t.Fatal(err)
	}
	defer ln.Close()
	runHelper(t, "unix", "LL_ALLOWED="+allowed, "LL_DENIED="+denied, "LL_SOCKET="+sock)
}
