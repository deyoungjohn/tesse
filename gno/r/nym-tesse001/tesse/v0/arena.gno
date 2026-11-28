// Package tesse is the public Tesse arena: it hosts matches of the 5×5
// tactical territory duel defined by gno.land/p/nym-tesse001/tesse/v0.
//
// Two play modes, one board:
//   - Direct Play (mode 0): a human signs once; moves come from a browser
//     session key, either a native gno session or a delegate address.
//   - Coach Mode (mode 1): a human signs once to set a stance and bind
//     their AI agent's address as delegate; the agent plays every turn.
//
// Security invariants:
//   - Every state-mutating function takes `cur realm` first and panics on
//     any invalid input before mutating.
//   - No *ts.Match ever leaves this realm. A foreign realm holding the
//     pointer could drive its /p/ mutators against our storage (Borrow Rule
//     #2). Read APIs return value copies only.
//   - The leaderboard credits primary player addresses, never delegates.
package tesse

import (
	"chain"
	"chain/runtime"
	"strconv"

	"strings"

	"gno.land/p/nt/avl/v0"
	"gno.land/p/nt/markdown/sanitize/v0"
	"gno.land/p/nt/seqid/v0"
	ts "gno.land/p/nym-tesse001/tesse/v0"
)

const (
	MinTimeoutBlocks  int64 = 20
	MaxTimeoutBlocks  int64 = 20000
	PruneDelayBlocks  int64 = 50 // blocks after a match ends before anyone may prune it
	MaxOpenPerCreator       = 3  // unjoined matches one address may have at a time
)

// admin is the deployer (tesse-orch). Its ONLY power is SetWebBoardURL, a
// cosmetic link; it cannot touch matches, moves or the leaderboard.
const admin = address("g18t26a085uy3cz5eq9sq5przpewtu0pjl8s8a22")

var (
	matches       avl.Tree // match ID -> *ts.Match. NEVER hand these pointers out.
	openIndex     avl.Tree // match ID -> true, for matches waiting for Player 2
	openByCreator avl.Tree // Player1 address -> int (unjoined matches)
	idGen         seqid.ID
	webBoardURL   = "https://deyoungjohn.github.io/tesse/" // Direct Play board (Phase 6)
	botLevels     avl.Tree                                 // match ID -> uint8 House Bot level requested at creation
)

// House Bot difficulty levels a player can request with CreateMatchVsBot.
const (
	BotEasy   uint8 = 1
	BotMedium uint8 = 2
	BotHard   uint8 = 3
)

// ---------------------------------------------------------------------------
// Internal helpers

func mustGet(id string) *ts.Match {
	v := matches.Get(id)
	if v == nil {
		panic("match not found")
	}
	return v.(*ts.Match)
}

func caller(cur realm) address { return cur.Previous().Address() }

func assertUserCall(cur realm) {
	if !cur.Previous().IsUserCall() {
		panic("must be called directly by a user (MsgCall)")
	}
}

func assertMode(mode uint8) {
	if mode > uint8(ts.ModeCoachAgent) {
		panic("invalid mode: use 0 (Direct Play) or 1 (Coach Mode)")
	}
}

func assertStance(stance uint8) {
	if stance > uint8(ts.StanceDefensive) {
		panic("invalid stance: use 0 (Balanced), 1 (Aggressive) or 2 (Defensive)")
	}
}

func openCount(a address) int {
	v := openByCreator.Get(a.String())
	if v == nil {
		return 0
	}
	return v.(int)
}

func setOpenCount(a address, n int) {
	if n <= 0 {
		openByCreator.Remove(a.String())
		return
	}
	openByCreator.Set(a.String(), n)
}

// authorizeTurn returns the player number the caller acts for, and panics
// unless the caller is the player to move or that player's delegate. A native
// gno session key appears here as its master (primary) address.
func authorizeTurn(m *ts.Match, who address) uint8 {
	if m.IsFinished() {
		panic("match is over")
	}
	if CoinPending(m.ID) {
		panic("waiting for the coin flip: the match creator must reveal it first")
	}
	p := m.PlayerNumFor(who)
	if p == 0 || p != m.Turn {
		panic("unauthorized: caller is not the active player or its delegate")
	}
	return p
}

func afterAction(m *ts.Match, p uint8, action string) {
	chain.Emit("MovePlayed",
		"id", m.ID,
		"player", strconv.Itoa(int(p)),
		"action", action,
		"turn", strconv.Itoa(m.TurnCount),
	)
	if m.IsFinished() {
		finishMatch(m)
	}
}

func finishMatch(m *ts.Match) {
	recordResult(m)
	chain.Emit("MatchFinished",
		"id", m.ID,
		"winner", m.Winner.String(),
		"reason", m.WinReason,
	)
}

// ---------------------------------------------------------------------------
// Crossing functions (state mutators)

// CreateMatch opens a new match as Player 1 and returns its ID.
// mode: 0 Direct Play, 1 Coach Mode. stance: 0 Balanced, 1 Aggressive,
// 2 Defensive. delegate: an extra address allowed to play your turns (your
// browser session key or your AI agent), or empty for none. timeoutBlocks:
// how long each player may take per turn (20..20000 blocks).
// The creator plays Player 1; use CreateMatchWithSide to choose Player 2 or a
// coin flip.
func CreateMatch(cur realm, mode uint8, stance uint8, delegate address, timeoutBlocks int64) string {
	assertUserCall(cur)
	return createMatch(caller(cur), mode, stance, delegate, timeoutBlocks, SideP1, "")
}

// CreateMatchWithSide is CreateMatch plus a side choice: side 1 = Player 1,
// 2 = Player 2, 0 = fair coin flip, which needs coinCommit =
// hex(sha256(secret)) (see CoinCommit and RevealCoin in seats.gno).
func CreateMatchWithSide(cur realm, mode uint8, stance uint8, delegate address, timeoutBlocks int64, side uint8, coinCommit string) string {
	assertUserCall(cur)
	return createMatch(caller(cur), mode, stance, delegate, timeoutBlocks, side, coinCommit)
}

// CreateMatchVsBot opens a Direct Play match for the House Bot at the chosen
// difficulty (1 Easy, 2 Medium, 3 Hard). side picks your seat as in
// CreateMatchWithSide; the bot takes the other one. The bot is an off-chain
// alpha-beta player that watches for these requests.
func CreateMatchVsBot(cur realm, level uint8, timeoutBlocks int64, side uint8, coinCommit string) string {
	assertUserCall(cur)
	if level < BotEasy || level > BotHard {
		panic("invalid bot level: use 1 (Easy), 2 (Medium) or 3 (Hard)")
	}
	id := createMatch(caller(cur), uint8(ts.ModeDirectSession), uint8(ts.StanceBalanced), address(""), timeoutBlocks, side, coinCommit)
	botLevels.Set(id, level)
	chain.Emit("HouseBotRequested", "id", id, "level", BotLevelName(level))
	return id
}

func createMatch(p1 address, mode uint8, stance uint8, delegate address, timeoutBlocks int64, side uint8, coinCommit string) string {
	assertMode(mode)
	assertStance(stance)
	assertSide(side, coinCommit)
	if timeoutBlocks < MinTimeoutBlocks || timeoutBlocks > MaxTimeoutBlocks {
		panic("timeoutBlocks must be between 20 and 20000")
	}
	if openCount(p1) >= MaxOpenPerCreator {
		panic("too many open matches: cancel one or wait for an opponent")
	}

	cfg := ts.DefaultConfig()
	cfg.TimeoutBlocks = timeoutBlocks
	// Build (and so validate) the match before consuming an ID.
	m := ts.NewMatch("pending", p1, delegate, ts.PlayMode(mode), ts.Stance(stance), cfg, runtime.ChainHeight())
	id := idGen.Next().String()
	m.ID = id

	matches.Set(id, m)
	openIndex.Set(id, true)
	seats.Set(id, &seatState{Side: side, Commit: coinCommit})
	setOpenCount(p1, openCount(p1)+1)
	notePlayer(p1)
	counters.Created++
	chain.Emit("MatchCreated", "id", id, "p1", p1.String(), "mode", ModeName(ts.PlayMode(mode)), "side", SideName(side))
	return id
}

// JoinMatch takes the Player 2 seat of an open match.
func JoinMatch(cur realm, matchID string, mode uint8, stance uint8, delegate address) {
	assertUserCall(cur)
	assertMode(mode)
	assertStance(stance)
	m := mustGet(matchID)
	p2 := caller(cur)
	h := runtime.ChainHeight()
	m.Join(p2, delegate, ts.PlayMode(mode), ts.Stance(stance), h)

	openIndex.Remove(matchID)
	setOpenCount(m.Player1, openCount(m.Player1)-1) // the creator, before any seat swap
	resolveSeatsOnJoin(m, p2, h)
	notePlayer(p2)
	noteStarted(m)
	chain.Emit("MatchJoined", "id", matchID, "p2", p2.String(), "mode", ModeName(ts.PlayMode(mode)))
}

// CancelMatch deletes your own match while nobody has joined it yet. The
// freed storage deposit is refunded to you.
func CancelMatch(cur realm, matchID string) {
	m := mustGet(matchID)
	if caller(cur) != m.Player1 {
		panic("only the match creator can cancel it")
	}
	if !m.IsOpen() {
		panic("match already started")
	}
	matches.Remove(matchID)
	openIndex.Remove(matchID)
	botLevels.Remove(matchID)
	seats.Remove(matchID)
	setOpenCount(m.Player1, openCount(m.Player1)-1)
	counters.Cancelled++
	chain.Emit("MatchCancelled", "id", matchID)
}

// UpdateStance changes your Coach Mode stance mid-match. Only the primary
// player may call it, never the delegate (the agent cannot coach itself).
func UpdateStance(cur realm, matchID string, newStance uint8) {
	assertStance(newStance)
	m := mustGet(matchID)
	who := caller(cur)
	var p uint8
	switch who {
	case m.Player1:
		p = 1
	case m.Player2:
		p = 2
	default:
		panic("only a primary player can update their stance")
	}
	m.SetStance(p, ts.Stance(newStance))
	chain.Emit("StanceUpdated", "id", matchID, "player", strconv.Itoa(int(p)), "stance", StanceName(ts.Stance(newStance)))
}

// PlayMove moves one of your units one orthogonal square (capturing an enemy
// unit, or a fortified one with a Flank Break).
func PlayMove(cur realm, matchID string, fromX, fromY, toX, toY int) {
	m := mustGet(matchID)
	p := authorizeTurn(m, caller(cur))
	m.ApplyMove(p, fromX, fromY, toX, toY, runtime.ChainHeight())
	afterAction(m, p, "move")
}

// Fortify fortifies one of your units until the start of your next turn.
func Fortify(cur realm, matchID string, x, y int) {
	m := mustGet(matchID)
	p := authorizeTurn(m, caller(cur))
	m.ApplyFortify(p, x, y, runtime.ChainHeight())
	afterAction(m, p, "fortify")
}

// ClaimTimeout ends a stalled match: once the player to move has exceeded
// the timeout, anyone may call this and the waiting player wins.
func ClaimTimeout(cur realm, matchID string) {
	m := mustGet(matchID)
	m.ApplyTimeout(runtime.ChainHeight())
	finishMatch(m)
}

// PruneMatch deletes a finished match once PruneDelayBlocks have passed. Anyone
// may call it: GnoVM refunds the freed storage deposit to the caller.
func PruneMatch(cur realm, matchID string) {
	m := mustGet(matchID)
	if !m.IsFinished() {
		panic("match not finished")
	}
	if runtime.ChainHeight() <= m.LastMoveHeight+PruneDelayBlocks {
		panic("prune delay not reached")
	}
	matches.Remove(matchID)
	botLevels.Remove(matchID)
	seats.Remove(matchID)
	counters.Pruned++
	chain.Emit("MatchPruned", "id", matchID, "by", caller(cur).String())
}

// SetWebBoardURL points the "Open 1-Click Direct Play Board" button at the
// hosted web client. Admin only; must be an https URL.
func SetWebBoardURL(cur realm, url string) {
	if caller(cur) != admin {
		panic("admin only")
	}
	if len(url) > 200 || !strings.HasPrefix(url, "https://") || sanitize.URL(url) != url ||
		strings.ContainsAny(url, " \t\r\n\"'<>`|") {
		panic("invalid url")
	}
	webBoardURL = url
	chain.Emit("WebBoardURLUpdated", "url", url)
}

// BotLevel returns the House Bot level requested for a match (0 if none).
func BotLevel(matchID string) uint8 {
	v := botLevels.Get(matchID)
	if v == nil {
		return 0
	}
	return v.(uint8)
}

// BotLevelName returns Easy, Medium or Hard (empty for 0).
func BotLevelName(level uint8) string {
	switch level {
	case BotEasy:
		return "Easy"
	case BotMedium:
		return "Medium"
	case BotHard:
		return "Hard"
	}
	return ""
}

// WebBoardURL returns the Direct Play web client URL.
func WebBoardURL() string { return webBoardURL }

// ---------------------------------------------------------------------------
// Read API (non-crossing). Everything returned is a value copy, safe to give
// to any caller, and query-friendly via vm/qeval_json.

// GetMatch returns a value copy of a match. Mutating it never affects the arena.
func GetMatch(matchID string) ts.Match {
	m := *mustGet(matchID)
	return m
}

// GetView returns the snapshot a bot would see for the player to move.
func GetView(matchID string) ts.BoardView {
	return mustGet(matchID).View()
}

// LegalMoves returns the legal actions for the player to move.
func LegalMoves(matchID string) []ts.Move {
	return mustGet(matchID).LegalMoves()
}

// HasMatch reports whether a match with this ID exists (not pruned/cancelled).
func HasMatch(matchID string) bool { return matches.Has(matchID) }

// MatchCount returns how many matches are currently stored.
func MatchCount() int { return matches.Size() }

// CanPrune reports whether PruneMatch would currently succeed.
func CanPrune(matchID string) bool {
	v := matches.Get(matchID)
	if v == nil {
		return false
	}
	m := v.(*ts.Match)
	return m.IsFinished() && runtime.ChainHeight() > m.LastMoveHeight+PruneDelayBlocks
}

// CanClaimTimeout reports whether ClaimTimeout would currently succeed.
func CanClaimTimeout(matchID string) bool {
	v := matches.Get(matchID)
	if v == nil {
		return false
	}
	return v.(*ts.Match).TimedOut(runtime.ChainHeight())
}

// ModeName returns a human-readable play mode.
func ModeName(m ts.PlayMode) string {
	if m == ts.ModeCoachAgent {
		return "Coach + Agent"
	}
	return "Direct Session"
}

// StanceName returns a human-readable coach stance.
func StanceName(s ts.Stance) string {
	switch s {
	case ts.StanceAggressive:
		return "Aggressive"
	case ts.StanceDefensive:
		return "Defensive"
	}
	return "Balanced"
}
