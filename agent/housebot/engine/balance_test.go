package engine

import (
	"fmt"
	"os"
	"sort"
	"strings"
	"testing"
)

type result struct {
	games, p1, p2, plies int
	reasons              map[string]int
}

func (r result) String() string {
	var rs []string
	for k, v := range r.reasons {
		rs = append(rs, fmt.Sprintf("%s:%d", k, v))
	}
	sort.Strings(rs)
	return fmt.Sprintf("games=%3d  P1=%3d (%4.1f%%)  P2=%3d  avgPlies=%4.1f  %s",
		r.games, r.p1, 100*float64(r.p1)/float64(r.games), r.p2, float64(r.plies)/float64(r.games), strings.Join(rs, " "))
}

// playAll plays every 2-ply opening (each P1 first move x each P2 reply),
// then P1 searches at depth d1 and P2 at depth d2.
func playAll(cfg Config, d1, d2 int) result {
	r := result{reasons: map[string]int{}}
	root := New(cfg)
	for _, m1 := range root.LegalMoves() {
		a := root
		_ = a.Apply(m1)
		for _, m2 := range a.LegalMoves() {
			s := a
			_ = s.Apply(m2)
			for s.Winner == 0 {
				d := d1
				if s.Turn == 2 {
					d = d2
				}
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
	}
	return r
}

// openings4 lists every 4-ply opening (2 unsearched actions per side, so
// neither seat is handicapped), keeping every stride-th one.
func openings4(cfg Config, stride int) []State {
	var out []State
	n := 0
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
	rec(New(cfg), 0)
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

// TestBalanceReport prints seat-balance statistics for the on-chain rules
// from fair 4-ply openings. Run with:
//
//	TESSE_BALANCE=1 go test -v -run Balance ./engine
func TestBalanceReport(t *testing.T) {
	if os.Getenv("TESSE_BALANCE") == "" {
		t.Skip("set TESSE_BALANCE=1 to run the balance report")
	}
	for _, c := range []struct {
		name string
		cfg  Config
	}{{"default", DefaultConfig()}, {"blitz", BlitzConfig()}} {
		starts := openings4(c.cfg, 8)
		for d := 2; d <= 5; d++ {
			t.Logf("%-7s d%d vs d%d : %v", c.name, d, d, playFrom(starts, d))
		}
	}
}
