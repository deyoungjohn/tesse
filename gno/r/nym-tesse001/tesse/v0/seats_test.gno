package tesse

import (
	"chain/runtime"
	"crypto/sha256"
	"strconv"
	"testing"

	"gno.land/p/nt/uassert/v0"
)

func TestSideValidation(cur realm, t *testing.T) {
	reset()
	testing.SetRealm(testing.NewUserRealm(alice))
	uassert.AbortsWithMessage(t, cur, "invalid side: use 0 (coin flip), 1 (Player 1) or 2 (Player 2)", func() {
		CreateMatchWithSide(cross(cur), 0, 0, "", 100, 3, "")
	})
	uassert.AbortsWithMessage(t, cur, "coinCommit must be empty unless side is 0 (coin flip)", func() {
		CreateMatchWithSide(cross(cur), 0, 0, "", 100, 2, CoinCommit("x"))
	})
	uassert.AbortsWithMessage(t, cur, "coinCommit must be the 64-character hex sha256 of your secret (see CoinCommit)", func() {
		CreateMatchWithSide(cross(cur), 0, 0, "", 100, 0, "abc")
	})
	uassert.AbortsWithMessage(t, cur, "coinCommit must be lowercase hex", func() {
		CreateMatchWithSide(cross(cur), 0, 0, "", 100, 0, "Z"+CoinCommit("x")[1:])
	})
	uassert.Equal(t, 0, MatchCount())
	uassert.Equal(t, 64, len(CoinCommit("x")))
}

func TestCreatorChoosesPlayer2(cur realm, t *testing.T) {
	reset()
	testing.SetRealm(testing.NewUserRealm(alice))
	id := CreateMatchWithSide(cross(cur), 0, 0, aliceD, 100, SideP2, "")
	uassert.Equal(t, SideP2, SidePreference(id))
	uassert.Equal(t, uint8(0), CreatorSeat(id))

	testing.SetRealm(testing.NewUserRealm(bob))
	JoinMatch(cross(cur), id, 1, 0, bobAgent)
	m := GetMatch(id)
	uassert.Equal(t, bob, m.Player1) // the joiner takes the seat the creator left
	uassert.Equal(t, bobAgent, m.Player1Delegate)
	uassert.Equal(t, alice, m.Player2)
	uassert.Equal(t, aliceD, m.Player2Delegate)
	uassert.Equal(t, uint8(2), CreatorSeat(id))
	uassert.Equal(t, 0, openCount(alice))

	testing.SetRealm(testing.NewUserRealm(aliceD))
	uassert.AbortsWithMessage(t, cur, "unauthorized: caller is not the active player or its delegate", func() {
		PlayMove(cross(cur), id, 0, 2, 1, 2)
	})
	testing.SetRealm(testing.NewUserRealm(bobAgent))
	PlayMove(cross(cur), id, 0, 2, 1, 2) // bob moves first as Player 1
	has(t, Render("match/"+id), "| Seats | Creator chose Player 2 | |")
}

func TestPlainCreateMatchIsPlayer1(cur realm, t *testing.T) {
	reset()
	testing.SetRealm(testing.NewUserRealm(alice))
	id := CreateMatch(cross(cur), 0, 0, "", 100)
	uassert.Equal(t, SideP1, SidePreference(id))
	testing.SetRealm(testing.NewUserRealm(bob))
	JoinMatch(cross(cur), id, 1, 0, "")
	uassert.Equal(t, alice, GetMatch(id).Player1)
	uassert.Equal(t, uint8(1), CreatorSeat(id))
	uassert.False(t, CoinPending(id))
}

// expectedCreatorSeat mirrors RevealCoin's formula.
func expectedCreatorSeat(secret string, joiner address, joinHeight int64) uint8 {
	h := sha256.Sum256([]byte(secret + "|" + joiner.String() + "|" + strconv.FormatInt(joinHeight, 10)))
	if h[0]&1 == 0 {
		return 1
	}
	return 2
}

func TestCoinFlip(cur realm, t *testing.T) {
	seen := [3]bool{}
	for i := 0; i < 12 && !(seen[1] && seen[2]); i++ {
		reset()
		secret := "tesse-secret-" + strconv.Itoa(i)
		testing.SetRealm(testing.NewUserRealm(alice))
		id := CreateMatchWithSide(cross(cur), 0, 0, "", 100, SideCoin, CoinCommit(secret))
		has(t, Render("open"), "| Coin flip |")

		testing.SetRealm(testing.NewUserRealm(bob))
		joinHeight := runtime.ChainHeight()
		JoinMatch(cross(cur), id, 1, 0, "")
		uassert.True(t, CoinPending(id))
		uassert.Equal(t, uint8(0), CreatorSeat(id))
		has(t, Render("match/"+id), "_No moves until the coin flip is revealed._")

		// Nobody can move before the reveal.
		uassert.AbortsWithMessage(t, cur, "waiting for the coin flip: the match creator must reveal it first", func() {
			PlayMove(cross(cur), id, 4, 2, 3, 2)
		})
		testing.SetRealm(testing.NewUserRealm(alice))
		uassert.AbortsWithMessage(t, cur, "waiting for the coin flip: the match creator must reveal it first", func() {
			PlayMove(cross(cur), id, 0, 2, 1, 2)
		})
		uassert.AbortsWithMessage(t, cur, "secret does not match the commitment", func() {
			RevealCoin(cross(cur), id, "wrong")
		})

		// Anyone holding the secret may reveal (here a bystander relays it).
		testing.SkipHeights(30)
		testing.SetRealm(testing.NewUserRealm(carol))
		RevealCoin(cross(cur), id, secret)
		uassert.False(t, CoinPending(id))
		want := expectedCreatorSeat(secret, bob, joinHeight)
		uassert.Equal(t, want, CreatorSeat(id))
		m := GetMatch(id)
		if want == 1 {
			uassert.Equal(t, alice, m.Player1)
		} else {
			uassert.Equal(t, bob, m.Player1)
		}
		uassert.Equal(t, runtime.ChainHeight(), m.LastMoveHeight) // P1's clock starts at the reveal
		has(t, Render("match/"+id), "Coin flip: the creator plays Player "+strconv.Itoa(int(want)))
		uassert.AbortsWithMessage(t, cur, "the coin flip is not waiting for a reveal", func() {
			RevealCoin(cross(cur), id, secret)
		})
		seen[want] = true
	}
	uassert.True(t, seen[1] && seen[2], "both coin outcomes must be reachable")
}

func TestCoinNotRevealedForfeits(cur realm, t *testing.T) {
	reset()
	secret := "never-revealed"
	testing.SetRealm(testing.NewUserRealm(alice))
	id := CreateMatchWithSide(cross(cur), 0, 0, "", 20, SideCoin, CoinCommit(secret))
	testing.SetRealm(testing.NewUserRealm(bob))
	JoinMatch(cross(cur), id, 1, 0, "")
	testing.SkipHeights(21)
	ClaimTimeout(cross(cur), id) // the creator stalled on the reveal
	m := GetMatch(id)
	uassert.Equal(t, bob, m.Winner)
	uassert.Equal(t, "timeout", m.WinReason)
	uassert.False(t, CoinPending(id))
	uassert.AbortsWithMessage(t, cur, "match is over", func() { RevealCoin(cross(cur), id, secret) })
}

func TestVsBotSideAndCoin(cur realm, t *testing.T) {
	reset()
	testing.SetRealm(testing.NewUserRealm(alice))
	id := CreateMatchVsBot(cross(cur), BotHard, 100, SideP2, "")
	testing.SetRealm(testing.NewUserRealm(bob)) // stands in for the House Bot
	JoinMatch(cross(cur), id, 1, 0, "")
	uassert.Equal(t, bob, GetMatch(id).Player1) // the bot takes the seat left over

	testing.SetRealm(testing.NewUserRealm(alice))
	id2 := CreateMatchVsBot(cross(cur), BotEasy, 100, SideCoin, CoinCommit("vs-bot"))
	uassert.Equal(t, SideCoin, SidePreference(id2))
	uassert.Equal(t, BotEasy, BotLevel(id2))
	testing.SetRealm(testing.NewUserRealm(bob))
	JoinMatch(cross(cur), id2, 1, 0, "")
	uassert.True(t, CoinPending(id2))
	testing.SetRealm(testing.NewUserRealm(alice))
	RevealCoin(cross(cur), id2, "vs-bot")
	uassert.False(t, CoinPending(id2))

	// Cancel and prune clean the seat state up.
	testing.SetRealm(testing.NewUserRealm(alice))
	id3 := CreateMatchWithSide(cross(cur), 0, 0, "", 100, SideCoin, CoinCommit("c"))
	CancelMatch(cross(cur), id3)
	uassert.Equal(t, SideP1, SidePreference(id3)) // default once gone
}
