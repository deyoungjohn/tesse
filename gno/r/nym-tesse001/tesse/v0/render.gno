package tesse

import (
	"chain/runtime"
	"strconv"
	"strings"

	ts "gno.land/p/nym-tesse001/tesse/v0"
)

// Render serves gnoweb (humans) and gnomcp's gno_render (agents).
// Phase 3 placeholder: home counters + canonical match view. The full
// clutter-free UI (open list, leaderboard, rules, buttons) lands in Phase 4.
func Render(path string) string {
	if strings.HasPrefix(path, "match/") {
		return renderMatch(strings.TrimPrefix(path, "match/"))
	}
	return renderHome()
}

func renderHome() string {
	c := counters
	return "# Tesse\n\n" +
		"Unique players: " + strconv.Itoa(UniquePlayers()) +
		" · Human vs Agent matches: " + strconv.Itoa(c.HvAStarted) +
		" · Live matches: " + strconv.Itoa(matches.Size()) + "\n"
}

func renderMatch(id string) string {
	v := matches.Get(id)
	if v == nil {
		return "# Match not found\n\nNo match with ID `" + sanitizeID(id) + "`.\n"
	}
	m := v.(*ts.Match)
	var b strings.Builder
	b.WriteString("# Match " + m.ID + "\n\n")
	switch {
	case m.IsFinished():
		b.WriteString("**Finished**: Player " + strconv.Itoa(int(m.WinnerNum())) + " wins by " + m.WinReason + ".\n\n")
	case m.IsOpen():
		b.WriteString("**Waiting for Player 2.**\n\n")
	default:
		left := m.LastMoveHeight + m.TimeoutBlocks - runtime.ChainHeight()
		if left < 0 {
			left = 0
		}
		b.WriteString("Turn " + strconv.Itoa(m.TurnCount+1) + " / " + strconv.Itoa(m.MaxTurns) +
			" · **Player " + strconv.Itoa(int(m.Turn)) + " to move** · Stance: " + StanceName(m.PlayerStance(m.Turn)) +
			" · Blocks before timeout: " + strconv.Itoa(int(left)) + "\n\n")
	}
	b.WriteString(m.RenderBoardMarkdown())
	b.WriteString("\n## Legal moves\n\n")
	b.WriteString(m.RenderMovesMarkdown())
	return b.String()
}

// sanitizeID keeps only characters a seqid can contain, so a hostile path
// can never inject Markdown into the page.
func sanitizeID(s string) string {
	var b strings.Builder
	for _, r := range s {
		if (r >= '0' && r <= '9') || (r >= 'a' && r <= 'z') || (r >= 'A' && r <= 'Z') {
			b.WriteRune(r)
		}
		if b.Len() >= 20 {
			break
		}
	}
	return b.String()
}
