package engine

import (
	"bufio"
	"os"
	"strconv"
	"strings"
	"testing"
)

func enc(s *State) string {
	var b strings.Builder
	for _, c := range s.Grid {
		b.WriteString(strconv.Itoa(int(c)))
	}
	return b.String() + " " + strconv.Itoa(int(s.Turn)) + " " + strconv.Itoa(s.TurnCount) + " " +
		strconv.Itoa(s.FortCooldown[1]) + " " + strconv.Itoa(s.FortCooldown[2]) + " " +
		strconv.Itoa(s.Score[1]) + " " + strconv.Itoa(s.Score[2])
}

func mvs(m Move) string {
	f := "M"
	if m.IsFortify {
		f = "F"
	}
	return f + strconv.Itoa(m.FromX) + strconv.Itoa(m.FromY) + strconv.Itoa(m.ToX) + strconv.Itoa(m.ToY)
}

func parseMove(t *testing.T, s string) Move {
	if len(s) != 5 {
		t.Fatalf("bad move %q", s)
	}
	d := func(i int) int { return int(s[i] - '0') }
	return Move{FromX: d(1), FromY: d(2), ToX: d(3), ToY: d(4), IsFortify: s[0] == 'F'}
}

// TestParityWithGnoEngine replays games recorded from the on-chain Gno rules
// engine and requires identical positions, legal-move lists (same order) and
// results at every step.
func TestParityWithGnoEngine(t *testing.T) {
	f, err := os.Open("testdata/gno_vectors.txt")
	if err != nil {
		t.Fatal(err)
	}
	defer f.Close()
	var s State
	positions, games := 0, 0
	sc := bufio.NewScanner(f)
	for line := 1; sc.Scan(); line++ {
		fields := strings.Fields(sc.Text())
		switch fields[0] {
		case "GAME":
			games++
			if fields[1] == "blitz" {
				s = New(BlitzConfig())
			} else {
				s = New(DefaultConfig())
			}
		case "POS":
			positions++
			if got := enc(&s); got != strings.Join(fields[1:8], " ") {
				t.Fatalf("line %d: state %q, gno %q", line, got, strings.Join(fields[1:8], " "))
			}
			var parts []string
			for _, m := range s.LegalMoves() {
				parts = append(parts, mvs(m))
			}
			if got := strings.Join(parts, ","); got != fields[8] {
				t.Fatalf("line %d: legal moves\n go  %s\n gno %s", line, got, fields[8])
			}
		case "PLAY":
			if err := s.Apply(parseMove(t, fields[1])); err != nil {
				t.Fatalf("line %d: %v", line, err)
			}
		case "END":
			if got := enc(&s); got != strings.Join(fields[1:8], " ") {
				t.Fatalf("line %d: final state %q, gno %q", line, got, strings.Join(fields[1:8], " "))
			}
			if strconv.Itoa(int(s.Winner)) != fields[8] || s.WinReason != fields[9] {
				t.Fatalf("line %d: result P%d %s, gno P%s %s", line, s.Winner, s.WinReason, fields[8], fields[9])
			}
		}
	}
	if games != 250 || positions < 1000 {
		t.Fatalf("vectors look truncated: %d games, %d positions", games, positions)
	}
	t.Logf("parity OK: %d games, %d positions", games, positions)
}

// Mirrors the Gno TestStalemate unit test (stalemate never arises in the
// random vectors).
func TestStalemate(t *testing.T) {
	s := State{Turn: 1, MaxTurns: 16}
	for _, b := range [][2]int{{2, 0}, {2, 4}, {1, 0}} {
		s.Grid[Idx(b[0], b[1])] = Blocked
	}
	s.Grid[Idx(0, 0)] = P2Unit
	s.Grid[Idx(0, 1)] = P1Unit
	s.Grid[Idx(3, 3)] = P1Unit
	s.FortCooldown[2] = 2
	if err := s.Apply(Move{FromX: 0, FromY: 1, ToX: 0, ToY: 1, IsFortify: true}); err != nil {
		t.Fatal(err)
	}
	if s.Winner != 1 || s.WinReason != "stalemate" {
		t.Fatalf("got P%d %s", s.Winner, s.WinReason)
	}
}

func TestIllegalLeavesStateUnchanged(t *testing.T) {
	s := New(DefaultConfig())
	before := s
	for _, m := range []Move{{0, 2, 2, 2, false}, {0, 2, 0, 1, false}, {4, 2, 3, 2, false}, {1, 1, 1, 1, true}} {
		if s.Apply(m) == nil {
			t.Fatalf("%v accepted", m)
		}
	}
	if s != before {
		t.Fatal("illegal move mutated state")
	}
}

func TestBestMoveIsLegalAndTakesFreeCapture(t *testing.T) {
	s := State{Turn: 1, MaxTurns: 16}
	s.Grid[Idx(1, 2)] = P1Unit
	s.Grid[Idx(2, 2)] = P2Unit
	s.Grid[Idx(4, 4)] = P2Unit
	if got := BestMove(&s, 3); got != (Move{1, 2, 2, 2, false}) {
		t.Fatalf("best move %v", got)
	}
}

func TestTerritoryScore(t *testing.T) {
	s := New(DefaultConfig())
	_ = s.Apply(Move{0, 2, 1, 2, false}) // P1 onto the Control Zone: banks 1
	_ = s.Apply(Move{4, 1, 4, 0, false}) // P2 banks 0
	_ = s.Apply(Move{0, 1, 0, 1, true})  // fortify still banks P1's square
	_ = s.Apply(Move{4, 0, 4, 1, false})
	_ = s.Apply(Move{1, 2, 2, 2, false}) // the true center banks 2
	if s.Score[1] != 4 || s.Score[2] != 0 {
		t.Fatalf("score %v", s.Score)
	}
}
