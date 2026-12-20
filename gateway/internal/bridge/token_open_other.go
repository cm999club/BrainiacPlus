//go:build !unix

package bridge

import (
	"errors"
	"os"
)

// errTokenUnsupported: fuori dai sistemi unix (Windows) i bit 0600 non dicono
// chi può leggere il file, e il controllo vero (le ACL) non è ancora scritto.
// Il ponte rifiuta il token invece di fidarsi di un controllo che non vale.
var errTokenUnsupported = errors.New(
	"il ponte non legge ancora il token su questo sistema (manca il controllo dei permessi)")

func openToken(string) (*os.File, error) { return nil, errTokenUnsupported }

func tokenPlatformRefusal() error { return errTokenUnsupported }
