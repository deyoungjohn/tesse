package tesse

// Seats: the match creator chooses to play as Player 1, Player 2, or leaves
// it to a fair coin flip. The opponent (human, AI agent or House Bot) always
// gets the other seat.
//
// Fair coin flip, commit-reveal. Gno has no native unpredictable randomness:
// anything computed inside one transaction can be simulated by its sender. So
// the flip mixes a secret the creator committed to BEFORE anyone joined with
// data the creator cannot choose (who joined, and when):
//
//  1. CreateMatch*(…, side=0, coinCommit=hex(sha256(secret)))
//  2. someone joins; the seats stay pending
//  3. anyone holding the secret calls RevealCoin(matchID, secret);
//     creatorSeat = 1 + (sha256(secret|joiner|joinHeight)[0] & 1)
//
// The joiner cannot bias the flip (the secret is hidden). The creator cannot
// either (the commitment is fixed first); refusing to reveal stalls the
// creator's own clock, so the opponent wins by ClaimTimeout.

import (
	"chain"
	"chain/runtime"
	"crypto/sha256"
	"encoding/hex"
	"strconv"

	"gno.land/p/nt/avl/v0"
	ts "gno.land/p/nym-tesse001/tesse/v0"
)

// Side the match creator asks to play.
const (
	SideCoin uint8 = 0 // fair coin flip (commit-reveal)
	SideP1   uint8 = 1 // Player 1: starts on the left and moves first
	SideP2   uint8 = 2 // Player 2: starts on the right, moves second
)

type seatState struct {
	Side        uint8
	Commit      string // hex sha256(secret), coin flips only
	Joiner      address
	JoinHeight  int64
	Pending     bool  // coin flip joined but not yet revealed
	CreatorSeat uint8 // 1 or 2 once known, 0 before
}

var seats avl.Tree // match ID -> *seatState

func assertSide(side uint8, commit string) {
	if side > SideP2 {
		panic("invalid side: use 0 (coin flip), 1 (Player 1) or 2 (Player 2)")
	}
	if side != SideCoin {
		if commit != "" {
			panic("coinCommit must be empty unless side is 0 (coin flip)")
		}
		return
	}
	if len(commit) != 64 {
		panic("coinCommit must be the 64-character hex sha256 of your secret (see CoinCommit)")
	}
	for _, r := range commit {
		if !((r >= '0' && r <= '9') || (r >= 'a' && r <= 'f')) {
			panic("coinCommit must be lowercase hex")
		}
	}
}

func seatOf(id string) *seatState {
	v := seats.Get(id)
	if v == nil {
		return nil
	}
	return v.(*seatState)
}

// resolveSeatsOnJoin applies the creator's side choice right after Player 2
// joined: keep, swap, or leave the coin flip pending.
func resolveSeatsOnJoin(m *ts.Match, joiner address, height int64) {
	st := seatOf(m.ID)
	if st == nil {
		return // plain CreateMatch: the creator plays Player 1
	}
	st.Joiner = joiner
	st.JoinHeight = height
	switch st.Side {
	case SideP1:
		st.CreatorSeat = 1
	case SideP2:
		m.SwapSeats()
		st.CreatorSeat = 2
	default:
		st.Pending = true
	}
}

// CoinCommit returns hex(sha256(secret)): the commitment to pass as
// coinCommit when creating a coin-flip match. It is a free, read-only query.
func CoinCommit(secret string) string {
	h := sha256.Sum256([]byte(secret))
	return hex.EncodeToString(h[:])
}

// RevealCoin settles a pending coin flip. Anyone who knows the creator's
// secret may call it (the commitment makes the result independent of who
// reveals). Player 1's move clock starts at the reveal.
func RevealCoin(cur realm, matchID string, secret string) {
	m := mustGet(matchID)
	st := seatOf(matchID)
	if st == nil || st.Side != SideCoin {
		panic("this match has no coin flip")
	}
	if !st.Pending {
		panic("the coin flip is not waiting for a reveal")
	}
	if m.IsFinished() {
		panic("match is over")
	}
	if CoinCommit(secret) != st.Commit {
		panic("secret does not match the commitment")
	}
	h := sha256.Sum256([]byte(secret + "|" + st.Joiner.String() + "|" + strconv.FormatInt(st.JoinHeight, 10)))
	if h[0]&1 == 0 {
		st.CreatorSeat = 1
	} else {
		m.SwapSeats()
		st.CreatorSeat = 2
	}
	st.Pending = false
	m.LastMoveHeight = runtime.ChainHeight() // Player 1's clock starts at the reveal
	chain.Emit("CoinFlipped",
		"id", matchID,
		"creatorSeat", strconv.Itoa(int(st.CreatorSeat)),
		"p1", m.Player1.String(),
		"by", caller(cur).String(),
	)
}

// SidePreference returns the side the creator asked for (SideP1 for plain
// CreateMatch matches).
func SidePreference(matchID string) uint8 {
	if st := seatOf(matchID); st != nil {
		return st.Side
	}
	return SideP1
}

// CoinPending reports whether a match is waiting for its coin-flip reveal.
func CoinPending(matchID string) bool {
	st := seatOf(matchID)
	if st == nil || !st.Pending {
		return false
	}
	v := matches.Get(matchID)
	return v != nil && !v.(*ts.Match).IsFinished()
}

// CreatorSeat returns the seat (1 or 2) the match creator ended up in, or 0
// while it is not known yet (open match or pending flip).
func CreatorSeat(matchID string) uint8 {
	if st := seatOf(matchID); st != nil {
		return st.CreatorSeat
	}
	if v := matches.Get(matchID); v != nil && !v.(*ts.Match).IsOpen() {
		return 1
	}
	return 0
}

// SideName returns a human-readable side choice.
func SideName(side uint8) string {
	switch side {
	case SideP1:
		return "Player 1"
	case SideP2:
		return "Player 2"
	}
	return "Coin flip"
}
