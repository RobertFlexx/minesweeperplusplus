package service

import (
	"fmt"
	"minesweeperplusplus/online/internal/game"
	"os"
	"path/filepath"
	"strings"
	"testing"
	"time"
)

func TestJournalRecoveryAndBackup(t *testing.T) {
	s := testService(t)
	command(t, s, "", "register\tnew_user\tcorrect-password")
	r := startRoom(t, s, "race")
	playSafe(t, s, r, "alice")
	files, err := journalFiles(s.path)
	if err != nil || len(files) != 2 {
		t.Fatalf("journal: %v %v", files, err)
	}
	old, err := load(s.path)
	if err != nil || len(old.Scores) != 0 {
		t.Fatal("unexpected checkpoint")
	}
	recovered, err := New(s.path)
	if err != nil {
		t.Fatal(err)
	}
	if len(recovered.data.Scores) != 1 || recovered.data.Accounts["new_user"].Name != "new_user" {
		t.Fatal("missing transaction")
	}
	files, err = journalFiles(s.path)
	if err != nil || len(files) != 0 {
		t.Fatal("checkpoint did not clear journal")
	}
	backup := filepath.Join(t.TempDir(), "backup.json")
	if err = recovered.Backup(backup); err != nil {
		t.Fatal(err)
	}
	if err = recovered.Backup(backup); err == nil {
		t.Fatal("overwrote backup")
	}
	restored, err := New(backup)
	if err != nil {
		t.Fatal(err)
	}
	if len(restored.data.Scores) != 1 || !strings.HasPrefix(command(t, restored, "", "login\tnew_user\tcorrect-password"), "auth\t") {
		t.Fatal("restore failed")
	}
}

func TestJournalCorruptionAndGap(t *testing.T) {
	for _, gap := range []bool{false, true} {
		t.Run(fmt.Sprint(gap), func(t *testing.T) {
			s := testService(t)
			a := s.data.Accounts["alice"]
			if err := s.commit(transaction{Accounts: map[string]Account{"alice": a}}); err != nil {
				t.Fatal(err)
			}
			if err := s.commit(transaction{Accounts: map[string]Account{"alice": a}}); err != nil {
				t.Fatal(err)
			}
			p := filepath.Join(journalDir(s.path), journalName(1))
			if gap {
				if err := os.Remove(p); err != nil {
					t.Fatal(err)
				}
			} else {
				if err := os.WriteFile(p, []byte("broken"), 0600); err != nil {
					t.Fatal(err)
				}
			}
			if _, err := New(s.path); err == nil {
				t.Fatal("accepted damaged journal")
			}
		})
	}
}

func TestCheckpointReplayIdempotent(t *testing.T) {
	s := testService(t)
	a := s.data.Accounts["alice"]
	if err := s.commit(transaction{Accounts: map[string]Account{"alice": a}}); err != nil {
		t.Fatal(err)
	}
	// Crash after replacing the checkpoint, before journal deletion.
	if err := save(s.path, s.data); err != nil {
		t.Fatal(err)
	}
	d, err := recoverDatabase(s.path)
	if err != nil || d.Sequence != 1 || d.Accounts["alice"].Name != "alice" {
		t.Fatal("duplicate replay")
	}
}

func TestIdlePlayerForfeit(t *testing.T) {
	s := testService(t)
	r := startRoom(t, s, "duel")
	now := s.now().Add(90 * time.Second)
	s.now = func() time.Time { return now }
	command(t, s, "alice", "state")
	now = now.Add(40 * time.Second)
	s.Maintain()
	if r.Phase != "ended" || r.Winner != "alice" || s.membership["bobby"] != "" {
		t.Fatal("idle player not removed")
	}
}

func TestMoveLimitEndsGame(t *testing.T) {
	s := testService(t)
	command(t, s, "alice", "create\tranked\t0\t1")
	r := roomFor(s, "alice")
	r.Started = s.now().Add(-time.Second)
	b := r.Boards["alice"]
	b.Moves = make([]game.Move, game.MaxMoves-1)
	i := 0
	for b.Cells[i].Open {
		i++
	}
	s.move(r, "alice", b.Revision, i, "flag")
	if r.Phase != "ended" || b.Phase != "lost" {
		t.Fatal("move limit left room stuck")
	}
}

func TestAdminResetAndDisable(t *testing.T) {
	s := testService(t)
	out := command(t, s, "", "register\tnew_user\tcorrect-password")
	token := strings.Split(out, "\t")[1]
	if _, err := s.Admin("disable", "new_user"); err != nil {
		t.Fatal(err)
	}
	if !strings.HasPrefix(s.Command(token, "ip", "rooms"), "error\t") || !strings.HasPrefix(s.Command("", "ip", "login\tnew_user\tcorrect-password"), "error\t") {
		t.Fatal("disabled account accepted")
	}
	if _, err := s.Admin("enable", "new_user"); err != nil {
		t.Fatal(err)
	}
	pw, err := s.Admin("reset-password", "new_user")
	if err != nil || len(pw) != 40 {
		t.Fatal("reset failed")
	}
	if !strings.HasPrefix(s.Command("", "ip", "login\tnew_user\tcorrect-password"), "error\t") {
		t.Fatal("old password accepted")
	}
	command(t, s, "", "login\tnew_user\t"+pw)
}

func BenchmarkStorageAccountWrite(b *testing.B) {
	for _, journal := range []bool{false, true} {
		b.Run(fmt.Sprintf("journal=%v", journal), func(b *testing.B) {
			s, err := New(filepath.Join(b.TempDir(), "db.json"))
			if err != nil {
				b.Fatal(err)
			}
			for i := 0; i < 1000; i++ {
				n := fmt.Sprintf("user%d", i)
				s.data.Accounts[n] = Account{Name: n, Salt: strings.Repeat("0", 32), Hash: strings.Repeat("0", 64), Cloud: strings.Repeat("0", maxCloud*2)}
			}
			if err = s.checkpoint(); err != nil {
				b.Fatal(err)
			}
			a := s.data.Accounts["user0"]
			b.ResetTimer()
			b.ReportAllocs()
			for i := 0; i < b.N; i++ {
				a.Daily = fmt.Sprint(i)
				if journal {
					err = s.commit(transaction{Accounts: map[string]Account{"user0": a}})
					if s.data.Sequence-s.checkpointSeq >= checkpointEvery {
						if e := s.checkpoint(); e != nil {
							b.Fatal(e)
						}
					}
				} else {
					s.data.Accounts["user0"] = a
					err = save(s.path, s.data)
				}
				if err != nil {
					b.Fatal(err)
				}
			}
		})
	}
}

func TestChangePassword(t *testing.T) {
	s := testService(t)
	out := command(t, s, "", "register\tnew_user\tcorrect-password")
	token := strings.Split(out, "\t")[1]
	if !strings.HasPrefix(s.Command(token, "ip", "change_password\twrong-password\tnew-correct-password"), "error\t") {
		t.Fatal("incorrect password accepted")
	}
	if got := command(t, s, token, "change_password\tcorrect-password\tnew-correct-password"); got != okResponsePassword {
		t.Fatal(got)
	}
	if s.Command(token, "ip", "rooms") != "error\tSign in first\n" {
		t.Fatal("session not revoked")
	}
	if !strings.HasPrefix(s.Command("", "ip", "login\tnew_user\tcorrect-password"), "error\t") {
		t.Fatal("old password accepted")
	}
	command(t, s, "", "login\tnew_user\tnew-correct-password")
}
