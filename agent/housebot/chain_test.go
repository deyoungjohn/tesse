package main

import (
	"os"
	"testing"

	"github.com/deyoungjohn/tesse/agent/housebot/engine"
)

// testdata/getmatch_finished.json is a real vm/qeval_json GetMatch response
// from gnodev: a match Player 1 won by control, Territory Score 6–4.
func TestDecodeMatch(t *testing.T) {
	raw, err := os.ReadFile("testdata/getmatch_finished.json")
	if err != nil {
		t.Fatal(err)
	}
	m, err := decodeMatch(raw)
	if err != nil {
		t.Fatal(err)
	}
	if m.ID != "0000003" || m.Player1 != "g1kwj2etuyap8p3dgm3cu6zrhpa4dzy3urmp6phu" || m.Player2 == "" {
		t.Fatalf("players: %+v", m)
	}
	if m.Winner != m.Player1 || m.WinReason != "control" || m.P1Score != 6 || m.P2Score != 4 || m.MaxTurns != 16 {
		t.Fatalf("result: winner=%s reason=%s score=%d-%d", m.Winner, m.WinReason, m.P1Score, m.P2Score)
	}
	s := m.State()
	if s.Units(1) != 3 || s.Units(2) != 2 || s.Grid[engine.Idx(2, 0)] != engine.Blocked {
		t.Fatalf("grid: %v", s.Grid)
	}
}

func TestParsersAcceptBase32MatchIDs(t *testing.T) {
	// seqid IDs: "0000009" is followed by "000000a".
	open := "| `000000a` | host | Direct | Player 1 | 100 blocks | join |\n| `0000009` | h | Direct | Coin flip | 100 blocks | j |"
	ids := openRow.FindAllStringSubmatch(open, -1)
	if len(ids) != 2 || ids[0][1] != "000000a" || ids[1][1] != "0000009" {
		t.Fatalf("open rows: %v", ids)
	}
	if m := playLine.FindStringSubmatch(`PlayMove("000000a", 0, 2, 1, 2)  // control zone`); m == nil || m[1] != "000000a" {
		t.Fatalf("play line: %v", m)
	}
	if m := fortLine.FindStringSubmatch(`Fortify("01HZ7Q3K9M2XR", 1, 2)  // fortify`); m == nil || m[1] != "01HZ7Q3K9M2XR" {
		t.Fatalf("fortify line: %v", m)
	}
}
