package engine

import (
	"math"
	"os"
	"testing"
)

// TestKomi: 10,000 games per (komi, depth); Player 2 starts with `komi`
// Territory points, like komi in Go.
//
//	TESSE_KOMI=1 go test -v -run Komi -timeout 120m ./engine
func TestKomi(t *testing.T) {
	if os.Getenv("TESSE_KOMI") == "" {
		t.Skip("set TESSE_KOMI=1")
	}
	base := openings6(DefaultConfig(), 10000)
	for _, komi := range []int{1, 2} {
		starts := make([]State, len(base))
		for i, s := range base {
			s.Score[2] += komi
			starts[i] = s
		}
		for _, d := range []int{1, 3, 5} {
			r := playParallel(starts, d)
			p := float64(r.p1) / float64(r.games)
			ci := 1.96 * math.Sqrt(p*(1-p)/float64(r.games))
			t.Logf("komi %d  d%d  P1 %.1f%% ± %.1f%%  | tiebreaks %d  control %d", komi, d, 100*p, 100*ci, r.reasons["tiebreak"], r.reasons["control"])
		}
	}
}
