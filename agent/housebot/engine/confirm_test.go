package engine

import (
	"os"
	"testing"
)

// openings4 lists every 4-ply opening (2 random actions per side), keeping
// every stride-th one so both seats get the same number of unsearched moves.
func openings4(cfg Config, stride int) []State {
	var out []State
	n := 0
	root := New(cfg)
	var rec func(s State, depth int)
	rec = func(s State, depth int) {
		if s.Winner != 0 {
			return
		}
		if depth == 4 {
			if n%stride == 0 {
				out = append(out, s)
			}
			n++
			return
		}
		for _, m := range s.LegalMoves() {
			c := s
			_ = c.Apply(m)
			rec(c, depth+1)
		}
	}
	rec(root, 0)
	return out
}

func playFrom(starts []State, d int) result {
	r := result{reasons: map[string]int{}}
	for _, s := range starts {
		for s.Winner == 0 {
			_ = s.Apply(BestMove(&s, d))
		}
		r.games++
		r.plies += s.TurnCount
		r.reasons[s.WinReason]++
		if s.Winner == 1 {
			r.p1++
		} else {
			r.p2++
		}
	}
	return r
}

// TestConfirmCandidates: larger samples for the leading rule variants.
func TestConfirmCandidates(t *testing.T) {
	if os.Getenv("TESSE_SWEEP") == "" {
		t.Skip("set TESSE_SWEEP=1")
	}
	for _, c := range []struct {
		name  string
		cap   int
		tie   uint8
		score bool
	}{
		{"V0 current  cap16 tie->P2", 16, 2, false},
		{"V1 score    cap14 tie->P1", 14, 1, true},
		{"V1 score    cap14 tie->P2", 14, 2, true},
		{"V1 score    cap16 tie->P2", 16, 2, true},
	} {
		cfg := DefaultConfig()
		cfg.MaxTurns, cfg.TieWinner, cfg.ScoreTiebreak = c.cap, c.tie, c.score
		starts := openings4(cfg, 8)
		for _, d := range []int{2, 3, 4, 5} {
			t.Logf("%s d%d: %v", c.name, d, playFrom(starts, d))
		}
	}
}
