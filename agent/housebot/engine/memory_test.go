package engine

import (
	"path/filepath"
	"testing"
)

func TestLossMemoryPersistsAndSteers(t *testing.T) {
	path := filepath.Join(t.TempDir(), "memory.json")
	m, err := NewLossMemory(path)
	if err != nil {
		t.Fatal(err)
	}
	s := New(DefaultConfig())
	best := (Searcher{Depth: 3}).Choose(&s)
	if err := m.RecordLoss([]Played{{Key: PositionKey(&s), Move: best}}); err != nil {
		t.Fatal(err)
	}

	// Reload from disk: the remembered losing move is avoided as long as an
	// alternative scores within the margin, and the choice stays legal.
	m2, err := NewLossMemory(path)
	if err != nil {
		t.Fatal(err)
	}
	if m2.Size() != 1 {
		t.Fatalf("size %d", m2.Size())
	}
	got := (Searcher{Depth: 3, Memory: m2, Margin: 1 << 20}).Choose(&s)
	if got == best {
		t.Fatalf("still played the remembered losing move %v", got)
	}
	c := s
	if c.Apply(got) != nil {
		t.Fatalf("illegal alternative %v", got)
	}
	// With a zero margin, no alternative qualifies unless it ties: fall back.
	if (Searcher{Depth: 3, Memory: m2, Margin: 0}).Choose(&s) != best {
		t.Fatal("margin 0 should keep the best move when nothing ties")
	}
}
