package main

import (
	"errors"
	"flag"
	"fmt"
	"io"
	"os"
	"path/filepath"
	"runtime"
	"strings"
	"syscall"

	"brainiacplus/gateway/internal/landlock"
)

// exitNotRun è l'uscita di un comando che la sandbox non ha eseguito: la
// stessa 126 che `run` usa per i suoi rifiuti.
const exitNotRun = 126

// stringList è un flag che si ripete (--write A --write B).
type stringList []string

func (s *stringList) String() string     { return strings.Join(*s, ",") }
func (s *stringList) Set(v string) error { *s = append(*s, v); return nil }

// runLandlockABI stampa l'ABI di Landlock del kernel (0 se manca): l'app la
// legge una volta per sessione, prima di usare landlock-exec.
func runLandlockABI(stdout io.Writer) int {
	fmt.Fprintln(stdout, landlock.ABI())
	return exitOK
}

// execFunc è syscall.Exec; una variabile solo perché il test non sostituisca
// il proprio processo.
var execFunc = syscall.Exec

// runLandlockExec applica le regole e poi esegue il comando al suo posto:
//
//	brainiac-gateway landlock-exec [--min-abi N] [--write DIR]… [--unix DIR]… [--scope] -- /percorso/assoluto args…
//
// Non ripiega mai: kernel senza Landlock, ABI sotto --min-abi, un percorso
// che non si apre o un comando non assoluto = uscita 126, niente eseguito.
func runLandlockExec(args []string, stderr io.Writer) int {
	fs := flag.NewFlagSet("landlock-exec", flag.ContinueOnError)
	fs.SetOutput(stderr)
	var write, unixDirs stringList
	fs.Var(&write, "write", "cartella dove si scrive (si ripete)")
	fs.Var(&unixDirs, "unix", "cartella dei socket UNIX raggiungibili (si ripete)")
	scope := fs.Bool("scope", false, "socket astratti e segnali solo dentro il comando")
	minABI := fs.Int("min-abi", 1, "ABI minima di Landlock")
	if err := fs.Parse(args); err != nil {
		return exitNotRun
	}
	argv := fs.Args()
	if len(argv) == 0 || !filepath.IsAbs(argv[0]) {
		fmt.Fprintln(stderr, "landlock-exec: serve un comando con percorso assoluto dopo --")
		return exitNotRun
	}
	for _, p := range append(append([]string{}, write...), unixDirs...) {
		if !filepath.IsAbs(p) {
			fmt.Fprintf(stderr, "landlock-exec: percorso non assoluto: %q\n", p)
			return exitNotRun
		}
	}
	if abi := landlock.ABI(); abi < *minABI {
		fmt.Fprintf(stderr, "landlock-exec: il kernel offre Landlock ABI %d, ne serve almeno %d\n", abi, *minABI)
		return exitNotRun
	}
	// Regole e exec sullo stesso thread: execve tiene solo quello.
	runtime.LockOSThread()
	if _, err := landlock.Apply(landlock.Policy{
		Write: write,
		Unix:  unixDirs,
		Scope: *scope,
	}); err != nil {
		if errors.Is(err, landlock.ErrUnsupported) {
			fmt.Fprintln(stderr, "landlock-exec: il kernel non offre Landlock")
		} else {
			fmt.Fprintln(stderr, "landlock-exec:", err)
		}
		return exitNotRun
	}
	err := execFunc(argv[0], argv, os.Environ())
	fmt.Fprintf(stderr, "landlock-exec: %s non parte: %v\n", argv[0], err)
	return exitNotRun
}
