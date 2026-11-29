package engine

import "math/rand"

// EvalFunc scores a position for player p (positive is good for p).
type EvalFunc func(s *State, p uint8, depthLeft int) int

// Searcher is the configurable move chooser the house bot uses.
//
//   - Depth: alpha-beta search depth in plies.
//   - Eval: position evaluation (nil = Eval, the research baseline).
//   - Rand: when set, picks uniformly among the root moves that tie for the
//     best score, so rematches do not replay the same game. nil keeps the
//     deterministic "first best move" behavior of BestMove.
//   - Memory + Margin (Hard only): in positions where a chosen move later
//     lost, prefer the best other move scoring within Margin of the best.
type Searcher struct {
	Depth  int
	Eval   EvalFunc
	Rand   *rand.Rand
	Memory *LossMemory
	Margin int
}

func (x Searcher) eval() EvalFunc {
	if x.Eval == nil {
		return Eval
	}
	return x.Eval
}

func (x Searcher) alphaBeta(s *State, depth int, root uint8, alpha, beta int) int {
	if s.Winner != 0 || depth == 0 {
		return x.eval()(s, root, depth)
	}
	maxing := s.Turn == root
	for _, mv := range orderMoves(s, s.LegalMoves()) {
		c := *s
		_ = c.Apply(mv)
		v := x.alphaBeta(&c, depth-1, root, alpha, beta)
		if maxing {
			if v > alpha {
				alpha = v
			}
		} else if v < beta {
			beta = v
		}
		if alpha >= beta {
			break
		}
	}
	if maxing {
		return alpha
	}
	return beta
}

// Choose returns the move to play. Each root move is searched with a full
// window, so root scores are exact and ties are real ties.
func (x Searcher) Choose(s *State) Move {
	moves := s.LegalMoves()
	scores := make([]int, len(moves))
	top := -1 << 30
	for i, mv := range moves {
		c := *s
		_ = c.Apply(mv)
		scores[i] = x.alphaBeta(&c, x.Depth-1, s.Turn, -1<<30, 1<<30)
		if scores[i] > top {
			top = scores[i]
		}
	}
	// Anti-exploit: drop moves that lost from this exact position before,
	// as long as an alternative scores within Margin of the best.
	var avoid []Move
	if x.Memory != nil {
		avoid = x.Memory.avoid(PositionKey(s))
	}
	pick := func(skipAvoided bool) []Move {
		bestScore := -1 << 30
		var best []Move
		for i, mv := range moves {
			if skipAvoided && (containsMove(avoid, mv) || scores[i] < top-x.Margin) {
				continue
			}
			switch {
			case scores[i] > bestScore:
				best, bestScore = []Move{mv}, scores[i]
			case scores[i] == bestScore:
				best = append(best, mv)
			}
		}
		return best
	}
	best := pick(false)
	if len(avoid) > 0 {
		if alt := pick(true); len(alt) > 0 {
			best = alt
		}
	}
	if x.Rand != nil && len(best) > 1 {
		return best[x.Rand.Intn(len(best))]
	}
	return best[0]
}

// orderMoves puts captures and Control Zone moves first, which lets
// alpha-beta prune more (same result, faster search).
func orderMoves(s *State, moves []Move) []Move {
	var first, rest []Move
	for _, m := range moves {
		if !m.IsFortify && (s.Grid[Idx(m.ToX, m.ToY)].Owner() == 3-s.Turn || IsControlZone(m.ToX, m.ToY)) {
			first = append(first, m)
		} else {
			rest = append(rest, m)
		}
	}
	return append(first, rest...)
}

// remainingActions is how many more actions p will take before MaxTurns.
func remainingActions(s *State, p uint8) int {
	left := s.MaxTurns - s.TurnCount
	if left <= 0 {
		return 0
	}
	if s.Turn == p {
		return (left + 1) / 2
	}
	return left / 2
}

// hanging counts p's unfortified units the opponent could capture with its
// next step (an enemy unit orthogonally adjacent).
func hanging(s *State, p uint8) int {
	o := 3 - p
	n := 0
	for i, c := range s.Grid {
		if c != unitCell(p) {
			continue
		}
		x, y := i%Size, i/Size
		for _, d := range dirs {
			nx, ny := x+d[0], y+d[1]
			if InBounds(nx, ny) && s.Grid[Idx(nx, ny)].Owner() == o {
				n++
				break
			}
		}
	}
	return n
}

// HardWeights tunes EvalHard's extra terms (0 disables a term).
type HardWeights struct {
	Proj int // per projected territory point (what each side banks over its remaining actions at current holdings)
	Ctrl int // imminent control win (2+ center squares and more than the opponent, from turn 5)
	Hang int // per unit left capturable when the opponent is to move
}

// EvalWith builds an evaluation: the baseline terms plus HardWeights.
func EvalWith(w HardWeights) EvalFunc {
	return func(s *State, p uint8, depthLeft int) int {
		if s.Winner != 0 {
			return Eval(s, p, depthLeft)
		}
		o := 3 - p
		v := Eval(s, p, depthLeft)
		if w.Proj != 0 {
			v += w.Proj * (remainingActions(s, p)*s.Territory(p) - remainingActions(s, o)*s.Territory(o))
		}
		if w.Ctrl != 0 && s.TurnCount >= ControlWinMinTurn-1 {
			cp, co := s.Control(p), s.Control(o)
			if cp >= ControlWinMinTiles && cp > co {
				v += w.Ctrl
			}
			if co >= ControlWinMinTiles && co > cp {
				v -= w.Ctrl
			}
		}
		if w.Hang != 0 {
			if s.Turn == o {
				v -= w.Hang * hanging(s, p)
			} else {
				v += w.Hang * hanging(s, o)
			}
		}
		return v
	}
}

// EvalHard is the candidate Hard evaluation (see HardWeights).
var EvalHard = EvalWith(HardWeights{Proj: 10, Ctrl: 40, Hang: 12})
