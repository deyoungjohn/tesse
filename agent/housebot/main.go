// Command housebot is Tesse's $0-LLM opponent: it joins open matches that no
// human has joined, then plays with a native alpha-beta search (package
// engine, held to the on-chain rules by parity tests). It also claims timeouts
// and prunes finished matches, collecting their storage refunds.
//
//	TESSE_BOT_PASSWORD=... housebot -remote https://rpc.onyx.testnets.gno.land:443 \
//	  -chainid onyx-1 -key tesse-housebot -depth 4
package main

import (
	"flag"
	"fmt"
	"log"
	"os"
	"sort"
	"time"

	"github.com/deyoungjohn/tesse/agent/housebot/engine"
	"github.com/gnolang/gno/gno.land/pkg/gnoclient"
	"github.com/gnolang/gno/gno.land/pkg/sdk/vm"
	rpcclient "github.com/gnolang/gno/tm2/pkg/bft/rpc/client"
	"github.com/gnolang/gno/tm2/pkg/crypto"
	"github.com/gnolang/gno/tm2/pkg/crypto/keys"
)

const pruneDelay = 50 // blocks; matches the arena's PruneDelayBlocks

type bot struct {
	a         arena
	self      crypto.Address
	depth     int
	joinAfter int64
	maxGames  int
	gasFee    string
	gasWanted int64
	games     map[string]int // match ID -> search depth for that match
	dryRun    bool
}

func main() {
	var (
		remote    = flag.String("remote", "127.0.0.1:26657", "RPC endpoint")
		chainID   = flag.String("chainid", "dev", "chain ID")
		home      = flag.String("home", os.ExpandEnv("$HOME/.config/gno"), "gnokey home (keybase directory)")
		keyName   = flag.String("key", "tesse-housebot", "key name or address in the keybase")
		passEnv   = flag.String("password-env", "TESSE_BOT_PASSWORD", "environment variable holding the key password")
		realm     = flag.String("realm", "gno.land/r/nym-tesse001/tesse/v0", "arena realm")
		depth     = flag.Int("depth", 3, "search depth for open matches that did not request a level (1 easy, 3 medium, 5 hard)")
		joinAfter = flag.Int64("join-after-blocks", 30, "join an unflagged open match only after it has waited this many blocks; matches created with CreateMatchVsBot are joined at once")
		maxGames  = flag.Int("max-games", 5, "maximum concurrent matches")
		poll      = flag.Duration("poll", 2*time.Second, "poll interval")
		gasFee    = flag.String("gas-fee", "20000ugnot", "gas fee per tx")
		gasWanted = flag.Int64("gas-wanted", 20_000_000, "gas limit per tx")
		dryRun    = flag.Bool("dry-run", false, "log decisions without sending transactions")
	)
	flag.Parse()

	kb, err := keys.NewKeyBaseFromDir(*home)
	if err != nil {
		log.Fatalf("keybase: %v", err)
	}
	signer := gnoclient.SignerFromKeybase{Keybase: kb, Account: *keyName, Password: os.Getenv(*passEnv), ChainID: *chainID}
	if err := signer.Validate(); err != nil {
		log.Fatalf("signer (is %s set?): %v", *passEnv, err)
	}
	info, _ := signer.Info()
	rpc, err := rpcclient.NewHTTPClient(*remote)
	if err != nil {
		log.Fatalf("rpc: %v", err)
	}
	b := &bot{
		a: arena{c: &gnoclient.Client{Signer: signer, RPCClient: rpc}, realm: *realm}, self: info.GetAddress(),
		depth: *depth, joinAfter: *joinAfter, maxGames: *maxGames, gasFee: *gasFee, gasWanted: *gasWanted,
		games: map[string]int{}, dryRun: *dryRun,
	}
	log.Printf("housebot %s on %s (%s), depth %d", b.self, *chainID, *realm, b.depth)
	for {
		if err := b.tick(); err != nil {
			log.Printf("tick: %v", err)
		}
		time.Sleep(*poll)
	}
}

func (b *bot) call(fn string, args ...string) error {
	log.Printf("-> %s%v", fn, args)
	if b.dryRun {
		return nil
	}
	_, err := b.a.c.Call(gnoclient.BaseTxCfg{GasFee: b.gasFee, GasWanted: b.gasWanted, Memo: "tesse housebot"},
		vm.MsgCall{Caller: b.self, PkgPath: b.a.realm, Func: fn, Args: args})
	return err
}

func (b *bot) tick() error {
	height, err := b.a.c.LatestBlockHeight()
	if err != nil {
		return err
	}
	// 1. Join open matches nobody has taken.
	if len(b.games) < b.maxGames {
		ids, err := b.a.openMatchIDs()
		if err != nil {
			return err
		}
		for _, id := range ids {
			m, err := b.a.getMatch(id)
			if err != nil || m.Player2 != "" || m.Player1 == b.self.String() {
				continue
			}
			level, err := b.a.botLevel(id)
			if err != nil {
				log.Printf("bot level %s: %v", id, err)
				continue
			}
			depth := b.depth
			if level > 0 {
				depth = levelDepth[level] // requested: join right away
			} else if height-m.LastMoveHeight < b.joinAfter {
				continue // give humans time to find each other first
			}
			if err := b.call("JoinMatch", id, "1", "0", ""); err != nil { // Coach mode: counts as Human vs Agent
				log.Printf("join %s: %v", id, err)
				continue
			}
			log.Printf("joined %s at depth %d (requested level %d)", id, depth, level)
			b.games[id] = depth
			if len(b.games) >= b.maxGames {
				break
			}
		}
	}
	// 2. Play, claim timeouts, prune.
	ids := make([]string, 0, len(b.games))
	for id := range b.games {
		ids = append(ids, id)
	}
	sort.Strings(ids)
	for _, id := range ids {
		if err := b.step(id, height); err != nil {
			log.Printf("match %s: %v", id, err)
		}
	}
	return nil
}

func (b *bot) step(id string, height int64) error {
	m, err := b.a.getMatch(id)
	if err != nil {
		delete(b.games, id) // pruned or cancelled
		return nil
	}
	me := 0
	switch b.self.String() {
	case m.Player1:
		me = 1
	case m.Player2:
		me = 2
	}
	switch {
	case me == 0:
		delete(b.games, id)
	case m.Winner != "":
		if height > m.LastMoveHeight+pruneDelay {
			if err := b.call("PruneMatch", id); err != nil {
				return err
			}
			delete(b.games, id)
		}
	case height > m.LastMoveHeight+m.TimeoutBlocks:
		if m.Turn != me {
			return b.call("ClaimTimeout", id)
		}
		fallthrough
	case m.Turn == me:
		return b.move(m, b.games[m.ID])
	}
	return nil
}

// levelDepth maps the CreateMatchVsBot level (1 Easy, 2 Medium, 3 Hard) to a
// search depth.
var levelDepth = map[int]int{1: 1, 2: 3, 3: 5}

func (b *bot) move(m *Match, depth int) error {
	if depth <= 0 {
		depth = b.depth
	}
	s := m.State()
	start := time.Now()
	mv := engine.BestMove(&s, depth)
	chain, err := b.a.chainLegalMoves(m.ID)
	if err != nil {
		return err
	}
	if !contains(chain, mv) {
		log.Printf("PARITY WARNING match %s: engine chose %+v, not in the realm's legal list; using the realm's first move", m.ID, mv)
		if len(chain) == 0 {
			return fmt.Errorf("no legal moves listed")
		}
		mv = chain[0]
	}
	log.Printf("match %s turn %d: %+v (depth %d, searched in %s)", m.ID, m.TurnCount+1, mv, depth, time.Since(start).Round(time.Millisecond))
	if mv.IsFortify {
		return b.call("Fortify", m.ID, itoa(mv.FromX), itoa(mv.FromY))
	}
	return b.call("PlayMove", m.ID, itoa(mv.FromX), itoa(mv.FromY), itoa(mv.ToX), itoa(mv.ToY))
}

func contains(ms []engine.Move, mv engine.Move) bool {
	for _, x := range ms {
		if x == mv {
			return true
		}
	}
	return false
}

func itoa(n int) string { return fmt.Sprint(n) }
