package engine

import (
	"os"
	"testing"
)

// TestDeepBalance: depth-6 self-play on the fair openings (slow).
//
//	TESSE_DEEP=1 go test -v -run Deep -timeout 60m ./engine
func TestDeepBalance(t *testing.T) {
	if os.Getenv("TESSE_DEEP") == "" {
		t.Skip("set TESSE_DEEP=1")
	}
	starts := openings4(DefaultConfig(), 8)
	t.Logf("default d6 vs d6 : %v", playFrom(starts, 6))
}
