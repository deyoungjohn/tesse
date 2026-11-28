package engine

const winScore = 100000

// Eval scores a position for player p with the house bot heuristic from the
// design: 30*(units) + 15*(Control Zone) + 5*(fortified units), each as a
// difference vs the opponent. Wins and losses dominate, sooner being better.
func Eval(s *State, p uint8, depthLeft int) int {
	if s.Winner != 0 {
		if s.Winner == p {
			return winScore + depthLeft
		}
		return -winScore - depthLeft
	}
	o := 3 - p
	v := 30*(s.Units(p)-s.Units(o)) + 15*(s.Control(p)-s.Control(o)) + 5*(s.Forts(p)-s.Forts(o))
	if s.ScoreTB {
		v += 10 * (s.Score[p] - s.Score[o])
	}
	return v
}

func alphaBeta(s *State, depth int, root uint8, alpha, beta int) int {
	if s.Winner != 0 || depth == 0 {
		return Eval(s, root, depth)
	}
	maxing := s.Turn == root
	for _, mv := range s.LegalMoves() {
		c := *s
		_ = c.Apply(mv)
		v := alphaBeta(&c, depth-1, root, alpha, beta)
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

// BestMove returns the best action for the player to move with a depth-limited
// alpha-beta search. Ties keep the earliest move in LegalMoves order, so the
// result is deterministic.
func BestMove(s *State, depth int) Move {
	moves := s.LegalMoves()
	best, bestScore := moves[0], -1<<30
	for _, mv := range moves {
		c := *s
		_ = c.Apply(mv)
		if v := alphaBeta(&c, depth-1, s.Turn, -1<<30, 1<<30); v > bestScore {
			best, bestScore = mv, v
		}
	}
	return best
}
