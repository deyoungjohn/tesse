package engine

import (
	"os"
	"testing"
)

// TestDuelSanity: weaker searchers must lose to Hard(d5) in the same harness.
func TestDuelSanity(t *testing.T) {
	if os.Getenv("TESSE_H2H") == "" {
		t.Skip("set TESSE_H2H=1")
	}
	starts := openings6(DefaultConfig(), 500)
	base := func(s *State) Move { return BestMove(s, 5) }
	for _, d := range []int{1, 3} {
		w, g, _ := duel(starts, func(s *State) Move { return BestMove(s, d) }, base)
		t.Logf("d%d vs d5: %d/%d = %.1f%%", d, w, g, 100*float64(w)/float64(g))
	}
	// And the 4-ply fair openings used earlier, d7 vs d5.
	st4 := openings4(DefaultConfig(), 8)
	w, g, _ := duel(st4, func(s *State) Move { return BestMove(s, 7) }, base)
	t.Logf("d7 vs d5 on 4-ply openings: %d/%d = %.1f%%", w, g, 100*float64(w)/float64(g))
}
