package engine

import (
	"math"
	"os"
	"runtime"
	"sync"
	"testing"
	"time"
)

type chooser func(s *State) Move

// duel plays every start twice (candidate as P1, then as P2) against the
// baseline and returns the candidate's score (wins), games, and its mean
// time per move.
func duel(starts []State, cand, base chooser) (wins, games int, perMove time.Duration) {
	type out struct {
		win   bool
		moves int
		dur   time.Duration
	}
	res := make([]out, 2*len(starts))
	jobs := make(chan int)
	var wg sync.WaitGroup
	for w := 0; w < runtime.NumCPU(); w++ {
		wg.Add(1)
		go func() {
			defer wg.Done()
			for j := range jobs {
				s := starts[j/2]
				candSeat := uint8(1 + j%2)
				var o out
				for s.Winner == 0 {
					if s.Turn == candSeat {
						t0 := time.Now()
						mv := cand(&s)
						o.dur += time.Since(t0)
						o.moves++
						_ = s.Apply(mv)
					} else {
						_ = s.Apply(base(&s))
					}
				}
				o.win = s.Winner == candSeat
				res[j] = o
			}
		}()
	}
	for j := range res {
		jobs <- j
	}
	close(jobs)
	wg.Wait()
	var total time.Duration
	moves := 0
	for _, o := range res {
		games++
		if o.win {
			wins++
		}
		total += o.dur
		moves += o.moves
	}
	return wins, games, total / time.Duration(moves)
}

// TestHardCandidates: TESSE_H2H=1 go test -v -run HardCandidates ./engine
func TestHardCandidates(t *testing.T) {
	if os.Getenv("TESSE_H2H") == "" {
		t.Skip("set TESSE_H2H=1")
	}
	starts := openings6(DefaultConfig(), 500)
	base := func(s *State) Move { return BestMove(s, 5) } // today's Hard
	for _, c := range []struct {
		name string
		f    chooser
	}{
		{"D baseline d7", Searcher{Depth: 7}.Choose},
		{"P proj-only d5", Searcher{Depth: 5, Eval: EvalWith(HardWeights{Proj: 10})}.Choose},
		{"Q proj5 d5", Searcher{Depth: 5, Eval: EvalWith(HardWeights{Proj: 5})}.Choose},
		{"K ctrl-only d5", Searcher{Depth: 5, Eval: EvalWith(HardWeights{Ctrl: 40})}.Choose},
		{"H hang-only d5", Searcher{Depth: 5, Eval: EvalWith(HardWeights{Hang: 12})}.Choose},
	} {
		w, g, pm := duel(starts, c.f, base)
		p := float64(w) / float64(g)
		t.Logf("%-14s vs Hard(d5): %d/%d = %.1f%% ± %.1f%%  | %v per move", c.name, w, g, 100*p, 196*math.Sqrt(p*(1-p)/float64(g)), pm.Round(time.Millisecond))
	}
}
