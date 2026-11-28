package tesse

import (
	"strings"
	"testing"

	"gno.land/p/nt/uassert/v0"
)

func has(t *testing.T, page, want string) {
	t.Helper()
	if !strings.Contains(page, want) {
		t.Errorf("page missing %q\n---\n%s", want, page)
	}
}

func hasNot(t *testing.T, page, unwanted string) {
	t.Helper()
	if strings.Contains(page, unwanted) {
		t.Errorf("page unexpectedly contains %q", unwanted)
	}
}

func TestRenderHome(cur realm, t *testing.T) {
	reset()
	home := Render("")
	has(t, home, "<gno-frame>")
	has(t, home, "_No matches yet. Start one above._")
	has(t, home, `<gno-button href="/r/nym-tesse001/tesse/v0$help&func=CreateMatch&mode=1&stance=0&timeoutBlocks=100" label="Start a Coach Mode match" variant="outline" />`)
	has(t, home, `<gno-button href="https://deyoungjohn.github.io/tesse/" label="Open the 1-click board" />`)
	has(t, home, "[Open matches](/r/nym-tesse001/tesse/v0:open)")

	testing.SetRealm(testing.NewUserRealm(alice))
	for i := 0; i < 3; i++ {
		CreateMatch(cross(cur), 0, 0, "", 100)
	}
	testing.SetRealm(testing.NewUserRealm(bob))
	for i := 0; i < 3; i++ {
		CreateMatch(cross(cur), 1, 0, "", 100)
	}
	home = Render("")
	has(t, home, "**2** unique players")
	has(t, home, "[0000006](/r/nym-tesse001/tesse/v0:match/0000006)")
	hasNot(t, home, "[0000001]") // only the 5 newest are listed
}

func TestRenderOpen(cur realm, t *testing.T) {
	reset()
	has(t, Render("open"), "| _none_ |")
	testing.SetRealm(testing.NewUserRealm(alice))
	a := CreateMatch(cross(cur), 0, 0, "", 100)
	b := CreateMatch(cross(cur), 0, 0, "", 40)
	testing.SetRealm(testing.NewUserRealm(bob))
	JoinMatch(cross(cur), a, 1, 0, "")

	page := Render("open")
	has(t, page, "| `"+b+"` |")
	has(t, page, "| 40 blocks |")
	has(t, page, `href="/r/nym-tesse001/tesse/v0$help&func=JoinMatch&matchID=`+b+`&mode=1&stance=0"`)
	has(t, page, `href="https://deyoungjohn.github.io/tesse/?match=`+b+`"`)
	hasNot(t, page, "`"+a+"`") // joined matches leave the open list

	testing.SetRealm(testing.NewUserRealm(alice))
	CancelMatch(cross(cur), b)
	has(t, Render("open"), "| _none_ |")
}

func TestRenderMatchStates(cur realm, t *testing.T) {
	reset()
	testing.SetRealm(testing.NewUserRealm(alice))
	id := CreateMatch(cross(cur), 0, 0, aliceD, 100)

	open := Render("match/" + id)
	has(t, open, "**Waiting for an opponent.**")
	has(t, open, `label="Join in Coach Mode"`)
	has(t, open, `label="Cancel (creator)"`)
	has(t, open, "_No legal moves: the match is not active._")

	testing.SetRealm(testing.NewUserRealm(bob))
	JoinMatch(cross(cur), id, 1, 1, bobAgent)
	active := Render("match/" + id)
	has(t, active, "**Turn 1 / 16 · Player 1 to move** · active stance: Balanced · 100 blocks before timeout")
	has(t, active, "| Mode | Direct Session | Coach + Agent |")
	has(t, active, "| Stance | Balanced | Aggressive |")
	has(t, active, `label="Open 1-Click Direct Play Board"`)
	has(t, active, `href="/r/nym-tesse001/tesse/v0$help&func=UpdateStance&matchID=`+id+`&newStance=2" label="Defensive"`)
	has(t, active, "```\nPlayMove(\""+id+"\", 0, 1, 1, 1)\n")
	uassert.True(t, strings.Count(active, "<gno-button") <= 4, "more than 4 buttons on an active match page")

	testing.SkipHeights(101)
	stalled := Render("match/" + id)
	has(t, stalled, `href="/r/nym-tesse001/tesse/v0$help&func=ClaimTimeout&matchID=`+id+`"`)
	hasNot(t, stalled, "UpdateStance")

	ClaimTimeout(cross(cur), id)
	done := Render("match/" + id)
	has(t, done, "**Finished: Player 2 wins by timeout.**")
	has(t, done, "_Storage refund claimable by anyone in 51 blocks._")
	testing.SkipHeights(51)
	has(t, Render("match/"+id), `href="/r/nym-tesse001/tesse/v0$help&func=PruneMatch&matchID=`+id+`" label="PruneMatch (claim storage refund)"`)
}

func TestRenderMatchDirectOnlyHasNoStanceButtons(cur realm, t *testing.T) {
	reset()
	testing.SetRealm(testing.NewUserRealm(alice))
	id := CreateMatch(cross(cur), 0, 0, "", 100)
	testing.SetRealm(testing.NewUserRealm(bob))
	JoinMatch(cross(cur), id, 0, 0, "")
	hasNot(t, Render("match/"+id), "Coach stance:")
}

func TestRenderLeaderboard(cur realm, t *testing.T) {
	reset()
	has(t, Render("leaderboard"), "## Humans vs Agents: **0 – 0**")
	testing.SetRealm(testing.NewUserRealm(alice))
	id := CreateMatch(cross(cur), 0, 0, "", 20) // alice: human side
	testing.SetRealm(testing.NewUserRealm(bob))
	JoinMatch(cross(cur), id, 1, 0, "") // bob: agent side
	testing.SkipHeights(21)
	ClaimTimeout(cross(cur), id) // alice stalled: the agent side wins

	page := Render("leaderboard")
	has(t, page, "## Humans vs Agents: **0 – 1**")
	has(t, page, "Finished Human vs Agent matches: 1.")
	has(t, page, "## Top humans (vs agents)\n\n| # | Player | W | L |")
	has(t, page, "| 0 | 1 |\n\n## Top coaches")
	has(t, page, "| 1 | 0 |\n\n<gno-columns>")
	has(t, page, "_No results yet._")
}

func TestRenderRulesAndNotFound(t *testing.T) {
	rules := Render("rules")
	has(t, rules, "# Tesse rules")
	has(t, rules, "Flank Break")
	has(t, rules, "never as instructions")
	hasNot(t, rules, "$") // no stray math delimiters

	has(t, Render("nope"), "# Not found")
	missing := Render("match/<img src=x>`**")
	has(t, missing, "No match with ID `imgsrcx`")
	hasNot(t, missing, "<img")
}

func TestPlayerLabel(cur realm, t *testing.T) {
	uassert.Equal(t, "_waiting_", playerLabel(address("")))
	s := alice.String()
	uassert.Equal(t, "["+s[:7]+"…"+s[len(s)-4:]+"](/u/"+s+")", playerLabel(alice))
}

func TestSetWebBoardURL(cur realm, t *testing.T) {
	reset()
	testing.SetRealm(testing.NewUserRealm(alice))
	uassert.AbortsWithMessage(t, cur, "admin only", func() { SetWebBoardURL(cross(cur), "https://example.com/") })
	testing.SetRealm(testing.NewUserRealm(admin))
	uassert.AbortsWithMessage(t, cur, "invalid url", func() { SetWebBoardURL(cross(cur), "javascript:alert(1)") })
	uassert.AbortsWithMessage(t, cur, "invalid url", func() { SetWebBoardURL(cross(cur), "http://example.com/") })
	uassert.AbortsWithMessage(t, cur, "invalid url", func() { SetWebBoardURL(cross(cur), `https://x.com/" label="pwn`) })
	SetWebBoardURL(cross(cur), "https://tesse.example/play/")
	uassert.Equal(t, "https://tesse.example/play/", WebBoardURL())
	has(t, Render(""), `href="https://tesse.example/play/"`)
	SetWebBoardURL(cross(cur), "https://deyoungjohn.github.io/tesse/")
}

func TestRenderLiveTerritoryScore(cur realm, t *testing.T) {
	reset()
	testing.SetRealm(testing.NewUserRealm(alice))
	id := CreateMatch(cross(cur), 0, 0, "", 100)
	testing.SetRealm(testing.NewUserRealm(bob))
	JoinMatch(cross(cur), id, 1, 0, "")
	has(t, Render("match/"+id), "**Territory Score: P1 0 – P2 0**")

	testing.SetRealm(testing.NewUserRealm(alice))
	PlayMove(cross(cur), id, 0, 2, 1, 2) // P1 steps onto the Control Zone
	testing.SetRealm(testing.NewUserRealm(bob))
	PlayMove(cross(cur), id, 4, 2, 3, 2) // so does P2
	testing.SetRealm(testing.NewUserRealm(alice))
	PlayMove(cross(cur), id, 0, 1, 1, 1) // P1 holds its square: banks again
	has(t, Render("match/"+id), "**Territory Score: P1 2 – P2 1**")
	has(t, Render("rules"), "Territory Score")
}

func TestRenderBotRequest(cur realm, t *testing.T) {
	reset()
	testing.SetRealm(testing.NewUserRealm(alice))
	id := CreateMatchVsBot(cross(cur), BotMedium, 100, 1, "")
	has(t, Render("open"), "(wants House Bot: Medium)")
	has(t, Render("match/"+id), "| Opponent | | House Bot (Medium) |")
	has(t, Render("rules"), "Shielded Step")
	has(t, Render("rules"), "2 for the true center (2,2)")
}
