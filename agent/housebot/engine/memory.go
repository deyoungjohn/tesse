package engine

import (
	"encoding/json"
	"os"
	"strconv"
	"strings"
	"sync"
)

// LossMemory is the Hard bot's anti-exploit memory: for every game it lost,
// the positions it faced and the move it chose in each. When it meets one of
// those positions again it avoids that move (choosing among moves that score
// within Searcher.Margin of the best), so a line that beat it once stops
// working. It is safe for concurrent use and can persist to a JSON file.
type LossMemory struct {
	mu    sync.Mutex
	Moves map[string][]Move `json:"moves"` // position key -> moves that went on to lose
	path  string
}

// NewLossMemory loads path if it exists (an empty path keeps it in memory only).
func NewLossMemory(path string) (*LossMemory, error) {
	m := &LossMemory{Moves: map[string][]Move{}, path: path}
	if path == "" {
		return m, nil
	}
	b, err := os.ReadFile(path)
	if os.IsNotExist(err) {
		return m, nil
	}
	if err != nil {
		return nil, err
	}
	if err := json.Unmarshal(b, m); err != nil {
		return nil, err
	}
	if m.Moves == nil {
		m.Moves = map[string][]Move{}
	}
	return m, nil
}

// PositionKey identifies a position for the memory: grid, side to move, turn
// count, cooldowns and territory scores.
func PositionKey(s *State) string {
	var b strings.Builder
	for _, c := range s.Grid {
		b.WriteByte(byte('0' + c))
	}
	for _, n := range []int{int(s.Turn), s.TurnCount, s.FortCooldown[1], s.FortCooldown[2], s.Score[1], s.Score[2]} {
		b.WriteByte('.')
		b.WriteString(strconv.Itoa(n))
	}
	return b.String()
}

// Played is one decision the bot made: the position and the move.
type Played struct {
	Key  string
	Move Move
}

// RecordLoss remembers every decision of a lost game and saves the file.
func (m *LossMemory) RecordLoss(game []Played) error {
	m.mu.Lock()
	defer m.mu.Unlock()
	for _, p := range game {
		if !containsMove(m.Moves[p.Key], p.Move) {
			m.Moves[p.Key] = append(m.Moves[p.Key], p.Move)
		}
	}
	if m.path == "" {
		return nil
	}
	b, err := json.Marshal(m)
	if err != nil {
		return err
	}
	tmp := m.path + ".tmp"
	if err := os.WriteFile(tmp, b, 0o600); err != nil {
		return err
	}
	return os.Rename(tmp, m.path)
}

func (m *LossMemory) avoid(key string) []Move {
	m.mu.Lock()
	defer m.mu.Unlock()
	return append([]Move(nil), m.Moves[key]...)
}

// Size is the number of remembered positions.
func (m *LossMemory) Size() int {
	m.mu.Lock()
	defer m.mu.Unlock()
	return len(m.Moves)
}

func containsMove(ms []Move, mv Move) bool {
	for _, x := range ms {
		if x == mv {
			return true
		}
	}
	return false
}
