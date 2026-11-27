// PKGPATH: gno.land/r/test/outsider
package outsider

// End-to-end Interrealm v2 flow from a FOREIGN realm:
// Direct Play human (via session/delegate key) vs Coach Mode agent (via agent
// delegate), copy-tamper regression, timeout claim, and prune by a bystander.

import (
	"testing"

	"gno.land/p/nt/testutils/v0"
	ts "gno.land/p/nym-tesse001/tesse/v0"
	arena "gno.land/r/nym-tesse001/tesse/v0"
)

func main(cur realm) {
	alice := testutils.TestAddress("alice")
	aliceKey := testutils.TestAddress("alice-key")
	bob := testutils.TestAddress("bob")
	bobAgent := testutils.TestAddress("bob-agent")
	carol := testutils.TestAddress("carol")

	testing.SetRealm(testing.NewUserRealm(alice))
	id := arena.CreateMatch(cross(cur), 0, 0, aliceKey, 20)
	testing.SetRealm(testing.NewUserRealm(bob))
	arena.JoinMatch(cross(cur), id, 1, 1, bobAgent)

	testing.SetRealm(testing.NewUserRealm(aliceKey))
	arena.PlayMove(cross(cur), id, 0, 2, 1, 2)
	testing.SetRealm(testing.NewUserRealm(bobAgent))
	arena.PlayMove(cross(cur), id, 4, 2, 3, 2)

	// Copy-tamper regression (Borrow Rule #2): GetMatch hands out a VALUE.
	// Driving the /p/ mutator on it must not touch arena state.
	c := arena.GetMatch(id)
	c.ApplyMove(1, 1, 2, 2, 2, 0)
	println("copy turn:", c.TurnCount, "| arena turn:", arena.GetMatch(id).TurnCount)
	println("arena (2,2) still empty:", arena.GetMatch(id).Grid[ts.Idx(2, 2)] == ts.CellEmpty)

	// P1 stalls; a bystander claims the timeout for P2, then prunes later.
	testing.SkipHeights(21)
	testing.SetRealm(testing.NewUserRealm(carol))
	arena.ClaimTimeout(cross(cur), id)
	m := arena.GetMatch(id)
	println("winner is bob:", m.Winner == bob, "| reason:", m.WinReason)
	println("bob AvH wins:", arena.GetPlayerStats(bob).AvHWins, "| alice HvA losses:", arena.GetPlayerStats(alice).HvALosses)
	println("agent key credited:", arena.GetPlayerStats(bobAgent).TotalMatches)

	testing.SkipHeights(51)
	arena.PruneMatch(cross(cur), id)
	println("pruned:", !arena.HasMatch(id), "| unique players:", arena.UniquePlayers())
}

// Output:
// copy turn: 3 | arena turn: 2
// arena (2,2) still empty: true
// winner is bob: true | reason: timeout
// bob AvH wins: 1 | alice HvA losses: 1
// agent key credited: 0
// pruned: true | unique players: 2
