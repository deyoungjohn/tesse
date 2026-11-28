package tesse_blitz

import (
	"strings"
	"testing"

	"gno.land/p/nt/avl/v0"
	"gno.land/p/nt/testutils/v0"
	"gno.land/p/nt/uassert/v0"
	ts "gno.land/p/nym-tesse001/tesse/v0"
)

var (
	alice = testutils.TestAddress("alice")
	bob   = testutils.TestAddress("bob")
)

var _ ts.Bot = BlitzBot{} // BlitzBot satisfies the library's Bot interface

func TestStartAndBotReply(cur realm, t *testing.T) {
	games = avl.Tree{}
	testing.SetRealm(testing.NewUserRealm(alice))
	Start(cross(cur))
	m := game(alice)
	for _, o := range [][2]int{{1, 1}, {3, 1}, {1, 3}, {3, 3}} {
		uassert.True(t, m.Grid[ts.Idx(o[0], o[1])] == ts.CellBlocked)
	}
	uassert.Equal(t, 10, m.MaxTurns)
	uassert.Equal(t, int64(40), m.TimeoutBlocks)
	uassert.True(t, m.Player2Mode == ts.ModeCoachAgent)
	uassert.True(t, m.Player2 != alice)

	uassert.AbortsWithMessage(t, cur, "finish your current game first", func() { Start(cross(cur)) })

	Play(cross(cur), 0, 2, 1, 2)
	m = game(alice)
	uassert.Equal(t, 2, m.TurnCount) // your move + the bot's reply, one tx
	uassert.Equal(t, uint8(1), m.Turn)

	// An illegal move aborts before the bot moves.
	uassert.AbortsWithMessage(t, cur, "destination is blocked", func() { Play(cross(cur), 1, 2, 1, 1) })
	uassert.Equal(t, 2, game(alice).TurnCount)

	// Games are per player.
	testing.SetRealm(testing.NewUserRealm(bob))
	uassert.AbortsWithMessage(t, cur, "no game: call Start first", func() { Play(cross(cur), 0, 2, 1, 2) })
}

func TestFullGameEndsAndRestarts(cur realm, t *testing.T) {
	games = avl.Tree{}
	testing.SetRealm(testing.NewUserRealm(alice))
	Start(cross(cur))
	for step := 0; !game(alice).IsFinished(); step++ {
		mv := game(alice).LegalMoves()[0]
		if mv.IsFortify {
			Fortify(cross(cur), mv.FromX, mv.FromY)
		} else {
			Play(cross(cur), mv.FromX, mv.FromY, mv.ToX, mv.ToY)
		}
		if step > 10 {
			t.Fatalf("blitz game did not end within MaxTurns")
		}
	}
	m := GetGame(alice)
	uassert.True(t, m.TurnCount <= 10)
	uassert.True(t, m.WinReason != "")
	uassert.True(t, strings.Contains(Render(alice.String()), "Game over:"))

	Start(cross(cur)) // a finished game can be replaced
	uassert.Equal(t, 0, game(alice).TurnCount)
}

// evilBot tries to cheat by rewriting the board it is shown.
type evilBot struct{}

func (evilBot) ChooseMove(v ts.BoardView) ts.Move {
	for i := range v.Grid {
		v.Grid[i] = ts.CellEmpty
	}
	v.Turn = 9
	return v.LegalMoves()[0]
}

func TestBotOnlySeesAValueCopy(cur realm, t *testing.T) {
	games = avl.Tree{}
	testing.SetRealm(testing.NewUserRealm(alice))
	Start(cross(cur))
	before := GetGame(alice)
	var b ts.Bot = evilBot{}
	panicked := false
	func() {
		defer func() {
			if recover() != nil {
				panicked = true // empty board => no legal moves => index panic
			}
		}()
		b.ChooseMove(game(alice).View())
	}()
	uassert.True(t, panicked)
	after := GetGame(alice)
	uassert.True(t, before == after, "a bot mutated stored game state")
}

func TestRender(cur realm, t *testing.T) {
	games = avl.Tree{}
	uassert.True(t, strings.Contains(Render(""), "Call `Start()`"))
	uassert.True(t, strings.Contains(Render("<b>nope</b>"), "Call `Start()`"))
	testing.SetRealm(testing.NewUserRealm(alice))
	Start(cross(cur))
	page := Render(alice.String())
	uassert.True(t, strings.Contains(page, "Your move (Player 1)."))
	uassert.True(t, strings.Contains(page, "| **1** | P1 | # | + | # | P2 |"), page)
}
