package service

import (
	"fmt"
	"strings"
	"sync"
	"testing"
	"time"
)

func token(t *testing.T, auth string) string {
	t.Helper()
	parts := strings.Split(strings.TrimSpace(auth), "\t")
	if len(parts) != 3 {
		t.Fatal(auth)
	}
	return parts[1]
}

func TestSessionsSurviveRestart(t *testing.T) {
	s := testService(t)
	a := token(t, command(t, s, "", "register\tnew_user\tcorrect-password"))
	b := token(t, command(t, s, "", "login\tnew_user\tcorrect-password"))
	for _, v := range s.data.Accounts["new_user"].Sessions {
		if v.Hash == a || v.Hash == b {
			t.Fatal("raw token stored")
		}
	}
	command(t, s, a, "logout")
	restarted, err := New(s.path)
	if err != nil {
		t.Fatal(err)
	}
	restarted.now = s.now
	if restarted.Command(a, "ip", "rooms") != "error\tSign in first\n" {
		t.Fatal("signed-out token revived by restart")
	}
	command(t, restarted, b, "rooms")
	command(t, restarted, b, "change_password\tcorrect-password\tnew-correct-password")
	again, err := New(s.path)
	if err != nil {
		t.Fatal(err)
	}
	if again.Command(b, "ip", "rooms") != "error\tSign in first\n" {
		t.Fatal("password change left a remembered session")
	}
}

func TestSessionRenewal(t *testing.T) {
	s := testService(t)
	a := token(t, command(t, s, "", "register\tnew_user\tcorrect-password"))
	now := s.now().Add(20 * 24 * time.Hour)
	s.now = func() time.Time { return now }
	command(t, s, a, "rooms")
	want := now.Add(sessionTTL).Unix()
	if got := s.data.Accounts["new_user"].Sessions[0].Expires; got != want {
		t.Fatalf("session not renewed: %d != %d", got, want)
	}
	now = now.Add(25 * 24 * time.Hour)
	command(t, s, a, "rooms")
	now = now.Add(sessionTTL)
	if s.Command(a, "ip", "rooms") != "error\tSign in first\n" {
		t.Fatal("idle session never expired")
	}
}

func TestLobbySettings(t *testing.T) {
	s := testService(t)
	command(t, s, "alice", "create\trace\t0\t0")
	r := roomFor(s, "alice")
	command(t, s, "bobby", "join\t"+r.ID)
	if !strings.HasPrefix(s.Command("bobby", "ip", "settings\tcoop\t1"), "error\t") {
		t.Fatal("guest changed settings")
	}
	for _, bad := range []string{"settings\tranked\t0", "settings\tdaily\t1", "settings\tcoop\t3", "settings\tcoop", "settings\tcoop\tx"} {
		if !strings.HasPrefix(s.Command("alice", "ip", bad), "error\t") {
			t.Fatal("accepted", bad)
		}
	}
	out := command(t, s, "alice", "settings\tcoop\t2")
	if r.Mode != "coop" || r.Difficulty != 2 || !strings.Contains(out, "room\t"+r.ID+"\tcoop\tlobby\t2\thost") {
		t.Fatal(out)
	}
	// Quick match follows the new settings.
	command(t, s, "carol", "quick\tcoop\t2")
	if roomFor(s, "carol") != r {
		t.Fatal("quick match missed the changed room")
	}
	if !strings.HasPrefix(s.Command("alice", "ip", "settings\tduel\t0"), "error\t") {
		t.Fatal("three players in a duel")
	}
	command(t, s, "carol", "leave")
	command(t, s, "alice", "settings\tduel\t0")
	if !strings.HasPrefix(s.Command("carol", "ip", "join\t"+r.ID), "error\t") {
		t.Fatal("third player joined a duel")
	}
	command(t, s, "alice", "start")
	if r.Boards["alice"].W != 9 || r.Mode != "duel" {
		t.Fatal("start ignored the new settings")
	}
	if !strings.HasPrefix(s.Command("alice", "ip", "settings\trace\t0"), "error\t") {
		t.Fatal("settings changed mid-game")
	}
	r.Started = s.now().Add(-time.Second)
	playSafe(t, s, r, "alice")
	command(t, s, "alice", "lobby")
	command(t, s, "alice", "settings\trelay\t1")
	command(t, s, "alice", "start")
	if r.Boards["alice"] != r.Boards["bobby"] || r.Boards["alice"].W != 16 {
		t.Fatal("lobby settings not applied to the next round")
	}
}

func TestSharedBoardConcurrentMoves(t *testing.T) {
	s := testService(t)
	r := startRoom(t, s, "coop")
	b := r.Boards["alice"]
	rev := b.Revision
	var cells []int
	for i, c := range b.Cells {
		if !c.Open && c.Mine {
			cells = append(cells, i)
		}
		if len(cells) == 2 {
			break
		}
	}
	// Both players flag different cells from the same view of the board.
	command(t, s, "alice", fmt.Sprintf("move\t%s\t%d\t%d\tflag", r.ID, rev, cells[0]))
	out := command(t, s, "bobby", fmt.Sprintf("move\t%s\t%d\t%d\tflag", r.ID, rev, cells[1]))
	if strings.Contains(out, "Board changed") || !b.Cells[cells[0]].Flag || !b.Cells[cells[1]].Flag {
		t.Fatal("independent move rejected")
	}
	// A stale toggle of a cell the partner just changed is still refused.
	out = command(t, s, "bobby", fmt.Sprintf("move\t%s\t%d\t%d\tflag", r.ID, rev, cells[0]))
	if !strings.Contains(out, "Board changed") || !b.Cells[cells[0]].Flag {
		t.Fatal("conflicting stale move applied")
	}
}

func TestRateTableFloodDoesNotLockOut(t *testing.T) {
	s := testService(t)
	now := s.now()
	for i := 0; i < 3*maxRateKeys; i++ {
		s.rates.hit(fmt.Sprintf("auth:10.%d.%d.%d", i>>16, (i>>8)&255, i&255), 12, time.Minute, now)
	}
	if len(s.rates.entries) > maxRateKeys {
		t.Fatal("limiter grew past its bound")
	}
	if s.limited("auth:203.0.113.9", 12, time.Minute) {
		t.Fatal("new client refused because the table was full")
	}
	// Unknown names do not get a per-name budget.
	s.Command("", "198.51.100.1", "login\tnobody_here\tsome-password")
	if len(s.nameRates.entries) != 0 {
		t.Fatal("tracked a name with no account")
	}
}

func TestRateKeyGroupsIPv6Networks(t *testing.T) {
	cases := map[string]string{
		"203.0.113.7:1234":                "203.0.113.7",
		"203.0.113.7":                     "203.0.113.7",
		"[2001:db8:1:2:aaaa::1]:443":      "2001:db8:1:2::/64",
		"2001:db8:1:2:ffff:ffff:ffff:fff": "2001:db8:1:2::/64",
		"::ffff:198.51.100.4":             "198.51.100.4",
		"not-an-ip":                       "not-an-ip",
	}
	for in, want := range cases {
		if got := rateKey(in); got != want {
			t.Errorf("%s: %s != %s", in, got, want)
		}
	}
}

func TestDailyCompletionMigrated(t *testing.T) {
	s := testService(t)
	day := s.now().UTC().Format("2006-01-02")
	a := s.data.Accounts["alice"]
	a.Daily = day
	s.data.Accounts["alice"] = a
	s.data.Scores = []Score{{Name: "alice", Mode: "daily", Day: day, Difficulty: 1, Generator: 2, MS: 1000}}
	if err := s.checkpoint(); err != nil {
		t.Fatal(err)
	}
	restarted, err := New(s.path)
	if err != nil {
		t.Fatal(err)
	}
	restarted.now = s.now
	if restarted.dailyStatus("alice") != "daily\tcompleted\n" || restarted.dailyStatus("bobby") != "daily\tready\n" {
		t.Fatal("daily completion lost")
	}
}

func TestCheckpointDuringTraffic(t *testing.T) {
	s := testService(t)
	var wg sync.WaitGroup
	stop := make(chan struct{})
	wg.Add(1)
	go func() {
		defer wg.Done()
		for {
			select {
			case <-stop:
				return
			default:
				if err := s.checkpointConcurrently(); err != nil {
					t.Error(err)
					return
				}
			}
		}
	}()
	for i := 0; i < 300; i++ {
		s.mu.Lock()
		a := s.data.Accounts["alice"]
		a.Daily = fmt.Sprint(i)
		err := s.commit(transaction{Accounts: map[string]Account{"alice": a}})
		s.mu.Unlock()
		if err != nil {
			t.Fatal(err)
		}
	}
	close(stop)
	wg.Wait()
	d, err := recoverDatabase(s.path)
	if err != nil || d.Accounts["alice"].Daily != "299" || d.Sequence != s.data.Sequence {
		t.Fatal("checkpoint lost transactions", err)
	}
}
