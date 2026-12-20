package core

import (
	"context"
	"errors"
	"fmt"
)

// ErrProtocolMismatch: il cuore parla un'altra versione del protocollo.
var ErrProtocolMismatch = errors.New("core: protocol version mismatch")

// CoreInfo è la risposta del cuore a `hello`.
type CoreInfo struct {
	Protocol int    `json:"protocol"`
	Core     string `json:"core"`
}

type helloParams struct {
	Protocol int    `json:"protocol"`
	Gateway  string `json:"gateway"`
}

// Hello apre il canale: dice la versione del gateway e verifica quella del
// protocollo.
func Hello(ctx context.Context, c *Conn, gatewayVersion string) (CoreInfo, error) {
	var info CoreInfo
	err := c.Call(ctx, "hello", helloParams{Protocol: ProtocolVersion, Gateway: gatewayVersion}, &info)
	if err != nil {
		return CoreInfo{}, err
	}
	if info.Protocol != ProtocolVersion {
		return info, fmt.Errorf("%w: core speaks %d, gateway %d", ErrProtocolMismatch, info.Protocol, ProtocolVersion)
	}
	return info, nil
}
