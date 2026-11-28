package engine

import (
	"os"
	"testing"
)

// mirrorOf reflects a move across the center column (x -> 4-x).
func mirrorOf(m Move) Move {
	return Move{FromX: 4 - m.FromX, FromY: m.FromY, ToX: 4 - m.ToX, ToY: m.ToY, IsFortify: m.IsFortify}
}

func legalHas(s *State, mv Move) bool {
	for _, m := range s.LegalMoves() {
		if m == mv {
			return true
		}
	}
	return false
}

type outcome struct{ p1, p2, draws, games, plies int }

func (o outcome) pct() float64 { return 100 * float64(o.p1) / float64(o.games) }

// playMirror: P1 searches at depth d; P2 mirrors P1's last move when legal,
// otherwise searches at depth d2. drawOnFullTie scores full ties as draws.
func playMirror(cfg Config, d, d2 int, mirror, drawOnFullTie bool) outcome {
	var o outcome
	for _, start := range openings4(cfg, 8) {
		s := start
		var last Move
		haveLast := false
		for s.Winner == 0 {
			var mv Move
			if s.Turn == 1 {
				mv = BestMove(&s, d)
				last, haveLast = mv, true
			} else if mirror && haveLast && legalHas(&s, mirrorOf(last)) {
				mv = mirrorOf(last)
			} else {
				mv = BestMove(&s, d2)
			}
			_ = s.Apply(mv)
		}
		o.games++
		o.plies += s.TurnCount
		fullTie := s.WinReason == "tiebreak" && s.Score[1] == s.Score[2] && s.Control(1) == s.Control(2) && s.Units(1) == s.Units(2)
		switch {
		case drawOnFullTie && fullTie:
			o.draws++
		case s.Winner == 1:
			o.p1++
		default:
			o.p2++
		}
	}
	return o
}

// TestMirrorStrategy measures whether P2 profits from mirroring P1. Run:
//
//	TESSE_SWEEP=1 go test -v -run Mirror ./engine
func TestMirrorStrategy(t *testing.T) {
	if os.Getenv("TESSE_SWEEP") == "" {
		t.Skip("set TESSE_SWEEP=1")
	}
	for _, tie := range []struct {
		name string
		w    uint8
		draw bool
	}{{"full tie->P2 (current)", 2, false}, {"full tie->P1", 1, false}, {"full tie->draw", 2, true}} {
		cfg := DefaultConfig()
		cfg.TieWinner = tie.w
		for _, d := range []int{2, 3, 4, 5} {
			s := playMirror(cfg, d, d, false, tie.draw)
			m := playMirror(cfg, d, d, true, tie.draw)
			t.Logf("%-22s d%d | search-vs-search P1 %5.1f%% draws %3d | P2 MIRROR: P1 %5.1f%% draws %3d (P2 %d) plies %.1f",
				tie.name, d, s.pct(), s.draws, m.pct(), m.draws, m.p2, float64(m.plies)/float64(m.games))
		}
	}
}
