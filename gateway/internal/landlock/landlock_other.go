//go:build !linux

package landlock

// ABI è 0 fuori da Linux.
func ABI() int { return 0 }

// Apply fuori da Linux non applica niente: fallisce sempre.
func Apply(Policy) (Applied, error) { return Applied{}, ErrUnsupported }
