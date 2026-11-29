package engine

import (
	"math/rand"
	"testing"
)

func TestSearcherDeterministicMatchesBestMove(t *testing.T) {
	// Without Rand and with the baseline Eval, Choose must equal BestMove
	// (move ordering changes pruning, never the chosen root move).
	for _, start := range openings4(DefaultConfig(), 64) {
		s := start
		for i := 0; i < 6 && s.Winner == 0; i++ {
			want := BestMove(&s, 3)
			if got := (Searcher{Depth: 3}).Choose(&s); got != want {
				t.Fatalf("turn %d: Choose %v, BestMove %v", s.TurnCount, got, want)
			}
			_ = s.Apply(want)
		}
	}
}

func TestSearcherRandomTieBreakVaries(t *testing.T) {
	// Across many positions, a seeded random tie-break must sometimes pick
	// different (equally scored) moves, and every pick must be legal.
	r := rand.New(rand.NewSource(1))
	varied := 0
	for _, s := range openings4(DefaultConfig(), 128) {
		seen := map[Move]bool{}
		for i := 0; i < 12; i++ {
			mv := (Searcher{Depth: 3, Rand: r}).Choose(&s)
			c := s
			if err := c.Apply(mv); err != nil {
				t.Fatalf("illegal choice %v", mv)
			}
			seen[mv] = true
		}
		if len(seen) > 1 {
			varied++
		}
	}
	if varied == 0 {
		t.Fatal("random tie-break never varied")
	}
	t.Logf("positions with more than one tied best move picked: %d", varied)
}

func TestEvalHardSymmetry(t *testing.T) {
	// The evaluation is zero-sum: scoring for P1 is minus scoring for P2.
	for _, start := range openings4(DefaultConfig(), 32) {
		if a, b := EvalHard(&start, 1, 0), EvalHard(&start, 2, 0); a != -b {
			t.Fatalf("not zero-sum: %d vs %d", a, b)
		}
	}
}
