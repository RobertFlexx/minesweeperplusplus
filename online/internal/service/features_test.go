package service

import (
	"context"
	"fmt"
	"strconv"
	"strings"
	"testing"
	"time"
)

func lineValue(t *testing.T, out, key string) string {
	t.Helper()
	for _, l := range strings.Split(out, "\n") {
		if v, ok := strings.CutPrefix(l, key+"\t"); ok {
			return v
		}
	}
	t.Fatalf("no %s line in %q", key, out)
	return ""
}

func versionOf(t *testing.T, out string) string { return lineValue(t, out, "version") }

func around(w, h, i int) []int {
	var out []int
	for dy := -1; dy <= 1; dy++ {
		for dx := -1; dx <= 1; dx++ {
			x, y := i%w+dx, i/w+dy
			if (dx != 0 || dy != 0) && x >= 0 && y >= 0 && x < w && y < h {
				out = append(out, y*w+x)
			}
		}
	}
	return out
}

func waitAsync(s *Service, ctx context.Context, n, since string) <-chan string {
	ch := make(chan string, 1)
	go func() { ch <- s.CommandContext(ctx, n, "ip", "wait\t"+since) }()
	return ch
}

func TestWaitPushesChanges(t *testing.T) {
	s := testService(t)
	s.waitHold = 300 * time.Millisecond
	v := versionOf(t, command(t, s, "alice", "create\trace\t0\t0"))
	r := roomFor(s, "alice")
	// A stale version is answered at once.
	if out := command(t, s, "alice", "wait\t999999"); !strings.Contains(out, "room\t"+r.ID) {
		t.Fatal(out)
	}
	ch := waitAsync(s, context.Background(), "alice", v)
	time.Sleep(50 * time.Millisecond)
	select {
	case out := <-ch:
		t.Fatal("returned before any change:", out)
	default:
	}
	command(t, s, "bobby", "join\t"+r.ID)
	select {
	case out := <-ch:
		if !strings.Contains(out, "player\tbobby") {
			t.Fatal(out)
		}
	case <-time.After(time.Second):
		t.Fatal("join did not wake the waiting host")
	}
	// Nothing changes: the hold expires with the same state.
	v = versionOf(t, command(t, s, "alice", "state"))
	start := time.Now()
	if out := command(t, s, "alice", "wait\t"+v); versionOf(t, out) != v || time.Since(start) < 250*time.Millisecond {
		t.Fatal("hold did not wait", out)
	}
	// A cancelled request stops waiting.
	ctx, cancel := context.WithCancel(context.Background())
	ch = waitAsync(s, ctx, "alice", v)
	cancel()
	select {
	case <-ch:
	case <-time.After(time.Second):
		t.Fatal("cancelled wait kept running")
	}
	// Reads do not wake waiters; actions do.
	ch = waitAsync(s, context.Background(), "alice", v)
	command(t, s, "bobby", "state")
	command(t, s, "bobby", "profile\talice")
	select {
	case <-ch:
		t.Fatal("a read woke the room")
	case <-time.After(50 * time.Millisecond):
	}
	command(t, s, "bobby", "chat\thello")
	if out := <-ch; !strings.Contains(out, "chat\tbobby: hello") {
		t.Fatal(out)
	}
}

func TestWaitAfterCountdown(t *testing.T) {
	s := testService(t)
	start := command(t, s, "alice", "create\tranked\t0\t1")
	v := versionOf(t, start)
	r := roomFor(s, "alice")
	// No requests are in flight when the countdown expires.
	s.now = func() time.Time { return r.Started }
	ctx, cancel := context.WithTimeout(context.Background(), time.Second)
	defer cancel()
	out := s.CommandContext(ctx, "alice", "ip", "wait\t"+v)
	if !strings.Contains(out, "countdown\t0\n") || versionOf(t, out) == v {
		t.Fatalf("countdown hid the playable board: %q", out)
	}
	if versionOf(t, command(t, s, "alice", "state")) != versionOf(t, out) {
		t.Fatal("countdown changed the room version twice")
	}
}

func TestWaitReusesOnlyAnUnchangedVisibleBoard(t *testing.T) {
	s := testService(t)
	command(t, s, "alice", "create\trace\t2\t0")
	r := roomFor(s, "alice")
	command(t, s, "bobby", "join\t"+r.ID)
	command(t, s, "carol", "watch\t"+r.ID)
	start := command(t, s, "alice", "start")
	if strings.Contains(start, "boardid\t") {
		t.Fatal("a hidden board was marked reusable")
	}
	r.Started = s.now().Add(-time.Second)
	out := command(t, s, "alice", "state")
	id := lineValue(t, out, "boardid")
	wait := "wait\t" + versionOf(t, out)
	flagMine := func(name string) {
		b := r.Boards[name]
		for i, c := range b.Cells {
			if c.Mine {
				command(t, s, name, fmt.Sprintf("move\t%s\t%d\t%d\tflag", r.ID, b.Revision, i))
				return
			}
		}
		t.Fatal("board has no mines")
	}
	flagMine("bobby")
	full := command(t, s, "alice", wait)
	short := command(t, s, "alice", wait+"\t"+id)
	t.Logf("Expert race: %d bytes full, %d bytes with an unchanged board", len(full), len(short))
	if !strings.Contains(full, "board\t") || strings.Contains(short, "board\t") ||
		!strings.Contains(short, "elapsed\t1000\n") || !strings.Contains(short, "player\tbobby\t") ||
		len(short) >= len(full)-len(r.Boards["alice"].Cells) {
		t.Fatal("wrong wait response", short)
	}
	// Changing the watched player must send that player's board, even
	// when both boards have the same revision.
	command(t, s, "carol", "watch_player\tbobby")
	flagMine("alice")
	updated := command(t, s, "alice", wait+"\t"+id)
	if !strings.Contains(updated, "board\t") || lineValue(t, updated, "boardid") == id {
		t.Fatal("changed board omitted", updated)
	}
	other := command(t, s, "carol", wait+"\t"+lineValue(t, updated, "boardid"))
	if !strings.Contains(other, "board\t") || !strings.Contains(other, "view\tbobby\t1") {
		t.Fatal("wrong spectator board", other)
	}
	playSafe(t, s, r, "alice")
	command(t, s, "alice", "rematch")
	r.Started = s.now().Add(-time.Second)
	next := command(t, s, "alice", wait+"\t"+lineValue(t, updated, "boardid"))
	if !strings.Contains(next, "board\t") || lineValue(t, next, "boardid") == lineValue(t, updated, "boardid") {
		t.Fatal("rematch reused a previous board", next)
	}
}

func TestKickAndBan(t *testing.T) {
	s := testService(t)
	command(t, s, "alice", "create\trace\t0\t0")
	r := roomFor(s, "alice")
	command(t, s, "bobby", "join\t"+r.ID)
	v := versionOf(t, command(t, s, "bobby", "state"))
	ch := waitAsync(s, context.Background(), "bobby", v)
	if !strings.HasPrefix(s.Command("bobby", "ip", "kick\talice"), "error\t") {
		t.Fatal("guest kicked the host")
	}
	command(t, s, "alice", "kick\tbobby")
	if out := <-ch; out != "error\tThe host removed you from the room\n" {
		t.Fatal(out)
	}
	if s.Command("bobby", "ip", "state") != "error\tNo room\n" {
		t.Fatal("removal reported twice")
	}
	if out := s.Command("bobby", "ip", "join\t"+r.ID); !strings.Contains(out, "removed you") {
		t.Fatal(out)
	}
}

func TestBatchedMoves(t *testing.T) {
	s := testService(t)
	command(t, s, "alice", "create\tranked\t1\t1")
	r := roomFor(s, "alice")
	r.Started = s.now().Add(-time.Second)
	b := r.Boards["alice"]
	// flag every mine around a clue, then chord it, in one batch
	clue := -1
	for i, c := range b.Cells {
		if !c.Open || c.Count == 0 {
			continue
		}
		for _, n := range around(b.W, b.H, i) {
			if !b.Cells[n].Mine && !b.Cells[n].Open {
				clue = i
				break
			}
		}
		if clue >= 0 {
			break
		}
	}
	if clue < 0 {
		t.Fatal("no open clue with an unopened safe neighbor")
	}
	var list []string
	for _, n := range around(b.W, b.H, clue) {
		if b.Cells[n].Mine {
			list = append(list, fmt.Sprintf("%d:f", n))
		}
	}
	list = append(list, fmt.Sprintf("%d:c", clue))
	before := b.Opened
	out := command(t, s, "alice", fmt.Sprintf("moves\t%s\t%d\t%s", r.ID, b.Revision, strings.Join(list, ",")))
	if strings.Contains(out, "Board changed") || b.Flags != len(list)-1 || b.Phase != "playing" || b.Opened <= before {
		t.Fatalf("batch not applied: flags %d opened %d->%d %s", b.Flags, before, b.Opened, out)
	}
	for _, bad := range []string{"", "1", "1:x", "a:o", strings.Repeat("0:f,", maxBatch) + "0:f"} {
		if !strings.HasPrefix(s.Command("alice", "ip", fmt.Sprintf("moves\t%s\t%d\t%s", r.ID, b.Revision, bad)), "error\t") {
			t.Fatal("accepted", bad)
		}
	}
}

func TestBatchOnSharedBoard(t *testing.T) {
	s := testService(t)
	r := startRoom(t, s, "coop")
	b := r.Boards["alice"]
	rev := b.Revision
	var mines []int
	for i, c := range b.Cells {
		if c.Mine {
			mines = append(mines, i)
		}
	}
	command(t, s, "bobby", fmt.Sprintf("move\t%s\t%d\t%d\tflag", r.ID, rev, mines[0]))
	// alice's batch predates bobby's flag: that toggle is refused, the other lands
	out := command(t, s, "alice", fmt.Sprintf("moves\t%s\t%d\t%d:f,%d:f", r.ID, rev, mines[0], mines[1]))
	if !strings.Contains(out, "Board changed") || !b.Cells[mines[0]].Flag || !b.Cells[mines[1]].Flag {
		t.Fatal("stale part of batch handled wrongly", out)
	}
}

// finishRated plays a rated duel or race that alice wins.
func finishRated(t *testing.T, s *Service, mode string, others ...string) *Room {
	t.Helper()
	command(t, s, "alice", "create\t"+mode+"\t0\t0\t1")
	r := roomFor(s, "alice")
	for _, n := range others {
		command(t, s, n, "join\t"+r.ID)
	}
	command(t, s, "alice", "start")
	r.Started = s.now().Add(-time.Second)
	playSafe(t, s, r, "alice")
	return r
}

func TestRatedDuel(t *testing.T) {
	s := testService(t)
	r := finishRated(t, s, "duel", "bobby")
	if !r.Saved || r.Match == nil || !r.Match.Rated {
		t.Fatal("rated result not saved")
	}
	a, b := s.data.Players["alice"], s.data.Players["bobby"]
	if a.Elo != 1220 || b.Elo != 1180 || a.Peak != 1220 || a.RankedWins != 1 || b.RankedLosses != 1 || a.Rated != 1 {
		t.Fatalf("elo %+v %+v", a, b)
	}
	if out := command(t, s, "bobby", "state"); !strings.Contains(out, "delta\talice\t+20") || !strings.Contains(out, "delta\tbobby\t-20") {
		t.Fatal(out)
	}
	// The same pair only moves ratings a few times a day.
	for i := 1; i < maxPairGames+1; i++ {
		command(t, s, "alice", "rematch")
		r.Started = s.now().Add(-time.Second)
		playSafe(t, s, r, "alice")
	}
	if last := r.Match.Players; last[0].Delta != 0 || last[1].Delta != 0 {
		t.Fatal("pair limit not applied", last)
	}
	if got := s.data.Players["alice"]; got.Rated != maxPairGames+1 || got.RankedWins != maxPairGames+1 {
		t.Fatalf("%+v", got)
	}
	out := command(t, s, "carol", "profile\talice")
	for _, want := range []string{"profile\talice\t", "record\tranked\t6\t0", "history\tranked\t0\t6", "\tduel\t0\t1\t2\tWon\t", "avatar\talice\t-"} {
		if !strings.Contains(out, want) {
			t.Fatalf("missing %q in %s", want, out)
		}
	}
	if strings.Count(out, "match\t") != matchPage-2 {
		t.Fatal("page size", out)
	}
	if out := command(t, s, "carol", "profile\talice\tranked\t1"); strings.Count(out, "match\t") != 0 {
		t.Fatal("second page", out)
	}
	if out := command(t, s, "carol", "scores\trating\t0"); !strings.Contains(out, "score\t1\talice\t") || !strings.Contains(out, "score\t2\tbobby\t") {
		t.Fatal(out)
	}
}

func TestLeaverPlacesLast(t *testing.T) {
	s := testService(t)
	command(t, s, "alice", "create\trace\t0\t0\t1")
	r := roomFor(s, "alice")
	command(t, s, "bobby", "join\t"+r.ID)
	command(t, s, "carol", "join\t"+r.ID)
	command(t, s, "alice", "start")
	r.Started = s.now().Add(-time.Second)
	command(t, s, "carol", "leave")
	playSafe(t, s, r, "alice")
	m := r.Match
	if m == nil || m.Players[0].Name != "alice" || m.Players[2].Name != "carol" || !m.Players[2].Left || m.Players[2].Place != 3 {
		t.Fatalf("%+v", m)
	}
	if m.Players[2].Delta >= 0 || m.Players[0].Delta <= 0 {
		t.Fatal("leaver not penalised", m.Players)
	}
	if out := command(t, s, "alice", "profile\tcarol"); !strings.Contains(out, "\t3\t3\tLeft\t") {
		t.Fatal(out)
	}
}

func TestCasualCoopRecords(t *testing.T) {
	s := testService(t)
	r := startRoom(t, s, "coop")
	playSafe(t, s, r, "alice")
	a := s.data.Players["alice"]
	if a.CasualWins != 1 || s.data.Players["bobby"].CasualWins != 1 || a.Rated != 0 || a.rating() != startElo || r.Match.Ranked {
		t.Fatalf("%+v", a)
	}
	if out := command(t, s, "bobby", "profile\talice\tcasual"); !strings.Contains(out, "\tcoop\t0\t1\t2\tWon\t") || !strings.Contains(out, "\t-\n") {
		t.Fatal(out)
	}
}

func TestQuickMatchIsRated(t *testing.T) {
	s := testService(t)
	command(t, s, "carol", "create\tduel\t0\t0")
	casual := roomFor(s, "carol")
	command(t, s, "alice", "quick\tduel\t0")
	r := roomFor(s, "alice")
	if r == casual || !r.Rated {
		t.Fatal("quick match joined a casual room or made an unrated one")
	}
	command(t, s, "bobby", "quick\tduel\t0")
	if roomFor(s, "bobby") != r {
		t.Fatal("quick match missed the rated room")
	}
	if out := command(t, s, "alice", "settings\tcoop\t0"); r.Rated || !strings.Contains(out, "rated\t0\n") {
		t.Fatal("team game kept the rated setting", out)
	}
	if !strings.HasPrefix(s.Command("alice", "ip", "rated\t1"), "error\t") {
		t.Fatal("co-op made rated")
	}
	if !strings.Contains(command(t, s, "carol", "rooms"), "listinfo\t"+casual.ID+"\t0\t0") {
		t.Fatal("listing info missing")
	}
}

func TestAvatarsAndProfiles(t *testing.T) {
	s := testService(t)
	avatar := strings.Repeat("0123456789abcdef", avatarSize/16)
	for _, bad := range []string{"", "xyz", strings.Repeat("0", avatarSize-1), strings.Repeat("G", avatarSize), strings.ToUpper(avatar)} {
		if !strings.HasPrefix(s.Command("alice", "ip", "avatar_set\t"+bad), "error\t") {
			t.Fatal("accepted avatar", bad)
		}
	}
	command(t, s, "alice", "avatar_set\t"+avatar)
	out := command(t, s, "bobby", "avatars\talice,bobby,nobody,BAD!")
	if !strings.Contains(out, "avatar\talice\t"+avatar) || !strings.Contains(out, "avatar\tbobby\t-") || strings.Contains(out, "nobody") {
		t.Fatal(out)
	}
	if !strings.HasPrefix(s.Command("bobby", "ip", "avatars\t"+strings.Repeat("abc,", maxLookups)+"abc"), "error\t") {
		t.Fatal("unbounded lookup")
	}
	command(t, s, "alice", "avatar_set\t-")
	if !strings.Contains(command(t, s, "bobby", "avatars\talice"), "avatar\talice\t-") {
		t.Fatal("avatar not cleared")
	}
	if s.Command("alice", "ip", "profile\tnobody") != "error\tPlayer not found\n" {
		t.Fatal("missing player")
	}
	a := s.data.Accounts["carol"]
	a.Disabled = true
	s.data.Accounts["carol"] = a
	if s.Command("alice", "ip", "profile\tcarol") != "error\tPlayer not found\n" {
		t.Fatal("disabled player shown")
	}
	// Status and the online count follow activity.
	command(t, s, "bobby", "create\trace\t0\t0")
	out = command(t, s, "alice", "profile\tBOBBY")
	if lineValue(t, out, "profile") == "" || !strings.Contains(out, "\tIn a lobby\n") || !strings.Contains(out, "where\t"+roomFor(s, "bobby").ID) {
		t.Fatal(out)
	}
	online := strings.Split(lineValue(t, command(t, s, "alice", "rooms"), "online"), "\t")
	if n, _ := strconv.Atoi(online[0]); n != 2 || online[1] != "1" {
		t.Fatal(online)
	}
}

func TestResultsSurviveRestart(t *testing.T) {
	s := testService(t)
	for _, n := range []string{"alice", "bobby"} {
		if err := s.commit(transaction{Accounts: map[string]Account{n: s.data.Accounts[n]}}); err != nil {
			t.Fatal(err)
		}
	}
	finishRated(t, s, "duel", "bobby")
	command(t, s, "alice", "avatar_set\t"+strings.Repeat("e", avatarSize))
	restarted, err := New(s.path)
	if err != nil {
		t.Fatal(err)
	}
	if p := restarted.data.Players["alice"]; p.Elo != 1220 || p.Avatar != strings.Repeat("e", avatarSize) || len(restarted.data.Matches) != 1 {
		t.Fatalf("%+v %d", p, len(restarted.data.Matches))
	}
}

func TestMatchRetention(t *testing.T) {
	var d disk
	for i := 0; i < maxMatches+5; i++ {
		applyTransaction(&d, transaction{Sequence: uint64(i + 1), Matches: []Match{{Time: int64(i), Mode: "race", Players: []MatchPlayer{{Name: "alice", Place: 1}}}}})
	}
	if len(d.Matches) != maxMatches || d.Matches[0].Time != 5 {
		t.Fatal(len(d.Matches), d.Matches[0].Time)
	}
	s := testService(t)
	s.data.Matches = d.Matches
	last := (maxMatches - 1) / matchPage
	out := command(t, s, "bobby", fmt.Sprintf("profile\talice\tcasual\t%d", last))
	if strings.Count(out, "match\t") != maxMatches-last*matchPage {
		t.Fatal("last page of retained history is missing", out)
	}
}

func TestEmptiedRoomStillRecordsResult(t *testing.T) {
	s := testService(t)
	command(t, s, "alice", "create\tranked\t0\t1")
	command(t, s, "alice", "leave")
	if len(s.data.Matches) != 1 || !s.data.Matches[0].Players[0].Left || s.data.Players["alice"].RankedLosses != 1 {
		t.Fatal("abandoned ranked game not recorded as a loss")
	}
}
