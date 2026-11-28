# Tesse

An on-chain 5×5 tactical territory duel on [Gno.land](https://gno.land), built for the Gnome Tavern Hackathon.

Two zero-friction play modes share one canonical on-chain board:

- **Direct Play**: sign once in Adena, then every move is a single click via a match-scoped session key.
- **Coach Mode**: sign once in `gnoweb`, then your own `gnomcp` AI agent plays every turn.

The rules live in a reusable pure package (`gno.land/p/nym-tesse001/tesse/v0`) that any realm can import.

> 🚧 Under active development. Full docs, Onyx links and gas benchmarks will land here before submission.

## Layout

```text
gno/p/   pure rules library        (p/nym-tesse001/tesse/v0)
gno/r/   arena + companion realms  (r/nym-tesse001/tesse/v0, r/nym-tesse001/tesse_blitz/v0)
web/     thin browser board for Direct Play
agent/   gnomcp Coach Mode prompt + $0-LLM house bot (native-Go engine + alpha-beta search)
```

## Balance research: we broke our own rules before freezing them

A `/p/` package is immutable once deployed, so we stress-tested the rules with self-play **before** deploying them.

**Method**
- [`agent/housebot/engine`](agent/housebot/engine) is a native-Go mirror of the Gno rules engine. Gno is authoritative: [`testdata/gno_vectors.txt`](agent/housebot/engine/testdata/gno_vectors.txt) holds 250 games and 3,199 positions recorded from the on-chain Gno package, and `TestParityWithGnoEngine` requires an identical state, an identically ordered legal-move list and an identical result at every step.
- Both seats play depth-limited alpha-beta search (evaluation: `30·units + 15·control + 5·fortified + 10·territory`) at **depths 2, 3, 4 and 5**.
- To keep the openings fair, every 4-ply opening (2 unsearched actions per side) seeds a game, sampled every 8th, for **578 games per depth**. An odd-length opening would hand one seat an extra unsearched move and skew the result; we caught and discarded exactly that artifact.

**What we found.** Under the original tiebreak (at the 16-turn cap: more Control Zone squares, then more units, then Player 2), the second player's edge **grew with skill**. At depth 5 most strong games reached the cap level on control and units, so the "full tie → Player 2" rule decided them. **Player 2 won 69% of games.**

**The fix: Territory Score.** After every action, the mover banks one point per Control Zone square it holds. The banked total is the first tiebreak, so holding the center early and for long beats grabbing it on the final move. Every board shows it live as **`Territory Score: P1 4 – P2 3`**.

| Player 1 win rate (578 games per cell) | depth 2 | depth 3 | depth 4 | depth 5 |
| :--- | :---: | :---: | :---: | :---: |
| Original tiebreak | 46.9% | 42.4% | 37.9% | **31.3%** |
| Territory Score tiebreak | 51.4% | 55.2% | 49.0% | 51.9% |

**Round two: playtesting found a stalemate, and we broke it.** An AI playtester spotted a 3v3 "wall" standoff: neither side could step into the center column without being captured, so the side that ran out of safe moves first lost. We added two rules:

- **Shielded Step**: on the turn after you Fortify, stepping the fortified unit carries its shield into the new square (even when capturing) through the opponent's reply. Only a Flank Break can stop it.
- **The true center (2,2) banks 2 Territory points**; the other four Control Zone squares bank 1.

Then we re-ran everything on the rules as shipped. We regenerated the parity vectors from the Gno engine (250 games, 3,229 positions, 163 shielded steps) and they still match the Go mirror exactly:

| Shipped rules: Player 1 win rate | d2 | d3 | d4 | d5 | d6 |
| :--- | :---: | :---: | :---: | :---: | :---: |
| **Territory tiebreak + Shielded Step + 2-point center** | **52.1%** | **49.3%** | **51.4%** | **58.0%** | **49.5%** |

Games got more decisive: at depth 5, control wins rose from 166 to 288 of 578. The "mirror the opponent into zugzwang" strategy the playtester suspected now *loses*: a mirroring Player 2 wins only 34–45% of games.

We also rejected two alternatives with the same harness:
- **"The mover wins control immediately"** overcorrected: Player 1 won about 70%, and games collapsed to about 7 plies.
- **Changing the turn cap or the full-tie rule alone** never balanced every depth.

Reproduce it (about a minute):

```bash
cd agent/housebot
go test ./engine                                        # parity with the Gno engine
TESSE_BALANCE=1 go test -v -run Balance ./engine        # shipped-rules table (d2-d5)
TESSE_DEEP=1 go test -v -run Deep ./engine              # depth 6 (a few minutes)
TESSE_SWEEP=1 go test -v -run Mirror ./engine           # mirror-strategy check
```
