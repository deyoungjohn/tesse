package engine

import (
	"math"
	"os"
	"runtime"
	"strconv"
	"sync"
	"testing"
)

// openings6 lists every 6-ply opening (3 unsearched actions per side, so
// neither seat is handicapped) and keeps n of them, evenly spaced.
func openings6(cfg Config, n int) []State {
	var all []State
	var rec func(s State, depth int)
	rec = func(s State, depth int) {
		if s.Winner != 0 {
			return
		}
		if depth == 6 {
			all = append(all, s)
			return
		}
		for _, m := range s.LegalMoves() {
			c := s
			_ = c.Apply(m)
			rec(c, depth+1)
		}
	}
	rec(New(cfg), 0)
	if n >= len(all) {
		return all
	}
	out := make([]State, 0, n)
	step := float64(len(all)) / float64(n)
	for i := 0; i < n; i++ {
		out = append(out, all[int(float64(i)*step)])
	}
	return out
}

// playParallel plays every start with both seats searching at depth d.
func playParallel(starts []State, d int) result {
	type res struct {
		p1     bool
		plies  int
		reason string
	}
	out := make([]res, len(starts))
	var wg sync.WaitGroup
	jobs := make(chan int)
	for w := 0; w < runtime.NumCPU(); w++ {
		wg.Add(1)
		go func() {
			defer wg.Done()
			for i := range jobs {
				s := starts[i]
				for s.Winner == 0 {
					_ = s.Apply(BestMove(&s, d))
				}
				out[i] = res{s.Winner == 1, s.TurnCount, s.WinReason}
			}
		}()
	}
	for i := range starts {
		jobs <- i
	}
	close(jobs)
	wg.Wait()
	r := result{reasons: map[string]int{}}
	for _, x := range out {
		r.games++
		r.plies += x.plies
		r.reasons[x.reason]++
		if x.p1 {
			r.p1++
		} else {
			r.p2++
		}
	}
	return r
}

// TestTenThousand: 10,000 self-play games per difficulty depth.
//
//	TESSE_10K=1 go test -v -run TenThousand -timeout 120m ./engine
func TestTenThousand(t *testing.T) {
	if os.Getenv("TESSE_10K") == "" {
		t.Skip("set TESSE_10K=1")
	}
	n := 10000
	if v, err := strconv.Atoi(os.Getenv("TESSE_10K")); err == nil && v > 1 {
		n = v
	}
	starts := openings6(DefaultConfig(), n)
	t.Logf("%d distinct fair 6-ply openings", len(starts))
	for _, lvl := range []struct {
		name  string
		depth int
	}{{"Easy  (d1)", 1}, {"Medium(d3)", 3}, {"Hard  (d5)", 5}} {
		r := playParallel(starts, lvl.depth)
		p := float64(r.p1) / float64(r.games)
		ci := 1.96 * math.Sqrt(p*(1-p)/float64(r.games))
		t.Logf("%s P1 %.1f%% ± %.1f%% (95%% CI)  P2 %.1f%%  | %v", lvl.name, 100*p, 100*ci, 100*(1-p), r)
	}
}
