package service

import (
	"encoding/binary"
	"encoding/hex"
	"minesweeperplusplus/online/internal/game"
	"path/filepath"
	"strings"
	"testing"
	"time"
)

func testService(t *testing.T) *Service {
	t.Helper()
	s, e := New(filepath.Join(t.TempDir(), "db.json"))
	if e != nil {
		t.Fatal(e)
	}
	now := time.Date(2026, 12, 8, 0, 0, 0, 0, time.UTC)
	s.now = func() time.Time { return now }
	for _, n := range []string{"alice", "bobby", "carol"} {
		s.data.Accounts[n] = Account{Name: n, Salt: strings.Repeat("0", 32), Hash: strings.Repeat("0", 64)}
		s.sessions[tokenKey(n)] = session{n, now.Add(time.Hour)}
	}
	return s
}
func command(t *testing.T, s *Service, n, c string) string {
	t.Helper()
	out := s.Command(n, "127.0.0.1", c)
	if strings.HasPrefix(out, "error\t") {
		t.Fatalf("%s: %s", c, out)
	}
	return out
}
func roomFor(s *Service, n string) *Room { return s.rooms[s.membership[n]] }
func startRoom(t *testing.T, s *Service, mode string) *Room {
	command(t, s, "alice", "create\t"+mode+"\t0\t0")
	r := roomFor(s, "alice")
	command(t, s, "bobby", "join\t"+r.ID)
	command(t, s, "alice", "start")
	r.Started = s.now().Add(-time.Second)
	return r
}
func playSafe(t *testing.T, s *Service, r *Room, n string) {
	t.Helper()
	for r.Phase == "playing" {
		b := r.Boards[n]
		if b.Phase != "playing" {
			t.Fatal("board ended")
		}
		i := -1
		for j, c := range b.Cells {
			if !c.Mine && !c.Open && !c.Flag {
				i = j
				break
			}
		}
		if i < 0 {
			t.Fatal("no safe move")
		}
		if strings.HasPrefix(s.move(r, n, b.Revision, i, "open"), "error\t") {
			t.Fatal("move rejected")
		}
	}
}
func TestAccountsAndRestart(t *testing.T) {
	s := testService(t)
	out := command(t, s, "", "register\tnew_user\tvery-good-password")
	parts := strings.Split(strings.TrimSpace(out), "\t")
	if len(parts) != 3 || len(parts[1]) != 64 {
		t.Fatal(out)
	}
	a := s.data.Accounts["new_user"]
	if a.Hash == "very-good-password" || len(a.Hash) != 64 {
		t.Fatal("password not hashed")
	}
	if !strings.HasPrefix(s.Command("", "127.0.0.1", "login\tnew_user\twrong-password"), "error\t") {
		t.Fatal("wrong password accepted")
	}
	s2, e := New(s.path)
	if e != nil {
		t.Fatal(e)
	}
	if !strings.HasPrefix(command(t, s2, "", "login\tnew_user\tvery-good-password"), "auth\t") {
		t.Fatal("login failed after restart")
	}
}
func TestRaceAndLeaderboard(t *testing.T) {
	s := testService(t)
	r := startRoom(t, s, "race")
	a, b := r.Boards["alice"], r.Boards["bobby"]
	if a == b || a.Visible() != b.Visible() {
		t.Fatal("race boards")
	}
	command(t, s, "carol", "watch\t"+r.ID)
	if !strings.HasPrefix(s.Command("carol", "ip", "move\t"+r.ID+"\t0\t0\tflag"), "error\t") {
		t.Fatal("spectator move accepted")
	}
	playSafe(t, s, r, "alice")
	if r.Winner != "alice" || r.Phase != "ended" || !r.Saved {
		t.Fatal("race result")
	}
	if !strings.Contains(command(t, s, "alice", "scores\trace\t0"), "alice") {
		t.Fatal("score missing")
	}
	db, e := recoverDatabase(s.path)
	if e != nil || len(db.Scores) != 1 || !game.Verify(0, db.Scores[0].Seed, db.Scores[0].Moves) {
		t.Fatal("persisted replay invalid")
	}
}
func TestRelayRevision(t *testing.T) {
	s := testService(t)
	r := startRoom(t, s, "relay")
	b := r.Boards["alice"]
	if b != r.Boards["bobby"] {
		t.Fatal("relay not shared")
	}
	i := -1
	for j, c := range b.Cells {
		if !c.Open {
			i = j
			break
		}
	}
	if !strings.HasPrefix(s.move(r, "bobby", 0, i, "flag"), "error\t") {
		t.Fatal("turn bypass")
	}
	if strings.HasPrefix(s.move(r, "alice", 0, i, "flag"), "error\t") {
		t.Fatal("flag failed")
	}
	if b.Revision != 1 || r.Turn != 1 {
		t.Fatal("turn not advanced")
	}
	s.move(r, "bobby", 0, i, "flag")
	if !b.Cells[i].Flag || b.Revision != 1 {
		t.Fatal("stale move changed state")
	}
	s.move(r, "bobby", 1, i, "flag")
	if b.Cells[i].Flag || r.Turn != 0 {
		t.Fatal("relay flag not removed")
	}
}
func TestCoop(t *testing.T) {
	s := testService(t)
	r := startRoom(t, s, "coop")
	if r.Boards["alice"] != r.Boards["bobby"] {
		t.Fatal("not shared")
	}
	playSafe(t, s, r, "bobby")
	if r.Winner != "Team" || len(s.data.Scores) != 2 {
		t.Fatal("team scores missing")
	}
}
func TestSurvival(t *testing.T) {
	s := testService(t)
	r := startRoom(t, s, "survival")
	playSafe(t, s, r, "alice")
	if len(r.Stages["alice"]) != 3 || r.Winner != "alice" || len(s.data.Scores) != 1 {
		t.Fatal("survival stages")
	}
	for i, st := range s.data.Scores[0].Stages {
		if st.Difficulty != i || !game.Verify(st.Difficulty, st.Seed, st.Moves) {
			t.Fatal("stage replay")
		}
	}
}
func TestDailyAndCloud(t *testing.T) {
	s := testService(t)
	command(t, s, "alice", "create\tdaily\t1\t1")
	r := roomFor(s, "alice")
	r.Started = s.now().Add(-time.Second)
	playSafe(t, s, r, "alice")
	if s.dailyStatus("alice") != "daily\tcompleted\n" {
		t.Fatal("daily not complete")
	}
	seed := r.Seed
	command(t, s, "alice", "leave")
	if !strings.HasPrefix(s.Command("alice", "ip", "create\tdaily\t1\t1"), "error\t") {
		t.Fatal("duplicate daily")
	}
	command(t, s, "bobby", "create\tdaily\t1\t1")
	if roomFor(s, "bobby").Seed != seed {
		t.Fatal("daily differs")
	}
	b := make([]byte, maxCloud)
	copy(b, "MSP\x02")
	h := uint32(2166136261)
	for _, v := range b[:len(b)-4] {
		h = (h ^ uint32(v)) * 16777619
	}
	binary.LittleEndian.PutUint32(b[len(b)-4:], h)
	value := hex.EncodeToString(b)
	command(t, s, "alice", "cloud_put\t"+value)
	if command(t, s, "alice", "cloud_get") != "cloud\t"+value+"\n" {
		t.Fatal("cloud mismatch")
	}
	if !strings.HasPrefix(s.Command("carol", "ip", "cloud_get"), "error\t") {
		t.Fatal("cloud leaked")
	}
}
func TestQuickMatchAndCountdown(t *testing.T) {
	s := testService(t)
	command(t, s, "alice", "quick\tduel\t0")
	command(t, s, "bobby", "quick\tduel\t0")
	r := roomFor(s, "alice")
	if roomFor(s, "bobby") != r {
		t.Fatal("quick match failed")
	}
	out := command(t, s, "alice", "start")
	if !strings.Contains(out, "countdown\t3") {
		t.Fatal("no countdown")
	}
	if !strings.HasPrefix(s.move(r, "alice", 0, 0, "flag"), "error\t") {
		t.Fatal("early move")
	}
}

func TestSpectatorAndDeparture(t *testing.T) {
	s := testService(t)
	r := startRoom(t, s, "race")
	command(t, s, "carol", "watch\t"+r.ID)
	command(t, s, "carol", "watch_player\tbobby")
	b := r.Boards["bobby"]
	i := -1
	for j, c := range b.Cells {
		if !c.Open {
			i = j
			break
		}
	}
	s.move(r, "bobby", b.Revision, i, "flag")
	out := command(t, s, "carol", "state")
	if !strings.Contains(out, b.Visible()) {
		t.Fatal("spectator not following selected player")
	}
	command(t, s, "bobby", "leave")
	if r.Phase != "playing" {
		t.Fatal("remaining racer cannot continue")
	}
}
