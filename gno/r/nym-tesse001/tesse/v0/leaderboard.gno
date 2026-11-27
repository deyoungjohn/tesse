package tesse

import (
	"gno.land/p/nt/avl/v0"
	ts "gno.land/p/nym-tesse001/tesse/v0"
)

// Ladder classifies a match by the two players' declared play modes.
// Direct Play counts as human, Coach Mode as agent.
type Ladder uint8

const (
	LadderHumanVsAgent Ladder = iota // one Direct player vs one Coach player (headline)
	LadderHumanVsHuman               // both Direct
	LadderAgentVsAgent               // both Coach
)

// PlayerStats is one primary address's record. HvA fields count matches the
// player played as the human side; AvH fields count matches they played as
// the agent (Coach) side against a human.
type PlayerStats struct {
	Address      address
	HvAWins      int // headline ladder: human beats agent
	HvALosses    int
	AvHWins      int // as coach/agent vs a human
	AvHLosses    int
	HvHWins      int
	HvHLosses    int
	AvAWins      int
	AvALosses    int
	TotalMatches int
}

// Counters are arena-wide totals shown on the home page.
type Counters struct {
	Created     int
	Started     int
	Finished    int
	Cancelled   int
	Pruned      int
	HvAStarted  int
	HvHStarted  int
	AvAStarted  int
	HvAFinished int
	HumanWins   int // HvA matches won by the human (Direct) side
	AgentWins   int // HvA matches won by the agent (Coach) side
}

var (
	leaderboard avl.Tree // address -> *PlayerStats (primary addresses only)
	// uniqueHumans counts distinct primary wallets that created or joined a
	// match. Primaries must sign a direct MsgCall (IsUserCall), so this tracks
	// real accounts, not delegate or agent keys.
	uniqueHumans avl.Tree // address -> true
	counters     Counters
)

// LadderOf classifies a match.
func LadderOf(m ts.Match) Ladder { return ladderOf(&m) }

func ladderOf(m *ts.Match) Ladder {
	d1 := m.Player1Mode == ts.ModeDirectSession
	d2 := m.Player2Mode == ts.ModeDirectSession
	switch {
	case d1 && d2:
		return LadderHumanVsHuman
	case !d1 && !d2:
		return LadderAgentVsAgent
	}
	return LadderHumanVsAgent
}

func notePlayer(a address) {
	if !uniqueHumans.Has(a.String()) {
		uniqueHumans.Set(a.String(), true)
	}
}

func noteStarted(m *ts.Match) {
	counters.Started++
	switch ladderOf(m) {
	case LadderHumanVsAgent:
		counters.HvAStarted++
	case LadderHumanVsHuman:
		counters.HvHStarted++
	default:
		counters.AvAStarted++
	}
}

func statsFor(a address) *PlayerStats {
	v := leaderboard.Get(a.String())
	if v != nil {
		return v.(*PlayerStats)
	}
	s := &PlayerStats{Address: a}
	leaderboard.Set(a.String(), s)
	return s
}

// recordResult credits both PRIMARY players (never delegates) on the ladder
// the match belongs to.
func recordResult(m *ts.Match) {
	counters.Finished++
	ladder := ladderOf(m)
	w := m.WinnerNum()
	if ladder == LadderHumanVsAgent {
		counters.HvAFinished++
		if m.PlayerMode(w) == ts.ModeDirectSession {
			counters.HumanWins++
		} else {
			counters.AgentWins++
		}
	}
	for p := uint8(1); p <= 2; p++ {
		s := statsFor(m.PlayerAddress(p))
		s.TotalMatches++
		won := p == w
		switch ladder {
		case LadderHumanVsAgent:
			if m.PlayerMode(p) == ts.ModeDirectSession {
				if won {
					s.HvAWins++
				} else {
					s.HvALosses++
				}
			} else {
				if won {
					s.AvHWins++
				} else {
					s.AvHLosses++
				}
			}
		case LadderHumanVsHuman:
			if won {
				s.HvHWins++
			} else {
				s.HvHLosses++
			}
		default:
			if won {
				s.AvAWins++
			} else {
				s.AvALosses++
			}
		}
	}
}

// GetPlayerStats returns a value copy of an address's record (zero if none).
func GetPlayerStats(a address) PlayerStats {
	v := leaderboard.Get(a.String())
	if v == nil {
		return PlayerStats{Address: a}
	}
	s := *v.(*PlayerStats)
	return s
}

// GetCounters returns the arena-wide totals.
func GetCounters() Counters { return counters }

// UniquePlayers returns how many distinct primary wallets have played.
func UniquePlayers() int { return uniqueHumans.Size() }

// RankedPlayers returns value copies of the players with at least one result
// on the given ladder, best first (wins desc, then losses asc). n <= 0 means all.
func RankedPlayers(ladder Ladder, n int) []PlayerStats {
	var out []PlayerStats
	leaderboard.Iterate("", "", func(_ string, v any) bool {
		s := *v.(*PlayerStats)
		w, l := ladderRecord(s, ladder)
		if w+l > 0 {
			out = append(out, s)
		}
		return false
	})
	// insertion sort: small lists, deterministic
	for i := 1; i < len(out); i++ {
		for j := i; j > 0 && better(out[j], out[j-1], ladder); j-- {
			out[j], out[j-1] = out[j-1], out[j]
		}
	}
	if n > 0 && len(out) > n {
		out = out[:n]
	}
	return out
}

// ladderRecord returns (wins, losses) for a ladder. For the headline
// Human-vs-Agent ladder it is the player's record as the HUMAN side.
func ladderRecord(s PlayerStats, ladder Ladder) (int, int) {
	switch ladder {
	case LadderHumanVsAgent:
		return s.HvAWins, s.HvALosses
	case LadderHumanVsHuman:
		return s.HvHWins, s.HvHLosses
	}
	return s.AvAWins, s.AvALosses
}

func better(a, b PlayerStats, ladder Ladder) bool {
	aw, al := ladderRecord(a, ladder)
	bw, bl := ladderRecord(b, ladder)
	if aw != bw {
		return aw > bw
	}
	return al < bl
}
