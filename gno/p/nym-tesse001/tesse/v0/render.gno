package tesse

import (
	"strconv"
	"strings"
)

// Token returns the board token for a cell: P1, P1*, P2, P2* (fortified),
// # (pillar), + (empty Control Zone square) or . (empty).
func Token(g [25]Cell, x, y int) string {
	switch g[Idx(x, y)] {
	case CellP1Unit:
		return "P1"
	case CellP1Fort:
		return "P1*"
	case CellP2Unit:
		return "P2"
	case CellP2Fort:
		return "P2*"
	case CellBlocked:
		return "#"
	}
	if IsControlZone(x, y) {
		return "+"
	}
	return "."
}

// TerritoryScoreLine is the live headline counter shown above every board,
// e.g. "**Territory Score: P1 4 – P2 3**". After each action the mover banks
// its current Control Zone count; the total is the first tiebreak at the
// turn limit, so it tells spectators who is ahead at a glance.
func TerritoryScoreLine(p1, p2 int) string {
	return "**Territory Score: P1 " + strconv.Itoa(p1) + " – P2 " + strconv.Itoa(p2) + "**"
}

// RenderBoardMarkdown returns the live Territory Score, then the 5×5
// coordinate grid as a Markdown table with a legend and the current Control
// Zone and unit counts. Columns are x, rows are y.
func (m *Match) RenderBoardMarkdown() string {
	var b strings.Builder
	b.WriteString(TerritoryScoreLine(m.P1Score, m.P2Score))
	b.WriteString("\n\n")
	b.WriteString("| y\\x | 0 | 1 | 2 | 3 | 4 |\n")
	b.WriteString("|:---:|:---:|:---:|:---:|:---:|:---:|\n")
	for y := 0; y < BoardSize; y++ {
		b.WriteString("| **")
		b.WriteString(strconv.Itoa(y))
		b.WriteString("** |")
		for x := 0; x < BoardSize; x++ {
			b.WriteString(" ")
			b.WriteString(Token(m.Grid, x, y))
			b.WriteString(" |")
		}
		b.WriteString("\n")
	}
	b.WriteString("\n`P1` `P2` unit · `P1*` `P2*` fortified (shielded) · `#` pillar · `+` Control Zone, (2,2) banks 2 · `.` empty\n\n")
	b.WriteString("Control Zone held: **P1 ")
	b.WriteString(strconv.Itoa(m.ControlCount(1)))
	b.WriteString("** · **P2 ")
	b.WriteString(strconv.Itoa(m.ControlCount(2)))
	b.WriteString("** · Units: P1 ")
	b.WriteString(strconv.Itoa(m.UnitCount(1)))
	b.WriteString(" · P2 ")
	b.WriteString(strconv.Itoa(m.UnitCount(2)))
	b.WriteString("\n")
	return b.String()
}

// MoveCall formats a legal move as the exact realm call an agent submits,
// e.g. PlayMove("0000007", 1, 2, 2, 2) or Fortify("0000007", 0, 1).
func MoveCall(matchID string, mv Move) string {
	if mv.IsFortify {
		return "Fortify(" + strconv.Quote(matchID) + ", " + strconv.Itoa(mv.FromX) + ", " + strconv.Itoa(mv.FromY) + ")"
	}
	return "PlayMove(" + strconv.Quote(matchID) + ", " +
		strconv.Itoa(mv.FromX) + ", " + strconv.Itoa(mv.FromY) + ", " +
		strconv.Itoa(mv.ToX) + ", " + strconv.Itoa(mv.ToY) + ")"
}

// moveNote describes what a move does: capture, flank break, Control Zone.
func moveNote(g [25]Cell, p uint8, mv Move) string {
	if mv.IsFortify {
		return "fortify"
	}
	var notes []string
	if g[Idx(mv.FromX, mv.FromY)].IsFort() {
		notes = append(notes, "shielded step")
	}
	dst := g[Idx(mv.ToX, mv.ToY)]
	if dst.Owner() == 3-p {
		if dst.IsFort() {
			notes = append(notes, "flank break capture")
		} else {
			notes = append(notes, "capture")
		}
	}
	if mv.ToX == 2 && mv.ToY == 2 {
		notes = append(notes, "center, 2 territory")
	} else if IsControlZone(mv.ToX, mv.ToY) {
		notes = append(notes, "control zone")
	}
	return strings.Join(notes, ", ")
}

// RenderMovesMarkdown returns the legal actions for the player to move as a
// single fenced block, one exact call per line plus a trailing // note. This
// is the machine-readable surface agents parse.
func (m *Match) RenderMovesMarkdown() string {
	moves := m.LegalMoves()
	if len(moves) == 0 {
		return "_No legal moves: the match is not active._\n"
	}
	var b strings.Builder
	b.WriteString("```\n")
	for _, mv := range moves {
		b.WriteString(MoveCall(m.ID, mv))
		if note := moveNote(m.Grid, m.Turn, mv); note != "" {
			b.WriteString("  // ")
			b.WriteString(note)
		}
		b.WriteString("\n")
	}
	b.WriteString("```\n")
	return b.String()
}
