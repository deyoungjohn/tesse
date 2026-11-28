package tesse

// Board geometry and rule constants.
const (
	BoardSize                   = 5
	DefaultMaxTurns             = 16
	DefaultTimeoutBlocks  int64 = 100
	ControlWinMinTurn           = 6 // center dominance is checked once TurnCount >= this
	ControlWinMinTiles          = 2
	FortCooldownTurns           = 2 // own turns; see ApplyFortify
	CenterTerritoryPoints       = 2 // the true center (2,2) banks 2; other Control Zone squares bank 1
	MinMaxTurns                 = 6
	MaxMaxTurns                 = 200
)

// Starting squares and the Control Zone (the center cross).
var (
	p1Start     = [3][2]int{{0, 1}, {0, 2}, {0, 3}}
	p2Start     = [3][2]int{{4, 1}, {4, 2}, {4, 3}}
	controlZone = [5][2]int{{2, 1}, {1, 2}, {2, 2}, {3, 2}, {2, 3}}
	dirs        = [4][2]int{{1, 0}, {-1, 0}, {0, 1}, {0, -1}}
)

// ---------------------------------------------------------------------------
// Pure helpers (no receiver): shared by *Match and BoardView.

// Idx returns the flat grid index of (x, y).
func Idx(x, y int) int { return y*BoardSize + x }

// InBounds reports whether (x, y) is on the board.
func InBounds(x, y int) bool { return x >= 0 && x < BoardSize && y >= 0 && y < BoardSize }

// IsControlZone reports whether (x, y) is one of the 5 center-cross squares.
func IsControlZone(x, y int) bool {
	for _, c := range controlZone {
		if c[0] == x && c[1] == y {
			return true
		}
	}
	return false
}

func abs(a int) int {
	if a < 0 {
		return -a
	}
	return a
}

func unitCell(p uint8) Cell {
	if p == 1 {
		return CellP1Unit
	}
	return CellP2Unit
}

func fortCell(p uint8) Cell {
	if p == 1 {
		return CellP1Fort
	}
	return CellP2Fort
}

// Owner returns 1 or 2 for a cell holding that player's unit (fortified or
// not), and 0 otherwise.
func (c Cell) Owner() uint8 {
	switch c {
	case CellP1Unit, CellP1Fort:
		return 1
	case CellP2Unit, CellP2Fort:
		return 2
	}
	return 0
}

// IsFort reports whether the cell holds a fortified unit.
func (c Cell) IsFort() bool { return c == CellP1Fort || c == CellP2Fort }

func countUnits(g [25]Cell, p uint8) int {
	n := 0
	for _, c := range g {
		if c.Owner() == p {
			n++
		}
	}
	return n
}

// territoryPoints is what player p banks after an action: 1 per Control Zone
// square held, except the true center (2,2), which is worth
// CenterTerritoryPoints.
func territoryPoints(g [25]Cell, p uint8) int {
	n := 0
	for _, c := range controlZone {
		if g[Idx(c[0], c[1])].Owner() == p {
			if c[0] == 2 && c[1] == 2 {
				n += CenterTerritoryPoints
			} else {
				n++
			}
		}
	}
	return n
}

func countControl(g [25]Cell, p uint8) int {
	n := 0
	for _, c := range controlZone {
		if g[Idx(c[0], c[1])].Owner() == p {
			n++
		}
	}
	return n
}

// flankBreak reports whether player p has a unit OTHER than the mover at
// (fx, fy) orthogonally adjacent to the target square (tx, ty).
func flankBreak(g [25]Cell, p uint8, tx, ty, fx, fy int) bool {
	for _, d := range dirs {
		nx, ny := tx+d[0], ty+d[1]
		if !InBounds(nx, ny) || (nx == fx && ny == fy) {
			continue
		}
		if g[Idx(nx, ny)].Owner() == p {
			return true
		}
	}
	return false
}

// stepAllowed reports whether player p may step from (fx, fy) to (tx, ty).
// The source must already hold one of p's units, and the step must be one
// orthogonal square.
func stepAllowed(g [25]Cell, p uint8, fx, fy, tx, ty int) bool {
	if !InBounds(tx, ty) {
		return false
	}
	dst := g[Idx(tx, ty)]
	if dst == CellBlocked || dst.Owner() == p {
		return false
	}
	if dst.IsFort() && !flankBreak(g, p, tx, ty, fx, fy) {
		return false
	}
	return true
}

// legalMoves enumerates every legal action for player p: unit steps first
// (in grid order, then direction order), then Fortify actions (only when the
// cooldown is 0, and only for unfortified units).
func legalMoves(g [25]Cell, p uint8, fortCooldown int) []Move {
	var out []Move
	for i := 0; i < 25; i++ {
		if g[i].Owner() != p {
			continue
		}
		x, y := i%BoardSize, i/BoardSize
		for _, d := range dirs {
			nx, ny := x+d[0], y+d[1]
			if stepAllowed(g, p, x, y, nx, ny) {
				out = append(out, Move{FromX: x, FromY: y, ToX: nx, ToY: ny})
			}
		}
	}
	if fortCooldown == 0 {
		for i := 0; i < 25; i++ {
			if g[i] == unitCell(p) {
				x, y := i%BoardSize, i/BoardSize
				out = append(out, Move{FromX: x, FromY: y, ToX: x, ToY: y, IsFortify: true})
			}
		}
	}
	return out
}

// ---------------------------------------------------------------------------
// Construction.

// DefaultConfig returns the standard Tesse configuration. Each call returns a
// fresh Obstacles slice, so callers may modify it.
func DefaultConfig() GameConfig {
	return GameConfig{
		Obstacles:     [][2]int{{2, 0}, {2, 4}},
		MaxTurns:      DefaultMaxTurns,
		TimeoutBlocks: DefaultTimeoutBlocks,
	}
}

func validateConfig(cfg GameConfig) {
	if cfg.MaxTurns < MinMaxTurns || cfg.MaxTurns > MaxMaxTurns {
		panic("invalid MaxTurns")
	}
	if cfg.TimeoutBlocks < 1 {
		panic("invalid TimeoutBlocks")
	}
	for i, o := range cfg.Obstacles {
		if !InBounds(o[0], o[1]) {
			panic("obstacle out of bounds")
		}
		if IsControlZone(o[0], o[1]) {
			panic("obstacle on control zone")
		}
		for _, s := range p1Start {
			if s == o {
				panic("obstacle on starting square")
			}
		}
		for _, s := range p2Start {
			if s == o {
				panic("obstacle on starting square")
			}
		}
		for j := 0; j < i; j++ {
			if cfg.Obstacles[j] == o {
				panic("duplicate obstacle")
			}
		}
	}
}

func validMode(m PlayMode) bool { return m <= ModeCoachAgent }
func validStance(s Stance) bool { return s <= StanceDefensive }
func isZero(a address) bool     { return a == address("") }
func assertValidAddr(a address) {
	if !a.IsValid() {
		panic("invalid address")
	}
}

// NewMatch creates a match waiting for Player 2. p1Delegate may be the zero
// address (no delegate). currentHeight starts the clock.
func NewMatch(id string, p1, p1Delegate address, p1Mode PlayMode, p1Stance Stance, cfg GameConfig, currentHeight int64) *Match {
	if id == "" {
		panic("empty match id")
	}
	assertValidAddr(p1)
	if !isZero(p1Delegate) {
		assertValidAddr(p1Delegate)
		if p1Delegate == p1 {
			panic("delegate must differ from player")
		}
	}
	if !validMode(p1Mode) {
		panic("invalid mode")
	}
	if !validStance(p1Stance) {
		panic("invalid stance")
	}
	validateConfig(cfg)

	m := &Match{
		ID:              id,
		Player1:         p1,
		Player1Delegate: p1Delegate,
		Player1Mode:     p1Mode,
		Player1Stance:   p1Stance,
		Turn:            1,
		MaxTurns:        cfg.MaxTurns,
		TimeoutBlocks:   cfg.TimeoutBlocks,
		LastMoveHeight:  currentHeight,
	}
	for _, o := range cfg.Obstacles {
		m.Grid[Idx(o[0], o[1])] = CellBlocked
	}
	for _, s := range p1Start {
		m.Grid[Idx(s[0], s[1])] = CellP1Unit
	}
	for _, s := range p2Start {
		m.Grid[Idx(s[0], s[1])] = CellP2Unit
	}
	return m
}

// Join seats Player 2 and starts the match clock. p2Delegate may be zero.
func (m *Match) Join(p2, p2Delegate address, p2Mode PlayMode, p2Stance Stance, currentHeight int64) {
	if m.IsFinished() {
		panic("match is over")
	}
	if !isZero(m.Player2) {
		panic("match already joined")
	}
	assertValidAddr(p2)
	if p2 == m.Player1 {
		panic("cannot join own match")
	}
	if p2 == m.Player1Delegate {
		panic("player 1 delegate cannot join as player 2")
	}
	if !isZero(p2Delegate) {
		assertValidAddr(p2Delegate)
		if p2Delegate == p2 {
			panic("delegate must differ from player")
		}
		if p2Delegate == m.Player1 || p2Delegate == m.Player1Delegate {
			panic("delegate already belongs to player 1")
		}
	}
	if !validMode(p2Mode) {
		panic("invalid mode")
	}
	if !validStance(p2Stance) {
		panic("invalid stance")
	}
	m.Player2 = p2
	m.Player2Delegate = p2Delegate
	m.Player2Mode = p2Mode
	m.Player2Stance = p2Stance
	m.LastMoveHeight = currentHeight
}

// SwapSeats exchanges the two players' seats (address, delegate, mode and
// stance) after Player 2 has joined and before anyone has acted, so a realm
// can honor a side choice or a coin flip. The board stays the same: Player 1
// still starts on the left and moves first.
func (m *Match) SwapSeats() {
	if isZero(m.Player2) {
		panic("match has not started")
	}
	if m.IsFinished() || m.TurnCount != 0 {
		panic("seats can only be swapped before the first action")
	}
	m.Player1, m.Player2 = m.Player2, m.Player1
	m.Player1Delegate, m.Player2Delegate = m.Player2Delegate, m.Player1Delegate
	m.Player1Mode, m.Player2Mode = m.Player2Mode, m.Player1Mode
	m.Player1Stance, m.Player2Stance = m.Player2Stance, m.Player1Stance
}

// ---------------------------------------------------------------------------
// Turn actions. Every check runs before any mutation, and every violation
// panics, so a failed action never leaves partial state.

func (m *Match) assertCanAct(playerNum uint8) {
	if isZero(m.Player2) {
		panic("match has not started")
	}
	if m.IsFinished() {
		panic("match is over")
	}
	if playerNum != m.Turn {
		panic("not your turn")
	}
}

// ApplyMove steps one of playerNum's units one orthogonal square. Moving onto
// an unfortified enemy captures it. Moving onto a fortified enemy is only
// legal with a Flank Break: another friendly unit (not the mover) already
// orthogonally adjacent to the target.
func (m *Match) ApplyMove(playerNum uint8, fromX, fromY, toX, toY int, currentHeight int64) {
	m.assertCanAct(playerNum)
	if !InBounds(fromX, fromY) || !InBounds(toX, toY) {
		panic("out of bounds")
	}
	if abs(toX-fromX)+abs(toY-fromY) != 1 {
		panic("must move exactly one orthogonal square")
	}
	if m.Grid[Idx(fromX, fromY)].Owner() != playerNum {
		panic("no friendly unit at source")
	}
	dst := m.Grid[Idx(toX, toY)]
	if dst == CellBlocked {
		panic("destination is blocked")
	}
	if dst.Owner() == playerNum {
		panic("destination occupied by friendly unit")
	}
	if dst.IsFort() && !flankBreak(m.Grid, playerNum, toX, toY, fromX, fromY) {
		panic("target is fortified")
	}

	// Shielded Step: a fortified unit that steps keeps its shield in the new
	// square (even when the step captures) until the start of its owner's
	// next turn. Any other action ends the owner's shield.
	shielded := m.Grid[Idx(fromX, fromY)].IsFort()
	m.Grid[Idx(fromX, fromY)] = CellEmpty
	if shielded {
		m.Grid[Idx(toX, toY)] = fortCell(playerNum)
	} else {
		m.Grid[Idx(toX, toY)] = unitCell(playerNum) // a capture overwrites the enemy
		m.dropShield(playerNum)
	}
	m.endAction(currentHeight)
}

// dropShield ends player p's fortification (used when p acts without
// stepping its fortified unit).
func (m *Match) dropShield(p uint8) {
	for i, c := range m.Grid {
		if c == fortCell(p) {
			m.Grid[i] = unitCell(p)
		}
	}
}

// ApplyFortify fortifies one of playerNum's units. The shield lasts through
// the opponent's reply and through the player's next turn IF that turn steps
// the fortified unit (Shielded Step: it carries the shield into its new
// square for one more reply); any other action on that turn ends it. Fortify
// has a cooldown of FortCooldownTurns of the player's own turns: after
// fortifying on turn t it is illegal on t+1 and legal again on t+2, when any
// remaining shield is gone.
func (m *Match) ApplyFortify(playerNum uint8, x, y int, currentHeight int64) {
	m.assertCanAct(playerNum)
	if !InBounds(x, y) {
		panic("out of bounds")
	}
	if m.fortCooldown(playerNum) > 0 {
		panic("fortify on cooldown")
	}
	if m.Grid[Idx(x, y)] != unitCell(playerNum) {
		panic("no unfortified friendly unit at target")
	}

	m.Grid[Idx(x, y)] = fortCell(playerNum)
	m.setFortCooldown(playerNum, FortCooldownTurns)
	m.endAction(currentHeight)
}

// TimedOut reports whether the player to move has exceeded TimeoutBlocks.
func (m *Match) TimedOut(currentHeight int64) bool {
	return !isZero(m.Player2) && !m.IsFinished() && currentHeight > m.LastMoveHeight+m.TimeoutBlocks
}

// ApplyTimeout awards the win to the waiting player (the one NOT to move).
func (m *Match) ApplyTimeout(currentHeight int64) {
	if !m.TimedOut(currentHeight) {
		panic("timeout not reached")
	}
	m.finish(3-m.Turn, "timeout")
	m.LastMoveHeight = currentHeight
}

// endAction advances the turn and evaluates the win conditions, in order:
// elimination (mover wins), then the mover banks territory (its current
// Control Zone count), then (for the player whose turn starts) center
// dominance, then the MaxTurns tiebreak, then stalemate.
func (m *Match) endAction(currentHeight int64) {
	m.TurnCount++
	m.LastMoveHeight = currentHeight
	mover := m.Turn
	next := 3 - mover

	if countUnits(m.Grid, next) == 0 {
		m.finish(mover, "elimination")
		return
	}
	m.addScore(mover, territoryPoints(m.Grid, mover))

	m.Turn = next
	m.beginTurn(next)

	if m.TurnCount >= ControlWinMinTurn {
		mine, theirs := countControl(m.Grid, next), countControl(m.Grid, mover)
		if mine >= ControlWinMinTiles && mine > theirs {
			m.finish(next, "control")
			return
		}
	}
	if m.TurnCount >= m.MaxTurns {
		m.finish(m.tiebreakWinner(), "tiebreak")
		return
	}
	if len(legalMoves(m.Grid, next, m.fortCooldown(next))) == 0 {
		m.finish(mover, "stalemate")
	}
}

// beginTurn clears p's fortifications and ticks down p's Fortify cooldown.
// beginTurn ticks p's Fortify cooldown. While the cooldown is still running
// (the turn right after Fortify) p's shield stays up so the unit can make a
// Shielded Step; once the cooldown reaches 0 any shield of p is gone.
func (m *Match) beginTurn(p uint8) {
	if cd := m.fortCooldown(p); cd > 0 {
		m.setFortCooldown(p, cd-1)
	}
	if m.fortCooldown(p) == 0 {
		m.dropShield(p)
	}
}

// tiebreakWinner: more banked territory, then more Control Zone squares now,
// then more units, else Player 2. Territory rewards holding the center over
// the whole match rather than grabbing it on the last move; self-play
// research showed the plain control/units tiebreak favored Player 2 more and
// more as skill grew.
func (m *Match) tiebreakWinner() uint8 {
	if m.P1Score != m.P2Score {
		if m.P1Score > m.P2Score {
			return 1
		}
		return 2
	}
	c1, c2 := countControl(m.Grid, 1), countControl(m.Grid, 2)
	if c1 != c2 {
		if c1 > c2 {
			return 1
		}
		return 2
	}
	u1, u2 := countUnits(m.Grid, 1), countUnits(m.Grid, 2)
	if u1 > u2 {
		return 1
	}
	return 2
}

func (m *Match) finish(p uint8, reason string) {
	m.Winner = m.PlayerAddress(p)
	m.WinReason = reason
}

func (m *Match) addScore(p uint8, n int) {
	if p == 1 {
		m.P1Score += n
	} else {
		m.P2Score += n
	}
}

func (m *Match) fortCooldown(p uint8) int {
	if p == 1 {
		return m.P1FortCooldown
	}
	return m.P2FortCooldown
}

func (m *Match) setFortCooldown(p uint8, v int) {
	if p == 1 {
		m.P1FortCooldown = v
	} else {
		m.P2FortCooldown = v
	}
}

// ---------------------------------------------------------------------------
// Read-only accessors.

// LegalMoves returns every legal action for the player to move, or nil when
// the match has not started or is over.
func (m *Match) LegalMoves() []Move {
	if isZero(m.Player2) || m.IsFinished() {
		return nil
	}
	return legalMoves(m.Grid, m.Turn, m.fortCooldown(m.Turn))
}

// View returns a value-copy snapshot for the player to move.
func (m *Match) View() BoardView {
	return BoardView{
		Grid:           m.Grid,
		Turn:           m.Turn,
		TurnCount:      m.TurnCount,
		MaxTurns:       m.MaxTurns,
		MyFortCooldown: m.fortCooldown(m.Turn),
		MyStance:       m.PlayerStance(m.Turn),
		MyScore:        m.Score(m.Turn),
		OppScore:       m.Score(3 - m.Turn),
	}
}

// LegalMoves computes the legal actions from a snapshot. Same logic as
// (*Match).LegalMoves, so bots never disagree with the rules engine.
func (v BoardView) LegalMoves() []Move {
	return legalMoves(v.Grid, v.Turn, v.MyFortCooldown)
}

// IsFinished reports whether the match has a winner.
func (m *Match) IsFinished() bool { return !isZero(m.Winner) }

// IsOpen reports whether the match is still waiting for Player 2.
func (m *Match) IsOpen() bool { return isZero(m.Player2) && !m.IsFinished() }

// WinnerNum returns 1 or 2 for the winner, or 0 while active.
func (m *Match) WinnerNum() uint8 {
	if !m.IsFinished() {
		return 0
	}
	if m.Winner == m.Player1 {
		return 1
	}
	return 2
}

// PlayerAddress returns the primary address of player 1 or 2.
func (m *Match) PlayerAddress(p uint8) address {
	if p == 1 {
		return m.Player1
	}
	return m.Player2
}

// PlayerDelegate returns the delegate address of player 1 or 2 (may be zero).
func (m *Match) PlayerDelegate(p uint8) address {
	if p == 1 {
		return m.Player1Delegate
	}
	return m.Player2Delegate
}

// PlayerMode returns player 1's or 2's declared play mode.
func (m *Match) PlayerMode(p uint8) PlayMode {
	if p == 1 {
		return m.Player1Mode
	}
	return m.Player2Mode
}

// PlayerStance returns player 1's or 2's current coach stance.
func (m *Match) PlayerStance(p uint8) Stance {
	if p == 1 {
		return m.Player1Stance
	}
	return m.Player2Stance
}

// SetStance updates a player's coach stance. Authorization (primary player
// only) is the calling realm's job.
func (m *Match) SetStance(p uint8, s Stance) {
	if p != 1 && p != 2 {
		panic("invalid player")
	}
	if !validStance(s) {
		panic("invalid stance")
	}
	if m.IsFinished() {
		panic("match is over")
	}
	if p == 1 {
		m.Player1Stance = s
	} else {
		m.Player2Stance = s
	}
}

// PlayerNumFor returns 1 or 2 when addr is that player's primary address or
// delegate, and 0 otherwise.
func (m *Match) PlayerNumFor(addr address) uint8 {
	if isZero(addr) {
		return 0
	}
	if addr == m.Player1 || addr == m.Player1Delegate {
		return 1
	}
	if !isZero(m.Player2) && (addr == m.Player2 || addr == m.Player2Delegate) {
		return 2
	}
	return 0
}

// UnitCount returns how many units player p has left.
func (m *Match) UnitCount(p uint8) int { return countUnits(m.Grid, p) }

// ControlCount returns how many Control Zone squares player p occupies.
func (m *Match) ControlCount(p uint8) int { return countControl(m.Grid, p) }

// Score returns player p's banked territory points.
func (m *Match) Score(p uint8) int {
	if p == 1 {
		return m.P1Score
	}
	return m.P2Score
}

// FortCooldown returns player p's remaining Fortify cooldown.
func (m *Match) FortCooldown(p uint8) int { return m.fortCooldown(p) }
