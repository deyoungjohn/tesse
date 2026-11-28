package tesse

import (
	"testing"

	"gno.land/p/nt/avl/v0"
	"gno.land/p/nt/testutils/v0"
	"gno.land/p/nt/uassert/v0"
	ts "gno.land/p/nym-tesse001/tesse/v0"
)

var (
	alice    = testutils.TestAddress("alice")     // human, Direct Play
	aliceD   = testutils.TestAddress("alice-key") // alice's browser session key
	bob      = testutils.TestAddress("bob")       // coach, Coach Mode
	bobAgent = testutils.TestAddress("bob-agent") // bob's AI agent
	carol    = testutils.TestAddress("carol")     // bystander
	dave     = testutils.TestAddress("dave")
)

// reset clears all realm state between tests (t.Run does not).
func reset() {
	matches = avl.Tree{}
	openIndex = avl.Tree{}
	botLevels = avl.Tree{}
	seats = avl.Tree{}
	openByCreator = avl.Tree{}
	leaderboard = avl.Tree{}
	uniqueHumans = avl.Tree{}
	counters = Counters{}
	idGen = 0
}

// setLonePieces rewrites a stored match so that a single P1 unit sits at
// (p1x,p1y) and a single P2 unit at (p2x,p2y): handy for ending a match.
func setLonePieces(id string, p1x, p1y, p2x, p2y int) {
	m := mustGet(id)
	m.Grid = [25]ts.Cell{}
	m.Grid[ts.Idx(p1x, p1y)] = ts.CellP1Unit
	m.Grid[ts.Idx(p2x, p2y)] = ts.CellP2Unit
}

func TestCreateValidation(cur realm, t *testing.T) {
	reset()
	testing.SetRealm(testing.NewCodeRealm("gno.land/r/test/evil"))
	uassert.AbortsWithMessage(t, cur, "must be called directly by a user (MsgCall)", func() {
		CreateMatch(cross(cur), 0, 0, "", 100)
	})

	testing.SetRealm(testing.NewUserRealm(alice))
	uassert.AbortsWithMessage(t, cur, "invalid mode: use 0 (Direct Play) or 1 (Coach Mode)", func() {
		CreateMatch(cross(cur), 2, 0, "", 100)
	})
	uassert.AbortsWithMessage(t, cur, "invalid stance: use 0 (Balanced), 1 (Aggressive) or 2 (Defensive)", func() {
		CreateMatch(cross(cur), 0, 3, "", 100)
	})
	uassert.AbortsWithMessage(t, cur, "timeoutBlocks must be between 20 and 20000", func() {
		CreateMatch(cross(cur), 0, 0, "", 19)
	})
	uassert.AbortsWithMessage(t, cur, "timeoutBlocks must be between 20 and 20000", func() {
		CreateMatch(cross(cur), 0, 0, "", 20001)
	})
	uassert.AbortsWithMessage(t, cur, "delegate must differ from player", func() {
		CreateMatch(cross(cur), 0, 0, alice, 100)
	})

	uassert.Equal(t, "0000001", CreateMatch(cross(cur), 0, 0, "", 20))
	uassert.Equal(t, "0000002", CreateMatch(cross(cur), 1, 2, aliceD, 20000))
	uassert.Equal(t, "0000003", CreateMatch(cross(cur), 0, 0, "", 100))
	uassert.AbortsWithMessage(t, cur, "too many open matches: cancel one or wait for an opponent", func() {
		CreateMatch(cross(cur), 0, 0, "", 100)
	})
	CancelMatch(cross(cur), "0000001")
	uassert.Equal(t, "0000004", CreateMatch(cross(cur), 0, 0, "", 100))

	m := GetMatch("0000002")
	uassert.Equal(t, alice, m.Player1)
	uassert.Equal(t, aliceD, m.Player1Delegate)
	uassert.True(t, m.Player1Mode == ts.ModeCoachAgent)
	uassert.True(t, m.Player1Stance == ts.StanceDefensive)
	uassert.Equal(t, int64(20000), m.TimeoutBlocks)
	uassert.Equal(t, 3, openCount(alice))
	uassert.Equal(t, 4, GetCounters().Created)
	uassert.Equal(t, 1, GetCounters().Cancelled)
}

func TestJoinValidation(cur realm, t *testing.T) {
	reset()
	testing.SetRealm(testing.NewUserRealm(alice))
	id := CreateMatch(cross(cur), 0, 0, aliceD, 100)
	uassert.AbortsWithMessage(t, cur, "cannot join own match", func() { JoinMatch(cross(cur), id, 1, 0, "") })

	testing.SetRealm(testing.NewUserRealm(aliceD))
	uassert.AbortsWithMessage(t, cur, "player 1 delegate cannot join as player 2", func() { JoinMatch(cross(cur), id, 1, 0, "") })

	testing.SetRealm(testing.NewCodeRealm("gno.land/r/test/evil"))
	uassert.AbortsWithMessage(t, cur, "must be called directly by a user (MsgCall)", func() { JoinMatch(cross(cur), id, 1, 0, "") })

	testing.SetRealm(testing.NewUserRealm(bob))
	uassert.AbortsWithMessage(t, cur, "match not found", func() { JoinMatch(cross(cur), "0000099", 1, 0, "") })
	uassert.AbortsWithMessage(t, cur, "delegate already belongs to player 1", func() { JoinMatch(cross(cur), id, 1, 0, aliceD) })
	JoinMatch(cross(cur), id, 1, 0, bobAgent)
	uassert.Equal(t, 0, openCount(alice))

	testing.SetRealm(testing.NewUserRealm(carol))
	uassert.AbortsWithMessage(t, cur, "match already joined", func() { JoinMatch(cross(cur), id, 0, 0, "") })
}

func TestHumanVsAgentMatch(cur realm, t *testing.T) {
	reset()
	testing.SetRealm(testing.NewUserRealm(alice))
	id := CreateMatch(cross(cur), 0, 0, aliceD, 100) // Direct Play, browser session key
	testing.SetRealm(testing.NewUserRealm(bob))
	JoinMatch(cross(cur), id, 1, 1, bobAgent) // Coach Mode, Aggressive, AI agent

	// Strangers and the wrong side are rejected.
	testing.SetRealm(testing.NewUserRealm(carol))
	uassert.AbortsWithMessage(t, cur, "unauthorized: caller is not the active player or its delegate", func() {
		PlayMove(cross(cur), id, 0, 2, 1, 2)
	})
	testing.SetRealm(testing.NewUserRealm(bobAgent))
	uassert.AbortsWithMessage(t, cur, "unauthorized: caller is not the active player or its delegate", func() {
		PlayMove(cross(cur), id, 4, 2, 3, 2)
	})

	// P1 via delegate, P2 via agent delegate, P1 via primary.
	testing.SetRealm(testing.NewUserRealm(aliceD))
	PlayMove(cross(cur), id, 0, 2, 1, 2)
	testing.SetRealm(testing.NewUserRealm(bobAgent))
	PlayMove(cross(cur), id, 4, 2, 3, 2)
	testing.SetRealm(testing.NewUserRealm(alice))
	Fortify(cross(cur), id, 1, 2)
	uassert.Equal(t, 3, GetMatch(id).TurnCount)

	// Illegal moves surface the rules engine's reason.
	testing.SetRealm(testing.NewUserRealm(bobAgent))
	uassert.AbortsWithMessage(t, cur, "must move exactly one orthogonal square", func() { PlayMove(cross(cur), id, 3, 2, 1, 2) })
	uassert.Equal(t, 3, GetMatch(id).TurnCount) // the failed move changed nothing

	// Fast-forward to an endgame: P2 (agent side) eliminates P1.
	setLonePieces(id, 2, 2, 3, 2)
	PlayMove(cross(cur), id, 3, 2, 2, 2)

	m := GetMatch(id)
	uassert.Equal(t, bob, m.Winner) // primary, never the agent key
	uassert.Equal(t, "elimination", m.WinReason)
	uassert.AbortsWithMessage(t, cur, "match is over", func() { PlayMove(cross(cur), id, 2, 2, 2, 3) })
	testing.SetRealm(testing.NewUserRealm(carol))
	uassert.AbortsWithMessage(t, cur, "match is over", func() { Fortify(cross(cur), id, 2, 2) })

	uassert.Equal(t, 1, GetPlayerStats(bob).AvHWins)
	uassert.Equal(t, 1, GetPlayerStats(bob).TotalMatches)
	uassert.Equal(t, 1, GetPlayerStats(alice).HvALosses)
	uassert.Equal(t, 0, GetPlayerStats(aliceD).TotalMatches)
	uassert.Equal(t, 0, GetPlayerStats(bobAgent).TotalMatches)
	uassert.Equal(t, 2, UniquePlayers()) // delegates are not players

	c := GetCounters()
	uassert.Equal(t, 1, c.Started)
	uassert.Equal(t, 1, c.Finished)
	uassert.Equal(t, 1, c.HvAStarted)
	uassert.Equal(t, 1, c.HvAFinished)
	uassert.Equal(t, 1, len(RankedPlayers(LadderHumanVsAgent, 0))) // only alice played the human side
}

func TestUpdateStance(cur realm, t *testing.T) {
	reset()
	testing.SetRealm(testing.NewUserRealm(alice))
	id := CreateMatch(cross(cur), 0, 0, "", 100)
	testing.SetRealm(testing.NewUserRealm(bob))
	JoinMatch(cross(cur), id, 1, 0, bobAgent)

	UpdateStance(cross(cur), id, 2)
	uassert.True(t, GetMatch(id).Player2Stance == ts.StanceDefensive)
	uassert.AbortsWithMessage(t, cur, "invalid stance: use 0 (Balanced), 1 (Aggressive) or 2 (Defensive)", func() {
		UpdateStance(cross(cur), id, 3)
	})

	testing.SetRealm(testing.NewUserRealm(bobAgent))
	uassert.AbortsWithMessage(t, cur, "only a primary player can update their stance", func() {
		UpdateStance(cross(cur), id, 1)
	})
	testing.SetRealm(testing.NewUserRealm(carol))
	uassert.AbortsWithMessage(t, cur, "only a primary player can update their stance", func() {
		UpdateStance(cross(cur), id, 1)
	})
	testing.SetRealm(testing.NewUserRealm(alice))
	UpdateStance(cross(cur), id, 1)
	uassert.True(t, GetMatch(id).Player1Stance == ts.StanceAggressive)
}

func TestTimeoutAndPrune(cur realm, t *testing.T) {
	reset()
	testing.SetRealm(testing.NewUserRealm(alice))
	id := CreateMatch(cross(cur), 0, 0, "", 100)
	testing.SetRealm(testing.NewUserRealm(bob))
	JoinMatch(cross(cur), id, 1, 0, "")

	testing.SetRealm(testing.NewUserRealm(carol))
	uassert.AbortsWithMessage(t, cur, "match not finished", func() { PruneMatch(cross(cur), id) })
	testing.SkipHeights(100)
	uassert.False(t, CanClaimTimeout(id))
	uassert.AbortsWithMessage(t, cur, "timeout not reached", func() { ClaimTimeout(cross(cur), id) })
	testing.SkipHeights(1)
	uassert.True(t, CanClaimTimeout(id))
	ClaimTimeout(cross(cur), id) // a bystander may claim; P1 stalled, so P2 wins
	m := GetMatch(id)
	uassert.Equal(t, bob, m.Winner)
	uassert.Equal(t, "timeout", m.WinReason)
	uassert.Equal(t, 1, GetPlayerStats(bob).AvHWins)
	uassert.AbortsWithMessage(t, cur, "timeout not reached", func() { ClaimTimeout(cross(cur), id) })

	uassert.False(t, CanPrune(id))
	testing.SkipHeights(50)
	uassert.AbortsWithMessage(t, cur, "prune delay not reached", func() { PruneMatch(cross(cur), id) })
	testing.SkipHeights(1)
	uassert.True(t, CanPrune(id))
	PruneMatch(cross(cur), id)
	uassert.False(t, HasMatch(id))
	uassert.Equal(t, 0, MatchCount())
	uassert.Equal(t, 1, GetCounters().Pruned)
	// Stats survive pruning.
	uassert.Equal(t, 1, GetPlayerStats(bob).TotalMatches)
	uassert.AbortsWithMessage(t, cur, "match not found", func() { PruneMatch(cross(cur), id) })
}

func TestCancel(cur realm, t *testing.T) {
	reset()
	testing.SetRealm(testing.NewUserRealm(alice))
	id := CreateMatch(cross(cur), 0, 0, aliceD, 100)

	testing.SetRealm(testing.NewUserRealm(bob))
	uassert.AbortsWithMessage(t, cur, "only the match creator can cancel it", func() { CancelMatch(cross(cur), id) })
	testing.SetRealm(testing.NewUserRealm(aliceD))
	uassert.AbortsWithMessage(t, cur, "only the match creator can cancel it", func() { CancelMatch(cross(cur), id) })

	testing.SetRealm(testing.NewUserRealm(alice))
	CancelMatch(cross(cur), id)
	uassert.False(t, HasMatch(id))
	uassert.Equal(t, 0, openCount(alice))

	id2 := CreateMatch(cross(cur), 0, 0, "", 100)
	testing.SetRealm(testing.NewUserRealm(bob))
	JoinMatch(cross(cur), id2, 0, 0, "")
	testing.SetRealm(testing.NewUserRealm(alice))
	uassert.AbortsWithMessage(t, cur, "match already started", func() { CancelMatch(cross(cur), id2) })
}

func TestLadders(cur realm, t *testing.T) {
	reset()
	// Human vs Human: both Direct. bob wins on timeout.
	testing.SetRealm(testing.NewUserRealm(alice))
	hvh := CreateMatch(cross(cur), 0, 0, "", 20)
	testing.SetRealm(testing.NewUserRealm(bob))
	JoinMatch(cross(cur), hvh, 0, 0, "")

	// Agent vs Agent: both Coach. dave wins on timeout.
	testing.SetRealm(testing.NewUserRealm(carol))
	ava := CreateMatch(cross(cur), 1, 0, "", 20)
	testing.SetRealm(testing.NewUserRealm(dave))
	JoinMatch(cross(cur), ava, 1, 0, "")

	testing.SkipHeights(21)
	ClaimTimeout(cross(cur), hvh)
	ClaimTimeout(cross(cur), ava)

	uassert.Equal(t, 1, GetPlayerStats(bob).HvHWins)
	uassert.Equal(t, 1, GetPlayerStats(alice).HvHLosses)
	uassert.Equal(t, 1, GetPlayerStats(dave).AvAWins)
	uassert.Equal(t, 1, GetPlayerStats(carol).AvALosses)
	uassert.Equal(t, 0, GetPlayerStats(bob).HvAWins)

	ranked := RankedPlayers(LadderHumanVsHuman, 0)
	uassert.Equal(t, 2, len(ranked))
	uassert.Equal(t, bob, ranked[0].Address)
	uassert.Equal(t, alice, ranked[1].Address)
	uassert.Equal(t, 1, len(RankedPlayers(LadderHumanVsHuman, 1)))
	uassert.Equal(t, 0, len(RankedPlayers(LadderHumanVsAgent, 0)))

	c := GetCounters()
	uassert.Equal(t, 1, c.HvHStarted)
	uassert.Equal(t, 1, c.AvAStarted)
	uassert.Equal(t, 0, c.HvAStarted)
	uassert.Equal(t, 4, UniquePlayers())
	uassert.True(t, LadderOf(GetMatch(ava)) == LadderAgentVsAgent)
}

func TestReadAPIsReturnCopies(cur realm, t *testing.T) {
	reset()
	testing.SetRealm(testing.NewUserRealm(alice))
	id := CreateMatch(cross(cur), 0, 0, "", 100)
	testing.SetRealm(testing.NewUserRealm(bob))
	JoinMatch(cross(cur), id, 1, 0, "")

	c := GetMatch(id)
	c.Grid[ts.Idx(0, 2)] = ts.CellEmpty
	c.ApplyMove(1, 0, 1, 1, 1, 0) // mutates the copy only
	v := GetView(id)
	v.Grid[ts.Idx(0, 3)] = ts.CellEmpty

	s := GetMatch(id)
	uassert.Equal(t, 0, s.TurnCount)
	uassert.True(t, s.Grid[ts.Idx(0, 2)] == ts.CellP1Unit)
	uassert.True(t, s.Grid[ts.Idx(0, 3)] == ts.CellP1Unit)
	uassert.Equal(t, 8, len(LegalMoves(id)))
	uassert.Equal(t, 1, c.TurnCount)
}

func TestCreateMatchVsBot(cur realm, t *testing.T) {
	reset()
	testing.SetRealm(testing.NewCodeRealm("gno.land/r/test/evil"))
	uassert.AbortsWithMessage(t, cur, "must be called directly by a user (MsgCall)", func() { CreateMatchVsBot(cross(cur), 3, 100, 1, "") })

	testing.SetRealm(testing.NewUserRealm(alice))
	uassert.AbortsWithMessage(t, cur, "invalid bot level: use 1 (Easy), 2 (Medium) or 3 (Hard)", func() { CreateMatchVsBot(cross(cur), 0, 100, 1, "") })
	uassert.AbortsWithMessage(t, cur, "invalid bot level: use 1 (Easy), 2 (Medium) or 3 (Hard)", func() { CreateMatchVsBot(cross(cur), 4, 100, 1, "") })
	uassert.AbortsWithMessage(t, cur, "timeoutBlocks must be between 20 and 20000", func() { CreateMatchVsBot(cross(cur), 3, 5, 1, "") })

	id := CreateMatchVsBot(cross(cur), BotHard, 100, 1, "")
	uassert.Equal(t, BotHard, BotLevel(id))
	uassert.Equal(t, "Hard", BotLevelName(BotLevel(id)))
	m := GetMatch(id)
	uassert.Equal(t, alice, m.Player1)
	uassert.True(t, m.Player1Mode == ts.ModeDirectSession)
	uassert.Equal(t, uint8(0), BotLevel("0000099"))

	// Shares the open-match cap with CreateMatch.
	CreateMatchVsBot(cross(cur), BotEasy, 100, 1, "")
	CreateMatch(cross(cur), 0, 0, "", 100)
	uassert.AbortsWithMessage(t, cur, "too many open matches: cancel one or wait for an opponent", func() { CreateMatchVsBot(cross(cur), 2, 100, 1, "") })

	// Cancel clears the request.
	CancelMatch(cross(cur), id)
	uassert.Equal(t, uint8(0), BotLevel(id))
}
