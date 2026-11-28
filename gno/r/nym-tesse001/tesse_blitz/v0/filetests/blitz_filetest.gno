// PKGPATH: gno.land/r/test/visitor
package visitor

// A foreign realm plays Tavern Blitz. Each call mutates the *ts.Match that
// lives in tesse_blitz's own storage through the /p/ pointer-receiver methods
// (Borrow Rule #2 keeps the writes in the receiver's realm), the state
// persists between calls, and the public arena is untouched.

import (
	"testing"

	"gno.land/p/nt/testutils/v0"
	arena "gno.land/r/nym-tesse001/tesse/v0"
	blitz "gno.land/r/nym-tesse001/tesse_blitz/v0"
)

func main(cur realm) {
	alice := testutils.TestAddress("alice")
	testing.SetRealm(testing.NewUserRealm(alice))
	blitz.Start(cross(cur))
	blitz.Play(cross(cur), 0, 2, 1, 2)
	blitz.Fortify(cross(cur), 1, 2)
	g := blitz.GetGame(alice)
	println("turns played:", g.TurnCount, "| player to move:", g.Turn)

	// Mutating the returned copy changes nothing in blitz storage.
	g.ApplyMove(1, 1, 2, 2, 2, 0)
	println("copy turns:", g.TurnCount, "| stored turns:", blitz.GetGame(alice).TurnCount)
	println("arena matches:", arena.MatchCount())
}

// Output:
// turns played: 4 | player to move: 1
// copy turns: 5 | stored turns: 4
// arena matches: 0
