package service

import (
	"encoding/binary"
	"fmt"
	"os"
	"strings"
	"sync"
	"testing"
	"time"
)

func TestCountdownHidesClues(t *testing.T) {
	s := testService(t)
	out := command(t, s, "alice", "create\tranked\t0\t1")
	if !strings.Contains(out, strings.Repeat(".", 81)+"\n") || !strings.Contains(out, "player\talice\t0%\tready") {
		t.Fatal(out)
	}
	r := roomFor(s, "alice")
	r.Started = s.now().Add(-time.Second)
	if !strings.Contains(command(t, s, "alice", "state"), r.Boards["alice"].Visible()) {
		t.Fatal("board hidden after start")
	}
}

func TestSessionDevicesAndExpiry(t *testing.T) {
	s := testService(t)
	first := strings.Split(command(t, s, "", "register\tnew_user\tcorrect-password"), "\t")[1]
	second := strings.Split(command(t, s, "", "login\tnew_user\tcorrect-password"), "\t")[1]
	if first == second {
		t.Fatal("token reused")
	}
	// Each device keeps its own session, up to the device limit.
	command(t, s, first, "rooms")
	for i := 1; i < maxDeviceSessions; i++ {
		command(t, s, "", "login\tnew_user\tcorrect-password")
	}
	if s.Command(first, "ip", "rooms") != "error\tSign in first\n" {
		t.Fatal("oldest device kept beyond the limit")
	}
	command(t, s, second, "rooms")
	// Expiration is enforced even between periodic cleanup runs.
	s.sessions[tokenKey(second)] = session{"new_user", s.now()}
	if s.Command(second, "ip", "rooms") != "error\tSign in first\n" {
		t.Fatal("expired token accepted")
	}
	s.SetRegistration(false)
	if s.Command("", "ip", "register\tother_user\tcorrect-password") != "error\tRegistration closed\n" {
		t.Fatal("registration open")
	}
}

func TestFailedScoreWriteRetried(t *testing.T) {
	s := testService(t)
	path := s.path
	command(t, s, "alice", "create\tranked\t0\t1")
	r := roomFor(s, "alice")
	r.Started = s.now().Add(-time.Second)
	// Renaming a temporary file over a directory fails.
	s.path = t.TempDir()
	playSafe(t, s, r, "alice")
	if r.Saved || len(s.data.Scores) != 0 || r.NextSave.IsZero() {
		t.Fatal("failed commit not rolled back")
	}
	if s.Command("alice", "ip", "leave") != "error\tScore not saved; try again\n" {
		t.Fatal("unsaved room was discarded")
	}
	s.path = path
	now := s.now().Add(time.Minute)
	s.now = func() time.Time { return now }
	s.Maintain()
	if !r.Saved || len(s.data.Scores) != 1 {
		t.Fatal("retry did not commit")
	}
	command(t, s, "alice", "leave")
	if _, e := os.Stat(path); e != nil {
		t.Fatal(e)
	}
}

func TestCloudValidation(t *testing.T) {
	b := make([]byte, maxCloud)
	copy(b, "MSP\x02")
	binary.LittleEndian.PutUint32(b[20+40*12+12:], 2)
	h := uint32(2166136261)
	for _, v := range b[:len(b)-4] {
		h = (h ^ uint32(v)) * 16777619
	}
	binary.LittleEndian.PutUint32(b[len(b)-4:], h)
	if validSave(b) {
		t.Fatal("invalid daily flag accepted")
	}
}

func TestConcurrentRooms(t *testing.T) {
	s := testService(t)
	for i := 0; i < 32; i++ {
		n := fmt.Sprintf("player%d", i)
		s.data.Accounts[n] = Account{Name: n}
		s.sessions[tokenKey(n)] = session{n, s.now().Add(time.Hour)}
	}
	var wg sync.WaitGroup
	for i := 0; i < 32; i++ {
		wg.Add(1)
		go func(i int) {
			defer wg.Done()
			n := fmt.Sprintf("player%d", i)
			for _, c := range []string{"create\trace\t0\t0", "state", "rooms", "leave"} {
				if out := s.Command(n, "ip", c); strings.HasPrefix(out, "error\t") {
					t.Errorf("%s: %s", c, out)
				}
			}
		}(i)
	}
	wg.Wait()
	if len(s.rooms) != 0 || len(s.membership) != 0 {
		t.Fatal("room leak")
	}
}

func TestRetentionPreservesLeaders(t *testing.T) {
	scores := make([]Score, 0, maxScores+20)
	for i := 0; i < maxScores+10; i++ {
		scores = append(scores, Score{Name: fmt.Sprintf("u%d", i), Mode: "ranked", Difficulty: 0, MS: int64(i + 1)})
	}
	scores = append(scores, Score{Name: "other", Mode: "relay", Difficulty: 2, MS: 99999})
	out := retainScores(scores, "2026-12-08")
	if len(out) != maxScores {
		t.Fatal(len(out))
	}
	found, leader := false, false
	for _, s := range out {
		if s.Name == "other" {
			found = true
		}
		if s.Name == "u0" {
			leader = true
		}
	}
	if !found || !leader {
		t.Fatal("leading score evicted")
	}
}
