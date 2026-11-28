// Package engine is a native-Go mirror of the Tesse rules in
// gno.land/p/nym-tesse001/tesse/v0, for fast search (house bot, balance
// simulation). The on-chain Gno package is authoritative; this mirror is held
// to it by parity vectors generated from the Gno engine (testdata/).
package engine

import "errors"

type Cell uint8

const (
	Empty Cell = iota
	Blocked
	P1Unit
	P2Unit
	P1Fort
	P2Fort
)

const (
	Size               = 5
	ControlWinMinTurn  = 6
	ControlWinMinTiles = 2
	FortCooldownTurns  = 2
	CenterTerritory    = 2 // (2,2) banks 2 territory; other Control Zone squares bank 1
)

// Move is a unit step, or a Fortify of (FromX, FromY) when IsFortify is set.
type Move struct {
	FromX, FromY, ToX, ToY int
	IsFortify              bool
}

type Config struct {
	Obstacles [][2]int
	MaxTurns  int
	TieWinner uint8 // who wins a full tie at MaxTurns (0 means the default, Player 2)

	// Experimental (balance research only; false = on-chain rules).
	MoverControlWin bool // the mover wins immediately on reaching control dominance
}

func DefaultConfig() Config { return Config{Obstacles: [][2]int{{2, 0}, {2, 4}}, MaxTurns: 16} }
func BlitzConfig() Config {
	return Config{Obstacles: [][2]int{{1, 1}, {3, 1}, {1, 3}, {3, 3}}, MaxTurns: 10}
}

// State is a full game position. It is a plain value: copy it freely.
type State struct {
	Grid         [25]Cell
	Turn         uint8 // 1 or 2
	TurnCount    int
	MaxTurns     int
	TieWinner    uint8
	MoverWin     bool   // experimental (see Config)
	Score        [3]int // banked territory, indexed by player (the first tiebreak)
	FortCooldown [3]int // indexed by player 1, 2
	Winner       uint8  // 0 while active
	WinReason    string
}

var (
	p1Start     = [3][2]int{{0, 1}, {0, 2}, {0, 3}}
	p2Start     = [3][2]int{{4, 1}, {4, 2}, {4, 3}}
	controlZone = [5][2]int{{2, 1}, {1, 2}, {2, 2}, {3, 2}, {2, 3}}
	dirs        = [4][2]int{{1, 0}, {-1, 0}, {0, 1}, {0, -1}}
)

func Idx(x, y int) int       { return y*Size + x }
func InBounds(x, y int) bool { return x >= 0 && x < Size && y >= 0 && y < Size }
func IsControlZone(x, y int) bool {
	for _, c := range controlZone {
		if c[0] == x && c[1] == y {
			return true
		}
	}
	return false
}

func (c Cell) Owner() uint8 {
	switch c {
	case P1Unit, P1Fort:
		return 1
	case P2Unit, P2Fort:
		return 2
	}
	return 0
}
func (c Cell) IsFort() bool { return c == P1Fort || c == P2Fort }

func unitCell(p uint8) Cell {
	if p == 1 {
		return P1Unit
	}
	return P2Unit
}
func fortCell(p uint8) Cell {
	if p == 1 {
		return P1Fort
	}
	return P2Fort
}

// New returns the starting position (Player 2 already seated).
func New(cfg Config) State {
	s := State{Turn: 1, MaxTurns: cfg.MaxTurns, TieWinner: cfg.TieWinner}
	s.MoverWin = cfg.MoverControlWin
	for _, o := range cfg.Obstacles {
		s.Grid[Idx(o[0], o[1])] = Blocked
	}
	for _, p := range p1Start {
		s.Grid[Idx(p[0], p[1])] = P1Unit
	}
	for _, p := range p2Start {
		s.Grid[Idx(p[0], p[1])] = P2Unit
	}
	return s
}

func (s *State) Units(p uint8) int {
	n := 0
	for _, c := range s.Grid {
		if c.Owner() == p {
			n++
		}
	}
	return n
}

func (s *State) Control(p uint8) int {
	n := 0
	for _, c := range controlZone {
		if s.Grid[Idx(c[0], c[1])].Owner() == p {
			n++
		}
	}
	return n
}

// Territory is what p banks after an action (center counts CenterTerritory).
func (s *State) Territory(p uint8) int {
	n := 0
	for _, c := range controlZone {
		if s.Grid[Idx(c[0], c[1])].Owner() == p {
			if c[0] == 2 && c[1] == 2 {
				n += CenterTerritory
			} else {
				n++
			}
		}
	}
	return n
}

func (s *State) dropShield(p uint8) {
	for i, c := range s.Grid {
		if c == fortCell(p) {
			s.Grid[i] = unitCell(p)
		}
	}
}

func (s *State) Forts(p uint8) int {
	n := 0
	for _, c := range s.Grid {
		if c == fortCell(p) {
			n++
		}
	}
	return n
}

func flankBreak(g *[25]Cell, p uint8, tx, ty, fx, fy int) bool {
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

func stepAllowed(g *[25]Cell, p uint8, fx, fy, tx, ty int) bool {
	if !InBounds(tx, ty) {
		return false
	}
	dst := g[Idx(tx, ty)]
	if dst == Blocked || dst.Owner() == p {
		return false
	}
	return !dst.IsFort() || flankBreak(g, p, tx, ty, fx, fy)
}

func legal(g *[25]Cell, p uint8, cd int, out []Move) []Move {
	for i := 0; i < 25; i++ {
		if g[i].Owner() != p {
			continue
		}
		x, y := i%Size, i/Size
		for _, d := range dirs {
			nx, ny := x+d[0], y+d[1]
			if stepAllowed(g, p, x, y, nx, ny) {
				out = append(out, Move{FromX: x, FromY: y, ToX: nx, ToY: ny})
			}
		}
	}
	if cd == 0 {
		for i := 0; i < 25; i++ {
			if g[i] == unitCell(p) {
				x, y := i%Size, i/Size
				out = append(out, Move{FromX: x, FromY: y, ToX: x, ToY: y, IsFortify: true})
			}
		}
	}
	return out
}

// LegalMoves lists the legal actions for the player to move, in the same
// order as the Gno engine (unit steps in grid/direction order, then Fortify).
func (s *State) LegalMoves() []Move {
	if s.Winner != 0 {
		return nil
	}
	return legal(&s.Grid, s.Turn, s.FortCooldown[s.Turn], make([]Move, 0, 16))
}

func abs(a int) int {
	if a < 0 {
		return -a
	}
	return a
}

var ErrIllegal = errors.New("illegal move")

// Apply plays mv for the player to move, or returns ErrIllegal unchanged.
func (s *State) Apply(mv Move) error {
	if s.Winner != 0 {
		return ErrIllegal
	}
	p := s.Turn
	if mv.IsFortify {
		if !InBounds(mv.FromX, mv.FromY) || s.FortCooldown[p] > 0 || s.Grid[Idx(mv.FromX, mv.FromY)] != unitCell(p) {
			return ErrIllegal
		}
		s.Grid[Idx(mv.FromX, mv.FromY)] = fortCell(p)
		s.FortCooldown[p] = FortCooldownTurns
	} else {
		if !InBounds(mv.FromX, mv.FromY) || !InBounds(mv.ToX, mv.ToY) ||
			abs(mv.ToX-mv.FromX)+abs(mv.ToY-mv.FromY) != 1 ||
			s.Grid[Idx(mv.FromX, mv.FromY)].Owner() != p ||
			!stepAllowed(&s.Grid, p, mv.FromX, mv.FromY, mv.ToX, mv.ToY) {
			return ErrIllegal
		}
		shielded := s.Grid[Idx(mv.FromX, mv.FromY)].IsFort() // Shielded Step
		s.Grid[Idx(mv.FromX, mv.FromY)] = Empty
		if shielded {
			s.Grid[Idx(mv.ToX, mv.ToY)] = fortCell(p)
		} else {
			s.Grid[Idx(mv.ToX, mv.ToY)] = unitCell(p)
			s.dropShield(p)
		}
	}
	s.endAction()
	return nil
}

func (s *State) endAction() {
	s.TurnCount++
	mover := s.Turn
	next := 3 - mover
	if s.Units(next) == 0 {
		s.Winner, s.WinReason = mover, "elimination"
		return
	}
	s.Score[mover] += s.Territory(mover) // territory: bank Control Zone points
	if s.MoverWin && s.TurnCount >= ControlWinMinTurn {
		mine, theirs := s.Control(mover), s.Control(next)
		if mine >= ControlWinMinTiles && mine > theirs {
			s.Winner, s.WinReason = mover, "control"
			return
		}
	}
	s.Turn = next
	if s.FortCooldown[next] > 0 { // beginTurn(next)
		s.FortCooldown[next]--
	}
	if s.FortCooldown[next] == 0 {
		s.dropShield(next)
	}
	if s.TurnCount >= ControlWinMinTurn {
		mine, theirs := s.Control(next), s.Control(mover)
		if mine >= ControlWinMinTiles && mine > theirs {
			s.Winner, s.WinReason = next, "control"
			return
		}
	}
	if s.TurnCount >= s.MaxTurns {
		s.Winner, s.WinReason = s.tiebreak(), "tiebreak"
		return
	}
	var buf [16]Move
	if len(legal(&s.Grid, next, s.FortCooldown[next], buf[:0])) == 0 {
		s.Winner, s.WinReason = mover, "stalemate"
	}
}

func (s *State) tiebreak() uint8 {
	if s.Score[1] != s.Score[2] {
		if s.Score[1] > s.Score[2] {
			return 1
		}
		return 2
	}
	c1, c2 := s.Control(1), s.Control(2)
	if c1 != c2 {
		if c1 > c2 {
			return 1
		}
		return 2
	}
	u1, u2 := s.Units(1), s.Units(2)
	if u1 != u2 {
		if u1 > u2 {
			return 1
		}
		return 2
	}
	if s.TieWinner == 1 {
		return 1
	}
	return 2
}
