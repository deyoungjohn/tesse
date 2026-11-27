# Tesse

An on-chain 5×5 tactical territory duel on [Gno.land](https://gno.land), built for the Gnome Tavern Hackathon.

Two zero-friction play modes share one canonical on-chain board:

- **Direct Play** — sign once in Adena, then every move is a single click via a match-scoped session key.
- **Coach Mode** — sign once in `gnoweb`, then your own `gnomcp` AI agent plays every turn.

The rules live in a reusable pure package (`gno.land/p/<ns>/tesse/v0`) that any realm can import.

> 🚧 Under active development. Full docs, Onyx links and gas benchmarks will land here before submission.

## Layout

```text
gno/p/   pure rules library   (p/<ns>/tesse/v0)
gno/r/   arena + companion realms (r/<ns>/tesse/v0, r/<ns>/tesse_blitz/v0)
web/     thin browser board for Direct Play
agent/   gnomcp Coach Mode prompt + $0-LLM house bot
```
