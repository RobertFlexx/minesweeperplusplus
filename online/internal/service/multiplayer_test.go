package service

import (
	"fmt"
	"strings"
	"testing"
	"time"
)

func TestPrivateRoomAndRematch(t *testing.T) {
	s := testService(t)
	command(t, s, "alice", "create\trace\t0\t1")
	r := roomFor(s, "alice")
	if strings.Contains(command(t, s, "carol", "rooms"), r.ID) {
		t.Fatal("private room listed")
	}
	command(t, s, "bobby", "join\t"+r.ID)
	command(t, s, "alice", "privacy\t0")
	if !strings.Contains(command(t, s, "carol", "rooms"), r.ID) {
		t.Fatal("public room missing")
	}
	command(t, s, "alice", "privacy\t1")
	command(t, s, "carol", "watch\t"+r.ID)
	command(t, s, "alice", "start")
	r.Started = s.now().Add(-time.Second)
	playSafe(t, s, r, "alice")
	old := r.Boards["bobby"].Revision
	if !strings.HasPrefix(s.Command("bobby", "ip", "rematch"), "error\t") {
		t.Fatal("non-host rematch")
	}
	out := command(t, s, "alice", "rematch")
	if !strings.Contains(out, "countdown\t3") || r.Winner != "" || r.Saved || len(r.Scores) != 0 || !r.Private || len(r.Watchers) != 1 {
		t.Fatal("round state not reset")
	}
	r.Started = s.now().Add(-time.Second)
	b := r.Boards["bobby"]
	if b.Revision <= old {
		t.Fatal("reused revision")
	}
	command(t, s, "bobby", fmt.Sprintf("move\t%s\t%d\t0\tflag", r.ID, old))
	if b.Flags != 0 {
		t.Fatal("old move accepted")
	}
	if len(s.data.Scores) != 1 {
		t.Fatal("old score lost")
	}
}

func TestEliminatedPlayerSpectates(t *testing.T) {
	s := testService(t)
	r := startRoom(t, s, "race")
	if !strings.HasPrefix(s.Command("alice", "ip", "watch_player\tbobby"), "error\t") {
		t.Fatal("live player watched opponent")
	}
	b := r.Boards["alice"]
	for i, c := range b.Cells {
		if c.Mine {
			command(t, s, "alice", fmt.Sprintf("move\t%s\t%d\t%d\topen", r.ID, b.Revision, i))
			break
		}
	}
	if r.Phase != "playing" || b.Phase != "lost" {
		t.Fatal("wrong elimination")
	}
	if out := command(t, s, "alice", "state"); !strings.Contains(out, "view\tbobby\t1") {
		t.Fatal(out)
	}
	if out := command(t, s, "alice", "watch_player\talice"); !strings.Contains(out, "view\talice\t1") {
		t.Fatal(out)
	}
	if out := command(t, s, "alice", "watch_player\tbobby"); !strings.Contains(out, "view\tbobby\t1") {
		t.Fatal(out)
	}
	if !strings.HasPrefix(s.Command("alice", "ip", fmt.Sprintf("move\t%s\t%d\t0\tflag", r.ID, r.Boards["bobby"].Revision)), "error\t") {
		t.Fatal("eliminated player moved")
	}
	playSafe(t, s, r, "bobby")
	command(t, s, "alice", "rematch")
	if target, watching := viewTarget(r, "alice"); target != "alice" || watching {
		t.Fatal("spectating survived rematch")
	}
}

func TestHistoricalDailyAndPersonalRank(t *testing.T) {
	s := testService(t)
	s.data.Scores = []Score{{Name: "alice", Mode: "daily", Day: "2026-12-07", Difficulty: 1, Generator: 2, MS: 2000}, {Name: "bobby", Mode: "daily", Day: "2026-12-07", Difficulty: 1, Generator: 2, MS: 1000}, {Name: "carol", Mode: "daily", Day: "2026-12-08", Difficulty: 1, Generator: 2, MS: 500}}
	out := command(t, s, "alice", "scores\tdaily\t1\t1")
	for _, expected := range []string{"rankdate\t2026-12-07", "score\t1\tbobby", "personal\t2\t2.000s", "ranktotal\t2"} {
		if !strings.Contains(out, expected) {
			t.Fatal(out)
		}
	}
	if strings.Contains(out, "carol") {
		t.Fatal("wrong date")
	}
	if !strings.HasPrefix(s.Command("alice", "ip", "scores\tdaily\t1\t2026-12-09"), "error\t") {
		t.Fatal("future date accepted")
	}
	command(t, s, "alice", "create\tdaily\t1\t1")
	r := roomFor(s, "alice")
	r.Started = s.now().Add(-time.Second)
	playSafe(t, s, r, "alice")
	if !strings.HasPrefix(s.Command("alice", "ip", "rematch"), "error\t") {
		t.Fatal("daily rematch allowed")
	}
}

func TestPollAndActionBudgets(t *testing.T) {
	s := testService(t)
	command(t, s, "alice", "create\trace\t0\t1")
	for i := 0; i < 900; i++ {
		command(t, s, "alice", "state")
	}
	if !strings.HasPrefix(s.Command("alice", "ip", "state"), "error\tToo many requests") {
		t.Fatal("unbounded polling")
	}
	command(t, s, "alice", "leave")
	for i := 0; i < 20; i++ {
		s.Command("alice", "ip", "join\t00000000")
	}
	if !strings.HasPrefix(s.Command("alice", "ip", "join\t00000000"), "error\tToo many join attempts") {
		t.Fatal("unbounded invite guessing")
	}
}

func TestReturnToLobby(t *testing.T) {
	s := testService(t)
	r := startRoom(t, s, "race")
	playSafe(t, s, r, "alice")
	prev := r.Boards["alice"].Revision
	command(t, s, "bobby", "leave")
	command(t, s, "alice", "lobby")
	if r.Phase != "lobby" || len(r.Boards) != 0 || r.Winner != "" {
		t.Fatal("lobby not reset")
	}
	command(t, s, "carol", "join\t"+r.ID)
	command(t, s, "alice", "start")
	if r.Boards["alice"].Revision <= prev || len(s.data.Scores) != 1 {
		t.Fatal("round reused revision or lost score")
	}
}
