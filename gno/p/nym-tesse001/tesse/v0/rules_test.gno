package tesse

import (
	"strings"
	"testing"

	"gno.land/p/nt/testutils/v0"
	"gno.land/p/nt/uassert/v0"
	"gno.land/p/nt/ufmt/v0"
)

var (
	alice  = testutils.TestAddress("alice")
	aliceD = testutils.TestAddress("alice-session")
	bob    = testutils.TestAddress("bob")
	bobD   = testutils.TestAddress("bob-agent")
	carol  = testutils.TestAddress("carol")
)

// ---------------------------------------------------------------------------
// Helpers

// panicMsg runs f and returns its panic message ("" if it did not panic).
func panicMsg(f func()) (msg string) {
	defer func() {
		if r := recover(); r != nil {
			msg = ufmt.Sprintf("%v", r)
		}
	}()
	f()
	return ""
}

func expectPanic(t *testing.T, want string, f func()) {
	t.Helper()
	got := panicMsg(f)
	if got != want {
		t.Errorf("expected panic %q, got %q", want, got)
	}
}

func newStarted() *Match {
	m := NewMatch("0000001", alice, aliceD, ModeDirectSession, StanceBalanced, DefaultConfig(), 10)
	m.Join(bob, bobD, ModeCoachAgent, StanceAggressive, 12)
	return m
}

// crafted returns a started match with an empty board (pillars kept), so a
// test can place exactly the units it needs.
func crafted() *Match {
	m := newStarted()
	for i, c := range m.Grid {
		if c != CellBlocked {
			m.Grid[i] = CellEmpty
		}
	}
	return m
}

func eqCell(t *testing.T, want, got Cell) {
	t.Helper()
	if want != got {
		t.Errorf("cell: want %d, got %d", int(want), int(got))
	}
}

func eqStance(t *testing.T, want, got Stance) {
	t.Helper()
	if want != got {
		t.Errorf("stance: want %d, got %d", int(want), int(got))
	}
}

func eqMode(t *testing.T, want, got PlayMode) {
	t.Helper()
	if want != got {
		t.Errorf("mode: want %d, got %d", int(want), int(got))
	}
}

func put(m *Match, x, y int, c Cell) { m.Grid[Idx(x, y)] = c }
func at(m *Match, x, y int) Cell     { return m.Grid[Idx(x, y)] }

func hasMove(moves []Move, mv Move) bool {
	for _, x := range moves {
		if x == mv {
			return true
		}
	}
	return false
}

// ---------------------------------------------------------------------------
// Setup & validation

func TestDefaultSetup(t *testing.T) {
	m := newStarted()
	uassert.Equal(t, uint8(1), m.Turn)
	uassert.Equal(t, 0, m.TurnCount)
	uassert.Equal(t, 16, m.MaxTurns)
	uassert.Equal(t, int64(100), m.TimeoutBlocks)
	uassert.Equal(t, int64(12), m.LastMoveHeight) // clock restarts at Join
	eqCell(t, CellBlocked, at(m, 2, 0))
	eqCell(t, CellBlocked, at(m, 2, 4))
	for y := 1; y <= 3; y++ {
		eqCell(t, CellP1Unit, at(m, 0, y))
		eqCell(t, CellP2Unit, at(m, 4, y))
	}
	uassert.Equal(t, 3, m.UnitCount(1))
	uassert.Equal(t, 3, m.UnitCount(2))
	uassert.Equal(t, 0, m.ControlCount(1))
	uassert.Equal(t, 0, m.ControlCount(2))
	// P1 opening: (0,1)->(1,1),(0,0); (0,2)->(1,2); (0,3)->(1,3),(0,4); 3 fortifies.
	uassert.Equal(t, 8, len(m.LegalMoves()))
}

func TestDefaultConfigIsFresh(t *testing.T) {
	a := DefaultConfig()
	a.Obstacles[0] = [2]int{0, 0}
	b := DefaultConfig()
	uassert.Equal(t, 2, b.Obstacles[0][0])
}

func TestNewMatchValidation(t *testing.T) {
	cfg := DefaultConfig()
	expectPanic(t, "empty match id", func() { NewMatch("", alice, "", 0, 0, cfg, 1) })
	expectPanic(t, "invalid address", func() { NewMatch("1", address("nope"), "", 0, 0, cfg, 1) })
	expectPanic(t, "invalid address", func() { NewMatch("1", alice, address("nope"), 0, 0, cfg, 1) })
	expectPanic(t, "delegate must differ from player", func() { NewMatch("1", alice, alice, 0, 0, cfg, 1) })
	expectPanic(t, "invalid mode", func() { NewMatch("1", alice, "", PlayMode(2), 0, cfg, 1) })
	expectPanic(t, "invalid stance", func() { NewMatch("1", alice, "", 0, Stance(3), cfg, 1) })

	bad := func(mut func(c *GameConfig)) GameConfig {
		c := DefaultConfig()
		mut(&c)
		return c
	}
	expectPanic(t, "invalid MaxTurns", func() {
		NewMatch("1", alice, "", 0, 0, bad(func(c *GameConfig) { c.MaxTurns = 5 }), 1)
	})
	expectPanic(t, "invalid MaxTurns", func() {
		NewMatch("1", alice, "", 0, 0, bad(func(c *GameConfig) { c.MaxTurns = 201 }), 1)
	})
	expectPanic(t, "invalid TimeoutBlocks", func() {
		NewMatch("1", alice, "", 0, 0, bad(func(c *GameConfig) { c.TimeoutBlocks = 0 }), 1)
	})
	expectPanic(t, "obstacle out of bounds", func() {
		NewMatch("1", alice, "", 0, 0, bad(func(c *GameConfig) { c.Obstacles = [][2]int{{5, 0}} }), 1)
	})
	expectPanic(t, "obstacle on control zone", func() {
		NewMatch("1", alice, "", 0, 0, bad(func(c *GameConfig) { c.Obstacles = [][2]int{{2, 2}} }), 1)
	})
	expectPanic(t, "obstacle on starting square", func() {
		NewMatch("1", alice, "", 0, 0, bad(func(c *GameConfig) { c.Obstacles = [][2]int{{4, 3}} }), 1)
	})
	expectPanic(t, "duplicate obstacle", func() {
		NewMatch("1", alice, "", 0, 0, bad(func(c *GameConfig) { c.Obstacles = [][2]int{{1, 1}, {1, 1}} }), 1)
	})
	// No delegate is fine.
	m := NewMatch("1", alice, "", 0, 0, cfg, 1)
	uassert.True(t, m.IsOpen())
}

func TestJoinValidation(t *testing.T) {
	newOpen := func() *Match {
		return NewMatch("0000001", alice, aliceD, ModeDirectSession, StanceBalanced, DefaultConfig(), 10)
	}
	expectPanic(t, "cannot join own match", func() { newOpen().Join(alice, "", 0, 0, 1) })
	expectPanic(t, "player 1 delegate cannot join as player 2", func() { newOpen().Join(aliceD, "", 0, 0, 1) })
	expectPanic(t, "delegate must differ from player", func() { newOpen().Join(bob, bob, 0, 0, 1) })
	expectPanic(t, "delegate already belongs to player 1", func() { newOpen().Join(bob, alice, 0, 0, 1) })
	expectPanic(t, "delegate already belongs to player 1", func() { newOpen().Join(bob, aliceD, 0, 0, 1) })
	expectPanic(t, "invalid mode", func() { newOpen().Join(bob, "", PlayMode(9), 0, 1) })
	expectPanic(t, "invalid stance", func() { newOpen().Join(bob, "", 0, Stance(9), 1) })

	open := newOpen()
	expectPanic(t, "match has not started", func() { open.ApplyMove(1, 0, 2, 1, 2, 11) })
	uassert.Equal(t, 0, len(open.LegalMoves()))
	uassert.False(t, open.TimedOut(100000))

	m := newStarted()
	expectPanic(t, "match already joined", func() { m.Join(carol, "", 0, 0, 13) })
	uassert.False(t, m.IsOpen())
}

// ---------------------------------------------------------------------------
// Movement

func TestMoveRejections(t *testing.T) {
	m := newStarted()
	expectPanic(t, "not your turn", func() { m.ApplyMove(2, 4, 2, 3, 2, 13) })
	expectPanic(t, "out of bounds", func() { m.ApplyMove(1, 0, 2, -1, 2, 13) })
	expectPanic(t, "out of bounds", func() { m.ApplyMove(1, 5, 2, 4, 2, 13) })
	expectPanic(t, "must move exactly one orthogonal square", func() { m.ApplyMove(1, 0, 2, 1, 3, 13) })
	expectPanic(t, "must move exactly one orthogonal square", func() { m.ApplyMove(1, 0, 2, 2, 2, 13) })
	expectPanic(t, "must move exactly one orthogonal square", func() { m.ApplyMove(1, 0, 2, 0, 2, 13) })
	expectPanic(t, "no friendly unit at source", func() { m.ApplyMove(1, 1, 2, 2, 2, 13) })
	expectPanic(t, "no friendly unit at source", func() { m.ApplyMove(1, 4, 2, 3, 2, 13) })
	expectPanic(t, "destination occupied by friendly unit", func() { m.ApplyMove(1, 0, 2, 0, 1, 13) })

	c := crafted()
	put(c, 1, 0, CellP1Unit)
	put(c, 4, 4, CellP2Unit)
	expectPanic(t, "destination is blocked", func() { c.ApplyMove(1, 1, 0, 2, 0, 13) })

	// A rejected move must leave the match untouched.
	before := *m
	panicMsg(func() { m.ApplyMove(1, 0, 2, 2, 2, 13) })
	uassert.True(t, before == *m, "failed move mutated state")
}

func TestPlainMove(t *testing.T) {
	m := newStarted()
	m.ApplyMove(1, 0, 2, 1, 2, 20)
	eqCell(t, CellEmpty, at(m, 0, 2))
	eqCell(t, CellP1Unit, at(m, 1, 2))
	uassert.Equal(t, uint8(2), m.Turn)
	uassert.Equal(t, 1, m.TurnCount)
	uassert.Equal(t, int64(20), m.LastMoveHeight)
	uassert.Equal(t, 1, m.ControlCount(1))
	uassert.False(t, m.IsFinished())
}

func TestCapture(t *testing.T) {
	m := crafted()
	put(m, 1, 2, CellP1Unit)
	put(m, 2, 2, CellP2Unit)
	put(m, 4, 4, CellP2Unit)
	m.ApplyMove(1, 1, 2, 2, 2, 20)
	eqCell(t, CellP1Unit, at(m, 2, 2))
	uassert.Equal(t, 1, m.UnitCount(2))
	uassert.False(t, m.IsFinished())
}

func TestFortifiedTargetBlocksCapture(t *testing.T) {
	m := crafted()
	put(m, 1, 2, CellP1Unit)
	put(m, 2, 2, CellP2Fort)
	put(m, 4, 4, CellP2Unit)
	expectPanic(t, "target is fortified", func() { m.ApplyMove(1, 1, 2, 2, 2, 20) })
	uassert.False(t, hasMove(m.LegalMoves(), Move{1, 2, 2, 2, false}))
}

func TestFlankBreak(t *testing.T) {
	m := crafted()
	put(m, 1, 2, CellP1Unit) // attacker
	put(m, 2, 1, CellP1Unit) // flanker, adjacent to target
	put(m, 2, 2, CellP2Fort)
	put(m, 4, 4, CellP2Unit)
	uassert.True(t, hasMove(m.LegalMoves(), Move{1, 2, 2, 2, false}))
	uassert.True(t, strings.Contains(m.RenderMovesMarkdown(), `PlayMove("0000001", 1, 2, 2, 2)  // flank break capture, center, 2 territory`))
	m.ApplyMove(1, 1, 2, 2, 2, 20)
	eqCell(t, CellP1Unit, at(m, 2, 2))
	uassert.Equal(t, 1, m.UnitCount(2))
}

func TestFlankBreakExcludesMover(t *testing.T) {
	// The only friendly unit next to the target is the mover itself:
	// that is NOT a flank break.
	m := crafted()
	put(m, 1, 2, CellP1Unit)
	put(m, 0, 0, CellP1Unit) // far away, irrelevant
	put(m, 2, 2, CellP2Fort)
	put(m, 4, 4, CellP2Unit)
	expectPanic(t, "target is fortified", func() { m.ApplyMove(1, 1, 2, 2, 2, 20) })
}

// ---------------------------------------------------------------------------
// Fortify

func TestFortifyLifecycleAndCooldown(t *testing.T) {
	m := newStarted()
	// P1 turn 1: fortify (0,2).
	m.ApplyFortify(1, 0, 2, 20)
	eqCell(t, CellP1Fort, at(m, 0, 2))
	uassert.Equal(t, 2, m.FortCooldown(1))
	uassert.Equal(t, uint8(2), m.Turn)
	uassert.Equal(t, 3, m.UnitCount(1)) // a fortified unit is still a unit

	// P2 replies. At the start of P1's next turn the shield is STILL up
	// (cooldown 2->1) so the unit may make a Shielded Step.
	m.ApplyMove(2, 4, 2, 3, 2, 21)
	eqCell(t, CellP1Fort, at(m, 0, 2))
	uassert.Equal(t, 1, m.FortCooldown(1))
	expectPanic(t, "fortify on cooldown", func() { m.ApplyFortify(1, 0, 1, 22) })
	for _, mv := range m.LegalMoves() {
		uassert.False(t, mv.IsFortify, "fortify listed while on cooldown")
	}

	// Shielded Step: the fortified unit steps and keeps its shield.
	m.ApplyMove(1, 0, 2, 1, 2, 22)
	eqCell(t, CellP1Fort, at(m, 1, 2))
	eqCell(t, CellEmpty, at(m, 0, 2))

	// P2 moves; at the start of P1's turn the cooldown hits 0 and the shield drops.
	m.ApplyMove(2, 3, 2, 3, 1, 23)
	uassert.Equal(t, 0, m.FortCooldown(1))
	eqCell(t, CellP1Unit, at(m, 1, 2))
	uassert.True(t, hasMove(m.LegalMoves(), Move{1, 2, 1, 2, true}))
	m.ApplyFortify(1, 1, 2, 24)
	eqCell(t, CellP1Fort, at(m, 1, 2))
	uassert.Equal(t, 0, m.FortCooldown(2)) // P2's own cooldown never touched
}

func TestShieldDropsWhenAnotherUnitMoves(t *testing.T) {
	m := newStarted()
	m.ApplyFortify(1, 0, 2, 20)
	m.ApplyMove(2, 4, 2, 3, 2, 21)
	m.ApplyMove(1, 0, 1, 1, 1, 22) // moves a DIFFERENT unit: shield ends now
	eqCell(t, CellP1Unit, at(m, 0, 2))
}

func TestShieldedStepIntoContestedSquare(t *testing.T) {
	// P1 fortifies (1,2), then marches it into the center (2,2) next to P2's
	// (3,2). P2 cannot capture it without a flanker; with one, it can.
	m := crafted()
	put(m, 1, 2, CellP1Unit)
	put(m, 0, 0, CellP1Unit)
	put(m, 3, 2, CellP2Unit)
	put(m, 4, 4, CellP2Unit)
	m.ApplyFortify(1, 1, 2, 20)
	m.ApplyMove(2, 4, 4, 4, 3, 21)
	m.ApplyMove(1, 1, 2, 2, 2, 22) // Shielded Step into the center
	eqCell(t, CellP1Fort, at(m, 2, 2))
	expectPanic(t, "target is fortified", func() { m.ApplyMove(2, 3, 2, 2, 2, 23) })
	uassert.False(t, hasMove(m.LegalMoves(), Move{3, 2, 2, 2, false}))
	uassert.True(t, strings.Contains(m.RenderBoardMarkdown(), "| **2** | . | + | P1* | P2 | . |"))

	// Same idea, but P2 answers the Fortify by bringing a flanker to (2,3):
	// the shielded unit is then capturable with a Flank Break.
	m2 := crafted()
	put(m2, 1, 2, CellP1Unit)
	put(m2, 0, 0, CellP1Unit)
	put(m2, 3, 2, CellP2Unit)
	put(m2, 3, 3, CellP2Unit)
	m2.ApplyFortify(1, 1, 2, 20)
	m2.ApplyMove(2, 3, 3, 2, 3, 21) // flanker to (2,3)
	m2.ApplyMove(1, 1, 2, 2, 2, 22) // Shielded Step into the center
	eqCell(t, CellP1Fort, at(m2, 2, 2))
	m2.ApplyMove(2, 3, 2, 2, 2, 23) // Flank Break: (2,3) is adjacent
	eqCell(t, CellP2Unit, at(m2, 2, 2))
	uassert.Equal(t, 1, m2.UnitCount(1))
}

func TestShieldedStepCaptureKeepsShield(t *testing.T) {
	m := crafted()
	put(m, 1, 2, CellP1Unit)
	put(m, 0, 0, CellP1Unit)
	put(m, 2, 2, CellP2Unit)
	put(m, 4, 4, CellP2Unit)
	m.ApplyFortify(1, 1, 2, 20)
	m.ApplyMove(2, 4, 4, 4, 3, 21)
	uassert.True(t, strings.Contains(m.RenderMovesMarkdown(), `PlayMove("0000001", 1, 2, 2, 2)  // shielded step, capture, center, 2 territory`), m.RenderMovesMarkdown())
	m.ApplyMove(1, 1, 2, 2, 2, 22) // shielded capture
	eqCell(t, CellP1Fort, at(m, 2, 2))
	uassert.Equal(t, 1, m.UnitCount(2))
}

func TestCenterBanksTwoTerritory(t *testing.T) {
	m := crafted()
	put(m, 2, 1, CellP1Unit)
	put(m, 4, 4, CellP2Unit)
	m.ApplyMove(1, 2, 1, 2, 2, 20) // onto the true center
	uassert.Equal(t, 2, m.P1Score)
	m.ApplyMove(2, 4, 4, 4, 3, 21)
	m.ApplyMove(1, 2, 2, 1, 2, 22) // a normal Control Zone square banks 1
	uassert.Equal(t, 3, m.P1Score)
}

func TestFortifyRejections(t *testing.T) {
	m := newStarted()
	expectPanic(t, "not your turn", func() { m.ApplyFortify(2, 4, 2, 13) })
	expectPanic(t, "out of bounds", func() { m.ApplyFortify(1, 7, 7, 13) })
	expectPanic(t, "no unfortified friendly unit at target", func() { m.ApplyFortify(1, 1, 1, 13) })
	expectPanic(t, "no unfortified friendly unit at target", func() { m.ApplyFortify(1, 4, 2, 13) })
}

func TestFortifiedUnitBlocksOpponentThenClears(t *testing.T) {
	// P1 fortifies (1,2) next to P2's (2,2). P2 cannot capture it without a
	// flank. The shield survives into P1's next turn and drops when P1 acts
	// with another unit.
	m := crafted()
	put(m, 1, 2, CellP1Unit)
	put(m, 0, 0, CellP1Unit)
	put(m, 2, 2, CellP2Unit)
	put(m, 4, 4, CellP2Unit)
	m.ApplyFortify(1, 1, 2, 20)
	expectPanic(t, "target is fortified", func() { m.ApplyMove(2, 2, 2, 1, 2, 21) })
	m.ApplyMove(2, 4, 4, 4, 3, 21)
	eqCell(t, CellP1Fort, at(m, 1, 2))
	m.ApplyMove(1, 0, 0, 1, 0, 22)
	eqCell(t, CellP1Unit, at(m, 1, 2))
}

// ---------------------------------------------------------------------------
// Win conditions

func TestEliminationWin(t *testing.T) {
	m := crafted()
	put(m, 1, 2, CellP1Unit)
	put(m, 2, 2, CellP2Unit)
	m.ApplyMove(1, 1, 2, 2, 2, 30)
	uassert.True(t, m.IsFinished())
	uassert.Equal(t, alice, m.Winner) // primary, never the delegate
	uassert.Equal(t, uint8(1), m.WinnerNum())
	uassert.Equal(t, "elimination", m.WinReason)
	uassert.Equal(t, 0, len(m.LegalMoves()))
	expectPanic(t, "match is over", func() { m.ApplyMove(2, 4, 4, 4, 3, 31) })
	expectPanic(t, "match is over", func() { m.SetStance(1, StanceDefensive) })
	uassert.False(t, m.TimedOut(100000))
}

func controlSetup(turnCount int) *Match {
	m := crafted()
	m.TurnCount = turnCount
	put(m, 2, 1, CellP1Unit) // already on the Control Zone
	put(m, 1, 1, CellP1Unit) // will step onto (1,2)
	put(m, 4, 0, CellP2Unit)
	put(m, 4, 4, CellP2Unit)
	return m
}

func TestControlWinAfterTurnSix(t *testing.T) {
	m := controlSetup(5)
	m.ApplyMove(1, 1, 1, 1, 2, 30) // ply 6: P1 now holds 2 CZ squares
	// The check runs for the player whose turn STARTS (P2): no win yet.
	uassert.False(t, m.IsFinished())
	m.ApplyMove(2, 4, 0, 4, 1, 31) // P2 fails to contest
	uassert.True(t, m.IsFinished())
	uassert.Equal(t, alice, m.Winner)
	uassert.Equal(t, "control", m.WinReason)
}

func TestControlNeedsStrictMajority(t *testing.T) {
	m := controlSetup(5)
	put(m, 3, 3, CellP2Unit)
	m.ApplyMove(1, 1, 1, 1, 2, 30)
	put(m, 3, 2, CellP2Unit) // P2 already on 1 CZ square
	put(m, 2, 3, CellEmpty)
	m.ApplyMove(2, 3, 3, 2, 3, 31) // P2 steps onto a 2nd CZ square: 2 vs 2
	uassert.False(t, m.IsFinished())
}

func TestNoControlWinBeforeTurnSix(t *testing.T) {
	m := controlSetup(2)
	m.ApplyMove(1, 1, 1, 1, 2, 30)
	m.ApplyMove(2, 4, 0, 4, 1, 31) // TurnCount 4 < 6
	uassert.False(t, m.IsFinished())
}

func tiebreakSetup() *Match {
	m := crafted()
	m.TurnCount = m.MaxTurns - 1
	return m
}

func TestTiebreakByControl(t *testing.T) {
	m := tiebreakSetup()
	put(m, 0, 0, CellP1Unit)
	put(m, 4, 4, CellP2Unit)
	put(m, 3, 3, CellP2Unit)
	put(m, 2, 3, CellEmpty)
	m.ApplyMove(1, 0, 0, 1, 0, 40)
	// TurnCount hits MaxTurns: control 0-0, units 1 vs 2 -> P2 on units.
	uassert.True(t, m.IsFinished())
	uassert.Equal(t, "tiebreak", m.WinReason)
	uassert.Equal(t, bob, m.Winner)

	m2 := tiebreakSetup()
	put(m2, 1, 1, CellP1Unit)
	put(m2, 4, 4, CellP2Unit)
	put(m2, 4, 3, CellP2Unit)
	m2.ApplyMove(1, 1, 1, 1, 2, 40) // P1 takes 1 CZ, P2 has more units
	uassert.Equal(t, "tiebreak", m2.WinReason)
	uassert.Equal(t, alice, m2.Winner) // control beats units
}

func TestTiebreakByUnits(t *testing.T) {
	m := tiebreakSetup()
	put(m, 0, 0, CellP1Unit)
	put(m, 0, 4, CellP1Unit)
	put(m, 4, 4, CellP2Unit)
	m.ApplyMove(1, 0, 0, 1, 0, 40)
	uassert.Equal(t, "tiebreak", m.WinReason)
	uassert.Equal(t, alice, m.Winner)
}

func TestTiebreakFullTieGoesToPlayer2(t *testing.T) {
	m := tiebreakSetup()
	put(m, 0, 0, CellP1Unit)
	put(m, 4, 4, CellP2Unit)
	m.ApplyMove(1, 0, 0, 1, 0, 40)
	uassert.Equal(t, "tiebreak", m.WinReason)
	uassert.Equal(t, bob, m.Winner)
}

func TestTimeout(t *testing.T) {
	m := newStarted() // LastMoveHeight 12, TimeoutBlocks 100
	uassert.False(t, m.TimedOut(112))
	expectPanic(t, "timeout not reached", func() { m.ApplyTimeout(112) })
	uassert.True(t, m.TimedOut(113))
	m.ApplyTimeout(113) // P1 is to move and stalled: P2 wins
	uassert.Equal(t, bob, m.Winner)
	uassert.Equal(t, "timeout", m.WinReason)
	uassert.Equal(t, int64(113), m.LastMoveHeight)
	expectPanic(t, "timeout not reached", func() { m.ApplyTimeout(500) })

	m2 := newStarted()
	m2.ApplyMove(1, 0, 2, 1, 2, 50) // clock resets on every action
	uassert.False(t, m2.TimedOut(150))
	m2.ApplyTimeout(151) // P2 stalled: P1 wins
	uassert.Equal(t, alice, m2.Winner)
}

func TestStalemate(t *testing.T) {
	// P2's lone unit in the corner: (1,0) is blocked and (0,1) is about to be
	// fortified with no flanker available, and P2's Fortify is on cooldown.
	m := crafted()
	put(m, 0, 0, CellP2Unit)
	put(m, 1, 0, CellBlocked)
	put(m, 0, 1, CellP1Unit)
	put(m, 3, 3, CellP1Unit)
	m.P2FortCooldown = 2
	m.ApplyFortify(1, 0, 1, 40)
	uassert.True(t, m.IsFinished())
	uassert.Equal(t, "stalemate", m.WinReason)
	uassert.Equal(t, alice, m.Winner)
}

// ---------------------------------------------------------------------------
// LegalMoves soundness & completeness, and match length

// tryAction applies an action on a copy and reports whether it was legal.
func tryAction(m *Match, mv Move) bool {
	c := *m
	return panicMsg(func() {
		if mv.IsFortify {
			c.ApplyFortify(c.Turn, mv.FromX, mv.FromY, 0)
		} else {
			c.ApplyMove(c.Turn, mv.FromX, mv.FromY, mv.ToX, mv.ToY, 0)
		}
	}) == ""
}

func checkPosition(t *testing.T, m *Match) int {
	legal := m.LegalMoves()
	checked := 0
	for i := 0; i < 25; i++ {
		x, y := i%BoardSize, i/BoardSize
		for _, d := range dirs {
			mv := Move{FromX: x, FromY: y, ToX: x + d[0], ToY: y + d[1]}
			if tryAction(m, mv) != hasMove(legal, mv) {
				t.Errorf("turn %d: move %v legal=%v listed=%v", m.TurnCount, mv, !hasMove(legal, mv), hasMove(legal, mv))
			}
			checked++
		}
		f := Move{FromX: x, FromY: y, ToX: x, ToY: y, IsFortify: true}
		if tryAction(m, f) != hasMove(legal, f) {
			t.Errorf("turn %d: fortify %v mismatch", m.TurnCount, f)
		}
		checked++
	}
	// The view must agree with the match.
	vm := m.View().LegalMoves()
	if len(vm) != len(legal) {
		t.Errorf("view legal moves %d != match legal moves %d", len(vm), len(legal))
	}
	return checked
}

func TestLegalMovesSoundAndComplete(t *testing.T) {
	total := 0
	lengths := ""
	for seed := 1; seed <= 6; seed++ {
		m := newStarted()
		step := 0
		for !m.IsFinished() {
			total += checkPosition(t, m)
			legal := m.LegalMoves()
			if len(legal) == 0 {
				t.Fatalf("active match with no legal moves")
			}
			mv := legal[(step*seed*7+seed*3)%len(legal)]
			if mv.IsFortify {
				m.ApplyFortify(m.Turn, mv.FromX, mv.FromY, int64(100+step))
			} else {
				m.ApplyMove(m.Turn, mv.FromX, mv.FromY, mv.ToX, mv.ToY, int64(100+step))
			}
			step++
			if step > m.MaxTurns {
				t.Fatalf("match exceeded MaxTurns")
			}
		}
		lengths += ufmt.Sprintf(" %d(%s)", m.TurnCount, m.WinReason)
	}
	t.Logf("checked %d candidate actions; match lengths:%s", total, lengths)
}

// ---------------------------------------------------------------------------
// Views, accessors, render

func TestViewIsIsolatedCopy(t *testing.T) {
	m := newStarted()
	v := m.View()
	v.Grid[Idx(0, 2)] = CellEmpty
	v.Turn = 2
	eqCell(t, CellP1Unit, at(m, 0, 2))
	uassert.Equal(t, uint8(1), m.Turn)

	w := m.View()
	uassert.Equal(t, uint8(1), w.Turn)
	eqStance(t, StanceBalanced, w.MyStance)
	m.ApplyMove(1, 0, 2, 1, 2, 20)
	w2 := m.View()
	eqStance(t, StanceAggressive, w2.MyStance) // P2's stance
}

func TestAccessors(t *testing.T) {
	m := newStarted()
	uassert.Equal(t, uint8(1), m.PlayerNumFor(alice))
	uassert.Equal(t, uint8(1), m.PlayerNumFor(aliceD))
	uassert.Equal(t, uint8(2), m.PlayerNumFor(bob))
	uassert.Equal(t, uint8(2), m.PlayerNumFor(bobD))
	uassert.Equal(t, uint8(0), m.PlayerNumFor(carol))
	uassert.Equal(t, uint8(0), m.PlayerNumFor(address("")))
	eqMode(t, ModeCoachAgent, m.PlayerMode(2))
	uassert.Equal(t, bobD, m.PlayerDelegate(2))

	m.SetStance(2, StanceDefensive)
	eqStance(t, StanceDefensive, m.Player2Stance)
	expectPanic(t, "invalid stance", func() { m.SetStance(1, Stance(5)) })
	expectPanic(t, "invalid player", func() { m.SetStance(3, StanceBalanced) })

	open := NewMatch("9", alice, "", 0, 0, DefaultConfig(), 1)
	uassert.Equal(t, uint8(0), open.PlayerNumFor(address(""))) // empty P2 slot never matches
}

func TestRenderBoard(t *testing.T) {
	m := newStarted()
	out := m.RenderBoardMarkdown()
	uassert.True(t, strings.Contains(out, "| **0** | . | . | # | . | . |"), out)
	uassert.True(t, strings.Contains(out, "| **1** | P1 | . | + | . | P2 |"), out)
	uassert.True(t, strings.Contains(out, "| **2** | P1 | + | + | + | P2 |"), out)
	uassert.True(t, strings.Contains(out, "Control Zone held: **P1 0** · **P2 0**"), out)
	m.ApplyFortify(1, 0, 2, 20)
	uassert.True(t, strings.Contains(m.RenderBoardMarkdown(), "| **2** | P1* | + | + | + | P2 |"))
}

func TestRenderMoves(t *testing.T) {
	m := newStarted()
	out := m.RenderMovesMarkdown()
	uassert.True(t, strings.HasPrefix(out, "```\n"), out)
	uassert.True(t, strings.Contains(out, "PlayMove(\"0000001\", 0, 2, 1, 2)  // control zone\n"), out)
	uassert.True(t, strings.Contains(out, "PlayMove(\"0000001\", 0, 1, 0, 0)\n"), out)
	uassert.True(t, strings.Contains(out, "Fortify(\"0000001\", 0, 1)  // fortify\n"), out)
	uassert.Equal(t, 8+2, strings.Count(out, "\n")) // 8 moves + 2 fence lines

	c := crafted()
	put(c, 1, 2, CellP1Unit)
	put(c, 2, 2, CellP2Unit)
	put(c, 4, 4, CellP2Unit)
	uassert.True(t, strings.Contains(c.RenderMovesMarkdown(), "PlayMove(\"0000001\", 1, 2, 2, 2)  // capture, center, 2 territory"))

	done := crafted()
	put(done, 1, 2, CellP1Unit)
	put(done, 2, 2, CellP2Unit)
	done.ApplyMove(1, 1, 2, 2, 2, 30)
	uassert.Equal(t, "_No legal moves: the match is not active._\n", done.RenderMovesMarkdown())
}

func TestMoveCallFormat(t *testing.T) {
	uassert.Equal(t, `PlayMove("0000007", 1, 2, 2, 2)`, MoveCall("0000007", Move{1, 2, 2, 2, false}))
	uassert.Equal(t, `Fortify("0000007", 2, 2)`, MoveCall("0000007", Move{2, 2, 2, 2, true}))
}

// ---------------------------------------------------------------------------
// Territory score (tiebreak)

func TestTerritoryAccrues(t *testing.T) {
	m := newStarted()
	m.ApplyMove(1, 0, 2, 1, 2, 20) // P1 now holds 1 CZ square: banks 1
	uassert.Equal(t, 1, m.P1Score)
	uassert.Equal(t, 0, m.P2Score)
	m.ApplyMove(2, 4, 1, 4, 0, 21) // P2 holds none: banks 0
	m.ApplyFortify(1, 0, 1, 22)    // fortify still banks P1's 1 CZ square
	uassert.Equal(t, 2, m.P1Score)
	uassert.Equal(t, 0, m.P2Score)
	v := m.View() // P2 to move
	uassert.Equal(t, 0, v.MyScore)
	uassert.Equal(t, 2, v.OppScore)
	uassert.True(t, strings.HasPrefix(m.RenderBoardMarkdown(), "**Territory Score: P1 2 – P2 0**\n\n"), m.RenderBoardMarkdown())
}

func TestTiebreakTerritoryBeatsCurrentControl(t *testing.T) {
	// P2 holds more of the Control Zone at the cap (1 vs 0, short of a
	// control win), but P1 banked more territory over the match: P1 wins.
	m := tiebreakSetup()
	m.P1Score, m.P2Score = 9, 4
	put(m, 0, 0, CellP1Unit)
	put(m, 2, 2, CellP2Unit)
	put(m, 4, 4, CellP2Unit)
	m.ApplyMove(1, 0, 0, 1, 0, 40)
	uassert.Equal(t, "tiebreak", m.WinReason)
	uassert.Equal(t, alice, m.Winner)

	// Equal territory falls through to current control (P2 holds 1).
	m2 := tiebreakSetup()
	m2.P1Score, m2.P2Score = 5, 5
	put(m2, 0, 0, CellP1Unit)
	put(m2, 2, 2, CellP2Unit)
	put(m2, 4, 4, CellP2Unit)
	m2.ApplyMove(1, 0, 0, 1, 0, 40)
	uassert.Equal(t, bob, m2.Winner)
}

func TestTerritoryNotBankedOnElimination(t *testing.T) {
	m := crafted()
	put(m, 1, 2, CellP1Unit)
	put(m, 2, 2, CellP2Unit)
	m.ApplyMove(1, 1, 2, 2, 2, 30)
	uassert.Equal(t, "elimination", m.WinReason)
	uassert.Equal(t, 0, m.P1Score)
}

func TestSwapSeats(t *testing.T) {
	open := NewMatch("0000001", alice, aliceD, ModeDirectSession, StanceBalanced, DefaultConfig(), 10)
	expectPanic(t, "match has not started", func() { open.SwapSeats() })

	m := newStarted() // alice (Direct, aliceD) vs bob (Coach, bobD, Aggressive)
	before := m.Grid
	m.SwapSeats()
	uassert.Equal(t, bob, m.Player1)
	uassert.Equal(t, bobD, m.Player1Delegate)
	eqMode(t, ModeCoachAgent, m.Player1Mode)
	eqStance(t, StanceAggressive, m.Player1Stance)
	uassert.Equal(t, alice, m.Player2)
	uassert.Equal(t, aliceD, m.Player2Delegate)
	eqMode(t, ModeDirectSession, m.Player2Mode)
	uassert.True(t, m.Grid == before, "the board must not change")
	uassert.Equal(t, uint8(1), m.Turn)
	uassert.Equal(t, uint8(1), m.PlayerNumFor(bob))
	uassert.Equal(t, uint8(2), m.PlayerNumFor(aliceD))

	m.ApplyMove(1, 0, 2, 1, 2, 20)
	expectPanic(t, "seats can only be swapped before the first action", func() { m.SwapSeats() })
}
