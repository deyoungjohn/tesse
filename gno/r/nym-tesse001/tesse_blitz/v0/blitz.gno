// Package tesse_blitz is a companion realm built on the Tesse rules library
// with zero glue: "Tavern Blitz" (4 pillars, 10 turns) against an on-chain bot.
// The bot only ever sees m.View(), a value copy, so it cannot touch game state.
package tesse_blitz

import (
	"chain/runtime"

	"gno.land/p/nt/avl/v0"
	ts "gno.land/p/nym-tesse001/tesse/v0"
)

var games avl.Tree // player address -> *ts.Match (one game each; never handed out)

// BlitzBot is a readable greedy strategy: capture > Control Zone > first legal action.
type BlitzBot struct{}

func (BlitzBot) ChooseMove(v ts.BoardView) ts.Move {
	moves := v.LegalMoves()
	best, bestScore := moves[0], -1
	for _, mv := range moves {
		score := 0
		if !mv.IsFortify && v.Grid[ts.Idx(mv.ToX, mv.ToY)].Owner() == 3-v.Turn {
			score += 2
		}
		if !mv.IsFortify && ts.IsControlZone(mv.ToX, mv.ToY) {
			score++
		}
		if score > bestScore {
			best, bestScore = mv, score
		}
	}
	return best
}

// Config is the Tavern Blitz variant: a 4-pillar cross, 10 turns, 40-block timeout.
func Config() ts.GameConfig {
	return ts.GameConfig{Obstacles: [][2]int{{1, 1}, {3, 1}, {1, 3}, {3, 3}}, MaxTurns: 10, TimeoutBlocks: 40}
}

// Start opens a Blitz game against the bot (replacing your finished one).
func Start(cur realm) {
	p := cur.Previous().Address()
	if v := games.Get(p.String()); v != nil && !v.(*ts.Match).IsFinished() {
		panic("finish your current game first")
	}
	h := runtime.ChainHeight()
	m := ts.NewMatch(p.String(), p, "", ts.ModeDirectSession, ts.StanceBalanced, Config(), h)
	m.Join(cur.Address(), "", ts.ModeCoachAgent, ts.StanceAggressive, h) // the bot plays as this realm
	games.Set(p.String(), m)
}

// Play moves one of your units; the bot replies in the same transaction.
func Play(cur realm, fromX, fromY, toX, toY int) {
	m := game(cur.Previous().Address())
	m.ApplyMove(1, fromX, fromY, toX, toY, runtime.ChainHeight())
	botReply(m)
}

// Fortify fortifies one of your units; the bot replies in the same transaction.
func Fortify(cur realm, x, y int) {
	m := game(cur.Previous().Address())
	m.ApplyFortify(1, x, y, runtime.ChainHeight())
	botReply(m)
}

func botReply(m *ts.Match) {
	if m.IsFinished() {
		return
	}
	mv := BlitzBot{}.ChooseMove(m.View())
	if mv.IsFortify {
		m.ApplyFortify(2, mv.FromX, mv.FromY, runtime.ChainHeight())
	} else {
		m.ApplyMove(2, mv.FromX, mv.FromY, mv.ToX, mv.ToY, runtime.ChainHeight())
	}
}

func game(p address) *ts.Match {
	v := games.Get(p.String())
	if v == nil {
		panic("no game: call Start first")
	}
	return v.(*ts.Match)
}

// GetGame returns a value copy of a player's game.
func GetGame(p address) ts.Match {
	m := *game(p)
	return m
}

// Render shows a player's game at path "<address>".
func Render(path string) string {
	v := games.Get(path)
	if v == nil {
		return "# Tavern Blitz\n\nBeat BlitzBot in 10 turns on a 4-pillar board. Call `Start()`, then `Play(fromX, fromY, toX, toY)` or `Fortify(x, y)`. Your game lives at `:<your address>`.\n"
	}
	m := v.(*ts.Match)
	status := "Your move (Player 1)."
	if m.IsFinished() {
		who := "BlitzBot wins"
		if m.WinnerNum() == 1 {
			who = "you win"
		}
		status = "Game over: " + who + " by " + m.WinReason + "."
	}
	return "# Tavern Blitz\n\n" + status + "\n\n" + m.RenderBoardMarkdown()
}
