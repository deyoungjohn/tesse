package main

import (
	"encoding/base64"
	"encoding/json"
	"errors"
	"fmt"
	"regexp"
	"strconv"

	"github.com/deyoungjohn/tesse/agent/housebot/engine"
	"github.com/gnolang/gno/gno.land/pkg/gnoclient"
)

// Match mirrors the fields of ts.Match the bot needs, decoded from the
// arena's GetMatch value copy (vm/qeval_json, Amino JSON TypedValues).
type Match struct {
	ID                  string
	Player1, Player2    string
	Turn                int
	TurnCount, MaxTurns int
	P1FortCooldown      int
	P2FortCooldown      int
	P1Score, P2Score    int
	LastMoveHeight      int64
	TimeoutBlocks       int64
	Grid                [25]engine.Cell
	Winner, WinReason   string
}

// Field order of ts.Match (types.gno). Keep in sync with the Gno package.
var matchFields = []string{
	"ID", "Player1", "Player2", "Player1Delegate", "Player2Delegate", "Player1Mode", "Player2Mode",
	"Player1Stance", "Player2Stance", "Turn", "TurnCount", "MaxTurns", "P1FortCooldown", "P2FortCooldown",
	"P1Score", "P2Score", "LastMoveHeight", "TimeoutBlocks", "Grid", "Winner", "WinReason",
}

type typedValue struct {
	T json.RawMessage `json:"T"`
	V *struct {
		Type   string       `json:"@type"`
		Value  string       `json:"value"`
		Fields []typedValue `json:"Fields"`
		Data   string       `json:"Data"`
	} `json:"V"`
	N string `json:"N"`
}

func (tv typedValue) str() string {
	if tv.V != nil && tv.V.Type == "/gno.StringValue" {
		return tv.V.Value
	}
	return ""
}

func (tv typedValue) num() int64 {
	if tv.N == "" {
		return 0 // zero values carry no N
	}
	b, err := base64.StdEncoding.DecodeString(tv.N)
	if err != nil {
		return 0
	}
	var v uint64
	for i := len(b) - 1; i >= 0; i-- {
		v = v<<8 | uint64(b[i])
	}
	return int64(v)
}

func decodeMatch(raw []byte) (*Match, error) {
	var res struct {
		Results []typedValue `json:"results"`
	}
	if err := json.Unmarshal(raw, &res); err != nil {
		return nil, err
	}
	if len(res.Results) != 1 || res.Results[0].V == nil || len(res.Results[0].V.Fields) != len(matchFields) {
		return nil, errors.New("unexpected Match layout (rules package changed?)")
	}
	f := res.Results[0].V.Fields
	at := func(name string) typedValue {
		for i, n := range matchFields {
			if n == name {
				return f[i]
			}
		}
		panic(name)
	}
	m := &Match{
		ID: at("ID").str(), Player1: at("Player1").str(), Player2: at("Player2").str(),
		Turn: int(at("Turn").num()), TurnCount: int(at("TurnCount").num()), MaxTurns: int(at("MaxTurns").num()),
		P1FortCooldown: int(at("P1FortCooldown").num()), P2FortCooldown: int(at("P2FortCooldown").num()),
		P1Score: int(at("P1Score").num()), P2Score: int(at("P2Score").num()),
		LastMoveHeight: at("LastMoveHeight").num(), TimeoutBlocks: at("TimeoutBlocks").num(),
		Winner: at("Winner").str(), WinReason: at("WinReason").str(),
	}
	if g := at("Grid").V; g != nil && g.Data != "" {
		b, err := base64.StdEncoding.DecodeString(g.Data)
		if err != nil || len(b) != 25 {
			return nil, errors.New("bad grid")
		}
		for i := range b {
			m.Grid[i] = engine.Cell(b[i])
		}
	}
	return m, nil
}

// State converts a decoded match into the engine's position.
func (m *Match) State() engine.State {
	s := engine.State{Grid: m.Grid, Turn: uint8(m.Turn), TurnCount: m.TurnCount, MaxTurns: m.MaxTurns}
	s.FortCooldown[1], s.FortCooldown[2] = m.P1FortCooldown, m.P2FortCooldown
	s.Score[1], s.Score[2] = m.P1Score, m.P2Score
	return s
}

type arena struct {
	c     *gnoclient.Client
	realm string
}

func (a arena) getMatch(id string) (*Match, error) {
	res, err := a.c.Query(gnoclient.QueryCfg{
		Path: "vm/qeval_json",
		Data: []byte(fmt.Sprintf("%s.GetMatch(%q)", a.realm, id)),
	})
	if err != nil {
		return nil, err
	}
	return decodeMatch(res.Response.Data)
}

var uint8Result = regexp.MustCompile(`^\((\d+) uint8\)`)

// botLevel returns the House Bot level a match requested (0 = none).
func (a arena) botLevel(id string) (int, error) {
	out, _, err := a.c.QEval(a.realm, fmt.Sprintf("BotLevel(%q)", id))
	if err != nil {
		return 0, err
	}
	m := uint8Result.FindStringSubmatch(out)
	if m == nil {
		return 0, fmt.Errorf("unexpected BotLevel result %q", out)
	}
	n, _ := strconv.Atoi(m[1])
	return n, nil
}

func (a arena) render(path string) (string, error) {
	out, _, err := a.c.Render(a.realm, path)
	return out, err
}

// Match IDs are seqid strings in Crockford base32 ("0000009", "000000a",
// ...; 13 upper-case characters for very large IDs), not plain numbers.
const idPattern = `[0-9a-zA-Z]{1,20}`

var (
	openRow  = regexp.MustCompile("\\| `(" + idPattern + ")` \\|")
	playLine = regexp.MustCompile(`PlayMove\("(` + idPattern + `)", ([0-4]), ([0-4]), ([0-4]), ([0-4])\)`)
	fortLine = regexp.MustCompile(`Fortify\("(` + idPattern + `)", ([0-4]), ([0-4])\)`)
)

func (a arena) openMatchIDs() ([]string, error) {
	page, err := a.render("open")
	if err != nil {
		return nil, err
	}
	var ids []string
	for _, m := range openRow.FindAllStringSubmatch(page, -1) {
		ids = append(ids, m[1])
	}
	return ids, nil
}

// chainLegalMoves reads the realm's own machine-readable legal-move list.
func (a arena) chainLegalMoves(id string) ([]engine.Move, error) {
	page, err := a.render("match/" + id)
	if err != nil {
		return nil, err
	}
	atoi := func(s string) int { n, _ := strconv.Atoi(s); return n }
	var out []engine.Move
	for _, m := range playLine.FindAllStringSubmatch(page, -1) {
		if m[1] == id {
			out = append(out, engine.Move{FromX: atoi(m[2]), FromY: atoi(m[3]), ToX: atoi(m[4]), ToY: atoi(m[5])})
		}
	}
	for _, m := range fortLine.FindAllStringSubmatch(page, -1) {
		if m[1] == id {
			x, y := atoi(m[2]), atoi(m[3])
			out = append(out, engine.Move{FromX: x, FromY: y, ToX: x, ToY: y, IsFortify: true})
		}
	}
	return out, nil
}
