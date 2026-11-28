// Package tesse is the pure, deterministic rules engine for Tesse, a 5×5
// tactical territory duel.
//
// It holds no state of its own. A realm allocates a *Match (via NewMatch) in
// its own storage and drives it through pointer-receiver methods. Because the
// methods are declared in /p/, they always mutate the realm that owns the
// Match.
//
// Security note for importers: Borrow Rule #2 means ANY realm holding a
// pointer to your *Match can call its mutators, and the writes land in your
// storage. Never return *Match, or a pointer into one, from your realm. Hand
// out View() (a BoardView value copy) instead.
package tesse

// Cell is the content of one board square.
type Cell uint8

const (
	CellEmpty Cell = iota
	CellBlocked
	CellP1Unit
	CellP2Unit
	CellP1Fort
	CellP2Fort
)

// PlayMode is how a player submits turns. It is declared by the player and
// used for leaderboard classification (Direct = human, Coach = agent).
type PlayMode uint8

const (
	ModeDirectSession PlayMode = iota // Mode A: 1-signature browser session / delegate key
	ModeCoachAgent                    // Mode B: 1-signature coach setup; an AI agent plays turns
)

// Stance is a Coach Mode player's instruction to their agent.
type Stance uint8

const (
	StanceBalanced Stance = iota
	StanceAggressive
	StanceDefensive
)

// Move is either a unit step (IsFortify == false) from (FromX, FromY) to
// (ToX, ToY), or a Fortify of the unit at (FromX, FromY), in which case
// ToX/ToY equal FromX/FromY.
type Move struct {
	FromX     int
	FromY     int
	ToX       int
	ToY       int
	IsFortify bool
}

// BoardView is an immutable value-copy snapshot of a match from the point of
// view of the player to move. It is what gets handed to Bot strategies: since
// it is a value, nothing a bot does to it can reach the stored Match.
type BoardView struct {
	Grid           [25]Cell
	Turn           uint8 // player to move: 1 or 2
	TurnCount      int
	MaxTurns       int
	MyFortCooldown int
	MyStance       Stance
	MyScore        int // territory points banked so far (see rules.gno)
	OppScore       int
}

// Bot is an optional pure strategy interface for realms that want an
// on-chain opponent (see r/nym-tesse001/tesse_blitz/v0).
type Bot interface {
	ChooseMove(view BoardView) Move
}

// GameConfig parameterizes a match. Obstacles must be inside the board and
// must not sit on a starting square or a Control Zone square.
type GameConfig struct {
	Obstacles     [][2]int // default: (2,0), (2,4)
	MaxTurns      int      // default: 16 (plies, i.e. actions by either player)
	TimeoutBlocks int64    // default: 100
}

// Match is the full state of one game. Turn and TurnCount follow the rules
// in rules.gno; Winner is the zero address while the match is active.
type Match struct {
	ID              string
	Player1         address
	Player2         address
	Player1Delegate address
	Player2Delegate address
	Player1Mode     PlayMode
	Player2Mode     PlayMode
	Player1Stance   Stance
	Player2Stance   Stance
	Turn            uint8 // 1 or 2
	TurnCount       int   // plies played so far
	MaxTurns        int
	P1FortCooldown  int
	P2FortCooldown  int
	P1Score         int // territory: after each action the mover banks its Control Zone count
	P2Score         int
	LastMoveHeight  int64
	TimeoutBlocks   int64
	Grid            [25]Cell
	Winner          address // zero while active
	WinReason       string  // "elimination", "control", "tiebreak", "timeout", "stalemate"
}
