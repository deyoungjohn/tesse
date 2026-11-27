package tesse

import (
	"testing"

	"gno.land/p/nt/ufmt/v0"
)

func countForts(g [25]Cell, p uint8) int {
	n := 0
	for _, c := range g {
		if c == fortCell(p) {
			n++
		}
	}
	return n
}

// evalFor scores a position for player p with the blueprint's housebot
// heuristic: 30*(units) + 15*(control) + 5*(forts), plus a big bonus for a win.
func evalFor(m *Match, p uint8) int {
	if m.IsFinished() {
		if m.WinnerNum() == p {
			return 100000
		}
		return -100000
	}
	o := 3 - p
	return 30*(countUnits(m.Grid, p)-countUnits(m.Grid, o)) +
		15*(countControl(m.Grid, p)-countControl(m.Grid, o)) +
		5*(countForts(m.Grid, p)-countForts(m.Grid, o))
}

func applyOn(c *Match, mv Move) {
	if mv.IsFortify {
		c.ApplyFortify(c.Turn, mv.FromX, mv.FromY, 0)
	} else {
		c.ApplyMove(c.Turn, mv.FromX, mv.FromY, mv.ToX, mv.ToY, 0)
	}
}

// greedy picks the move with the best 1-ply score; ties broken by seed.
func greedy(m *Match, seed int) Move {
	legal := m.LegalMoves()
	best, bestScore := legal[0], -1<<30
	for i := range legal {
		mv := legal[(i+seed)%len(legal)]
		c := *m
		applyOn(&c, mv)
		s := evalFor(&c, m.Turn)
		if s > bestScore {
			best, bestScore = mv, s
		}
	}
	return best
}

func TestMatchLengthGreedy(t *testing.T) {
	out := ""
	sum := 0
	for seed := 0; seed < 8; seed++ {
		m := newStarted()
		step := 0
		for !m.IsFinished() {
			applyOn(m, greedy(m, seed*5+step))
			step++
		}
		sum += m.TurnCount
		out += ufmt.Sprintf(" %d(%s,P%d)", m.TurnCount, m.WinReason, m.WinnerNum())
	}
	t.Logf("greedy-vs-greedy lengths:%s avg=%d", out, sum/8)
}
