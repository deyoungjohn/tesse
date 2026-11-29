package engine

import (
	"math/rand"
	"os"
	"runtime"
	"sync"
	"testing"
)

// TestScriptReplay models a human (or agent) who found a line that beats
// Hard and replays the exact same moves every rematch, improvising (depth-5
// search) only when the scripted move is no longer legal.
//
//	TESSE_H2H=1 go test -v -run ScriptReplay ./engine
func TestScriptReplay(t *testing.T) {
	if os.Getenv("TESSE_H2H") == "" {
		t.Skip("set TESSE_H2H=1")
	}
	starts := openings6(DefaultConfig(), 400)
	const rematches = 5
	finder := func(s *State) Move { return BestMove(s, 7) } // finds winning lines

	for _, v := range []struct {
		name   string
		random bool
		memory bool
	}{
		{"today's Hard (deterministic)", false, false},
		{"Hard + random tie-break only", true, false},
		{"Hard + random ties + loss memory", true, true},
	} {
		var mu sync.Mutex
		lines, rewins, total := 0, 0, 0
		jobs := make(chan int)
		var wg sync.WaitGroup
		for w := 0; w < runtime.NumCPU(); w++ {
			wg.Add(1)
			go func() {
				defer wg.Done()
				for j := range jobs {
					hardSeat := uint8(1 + j%2)
					start := starts[j/2]
					mem, _ := NewLossMemory("")
					h := Searcher{Depth: 5}
					if v.random {
						h.Rand = rand.New(rand.NewSource(int64(j) + 1))
					}
					if v.memory {
						h.Memory, h.Margin = mem, 15
					}
					// Game 1: the finder plays; record its moves as the script.
					var script []Move
					s := start
					var game []Played
					for s.Winner == 0 {
						if s.Turn == hardSeat {
							mv := h.Choose(&s)
							game = append(game, Played{Key: PositionKey(&s), Move: mv})
							_ = s.Apply(mv)
						} else {
							mv := finder(&s)
							script = append(script, mv)
							_ = s.Apply(mv)
						}
					}
					if s.Winner == hardSeat {
						continue
					}
					_ = mem.RecordLoss(game)
					// Rematches: replay the script.
					losses := 0
					for r := 0; r < rematches; r++ {
						s := start
						var game []Played
						k := 0
						for s.Winner == 0 {
							if s.Turn == hardSeat {
								mv := h.Choose(&s)
								game = append(game, Played{Key: PositionKey(&s), Move: mv})
								_ = s.Apply(mv)
								continue
							}
							var mv Move
							if k < len(script) && legalHas(&s, script[k]) {
								mv = script[k]
							} else {
								mv = BestMove(&s, 5) // script broken: improvise
							}
							k++
							_ = s.Apply(mv)
						}
						if s.Winner != hardSeat {
							losses++
							_ = mem.RecordLoss(game)
						}
					}
					mu.Lock()
					lines++
					rewins += losses
					total += rematches
					mu.Unlock()
				}
			}()
		}
		for j := 0; j < 2*len(starts); j++ {
			jobs <- j
		}
		close(jobs)
		wg.Wait()
		t.Logf("%-34s lines that beat Hard: %d | scripted replay re-wins %d/%d = %.1f%%",
			v.name, lines, rewins, total, 100*float64(rewins)/float64(total))
	}
}
