package engine

import (
	"os"
	"testing"
)

// TestVariantSweep compares rule variants. Run with TESSE_SWEEP=1.
func TestVariantSweep(t *testing.T) {
	if os.Getenv("TESSE_SWEEP") == "" {
		t.Skip("set TESSE_SWEEP=1")
	}
	pct := func(r result) float64 { return 100 * float64(r.p1) / float64(r.games) }
	for _, base := range []struct {
		name string
		cfg  Config
		caps []int
	}{{"default", DefaultConfig(), []int{14, 16}}, {"blitz", BlitzConfig(), []int{10}}} {
		for _, v := range []struct {
			name       string
			score, mcw bool
		}{{"V0 current", false, false}, {"V1 score", true, false}, {"V2 moverwin", false, true}, {"V1+V2", true, true}} {
			for _, cap := range base.caps {
				for _, tie := range []uint8{1, 2} {
					cfg := base.cfg
					cfg.MaxTurns, cfg.TieWinner, cfg.ScoreTiebreak, cfg.MoverControlWin = cap, tie, v.score, v.mcw
					r3, r4, r5 := playAll(cfg, 3, 3), playAll(cfg, 4, 4), playAll(cfg, 5, 5)
					t.Logf("%-7s %-11s cap=%2d tie->P%d | P1%% d3 %5.1f d4 %5.1f d5 %5.1f | d5 plies %4.1f tiebreaks %2d/%d | d4 plies %4.1f",
						base.name, v.name, cap, tie, pct(r3), pct(r4), pct(r5), float64(r5.plies)/float64(r5.games),
						r5.reasons["tiebreak"], r5.games, float64(r4.plies)/float64(r4.games))
				}
			}
		}
	}
}
