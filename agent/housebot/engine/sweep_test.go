package engine

import (
	"os"
	"testing"
)

// TestRulesSweep explores rule variants for seat balance. Run with:
//
//	TESSE_SWEEP=1 go test -v -run Sweep ./engine
func TestRulesSweep(t *testing.T) {
	if os.Getenv("TESSE_SWEEP") == "" {
		t.Skip("set TESSE_SWEEP=1")
	}
	pct := func(r result) float64 { return 100 * float64(r.p1) / float64(r.games) }
	for _, base := range []struct {
		name string
		cfg  Config
		caps []int
	}{{"default", DefaultConfig(), []int{14, 15, 16, 17, 18}}, {"blitz", BlitzConfig(), []int{9, 10, 11, 12}}} {
		for _, cap := range base.caps {
			for _, tie := range []uint8{1, 2} {
				cfg := base.cfg
				cfg.MaxTurns, cfg.TieWinner = cap, tie
				r3, r4, r5 := playAll(cfg, 3, 3), playAll(cfg, 4, 4), playAll(cfg, 5, 5)
				t.Logf("%-7s cap=%2d tie->P%d | P1%%  d3 %5.1f  d4 %5.1f  d5 %5.1f | plies d5 %4.1f | d5 tiebreaks %d/%d",
					base.name, cap, tie, pct(r3), pct(r4), pct(r5), float64(r5.plies)/float64(r5.games), r5.reasons["tiebreak"], r5.games)
			}
		}
	}
}
