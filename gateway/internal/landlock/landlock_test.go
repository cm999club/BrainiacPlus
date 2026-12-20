package landlock

import "testing"

func TestPlanGrowsWithTheABI(t *testing.T) {
	p := Policy{Write: []string{"/p"}, Unix: []string{"/run"}, Scope: true}

	v1 := planFor(1, p)
	if v1.handled&accessFsRefer != 0 || v1.handled&accessFsTruncate != 0 {
		t.Fatalf("ABI 1 non conosce refer e truncate: %#x", v1.handled)
	}
	if v1.scoped != 0 || v1.unix != 0 {
		t.Fatalf("ABI 1 senza scope né resolve_unix: %+v", v1)
	}

	v6 := planFor(6, p)
	if v6.handled&(accessFsRefer|accessFsTruncate) != accessFsRefer|accessFsTruncate {
		t.Fatalf("ABI 6 gestisce refer e truncate: %#x", v6.handled)
	}
	if v6.scoped != scopeAbstractUnixSocket|scopeSignal {
		t.Fatalf("ABI 6 con Scope: %#x", v6.scoped)
	}
	if v6.handled&accessFsResolveUnix != 0 {
		t.Fatal("resolve_unix arriva solo con l'ABI 9")
	}

	v9 := planFor(9, p)
	if v9.handled&accessFsResolveUnix == 0 || v9.unix != accessFsResolveUnix {
		t.Fatalf("ABI 9 gestisce resolve_unix: %+v", v9)
	}
}

func TestPlanNeverHandlesReadingOrExecuting(t *testing.T) {
	// Cosa si legge lo decide bubblewrap: Landlock non deve rompere la
	// lettura di un file qualunque.
	for abi := 1; abi <= 12; abi++ {
		h := planFor(abi, Policy{Scope: true}).handled
		if h&(accessFsReadFile|accessFsReadDir|accessFsExecute|accessFsIoctlDev) != 0 {
			t.Fatalf("ABI %d gestisce lettura o esecuzione: %#x", abi, h)
		}
	}
}

func TestPlanWithoutScopeLeavesItOff(t *testing.T) {
	if planFor(9, Policy{}).scoped != 0 {
		t.Fatal("senza Scope niente scope")
	}
}
