package service

import (
	"crypto/hmac"
	"crypto/sha256"
	"encoding/binary"
	"encoding/hex"
	"fmt"
	"minesweeperplusplus/online/internal/game"
	"sort"
	"strconv"
	"strings"
	"time"
)

// roomModes can be chosen in a lobby. Ranked and daily rooms start at once.
var roomModes = []string{"race", "duel", "coop", "relay", "survival"}

// clicks per moves request
const maxBatch = 16

func capacity(mode string) int {
	if mode == "duel" {
		return 2
	}
	return 8
}

type Room struct {
	ID, Owner, Mode, Phase, Day string
	Difficulty                  int
	Private, Rated              bool
	Seed                        uint64
	Players, Watchers           []string
	Boards                      map[string]*game.Board
	Turn, RevisionBase          int
	Winner                      string
	Chat                        []string
	Started, Updated, Ended     time.Time
	Stages                      map[string][]Stage
	WatchTargets                map[string]string
	Saved                       bool
	NextSave                    time.Time
	Scores                      []Score
	Seen                        map[string]time.Time
	// players at the start, progress of those who left, and the unsaved result
	Roster []string
	Left   map[string]int
	Match  *Match
	Banned map[string]bool
	// Version counts changes; waiting requests sleep on changed.
	Version   uint64
	changed   chan struct{}
	countdown bool
}

// touch bumps Version and wakes waiting requests.
func (r *Room) touch() {
	r.Version++
	if r.changed != nil {
		close(r.changed)
		r.changed = nil
	}
}

// Revealing the starting board is a change even if nobody has moved. Advance
// the version once, whether a wait spans the deadline or arrives just after it.
func (r *Room) updateCountdown(now time.Time) {
	if r.countdown && r.Phase == "playing" && !now.Before(r.Started) {
		r.countdown = false
		r.touch()
	}
}

func (s *Service) create(n, m string, d int, private, rated bool) string {
	if len(s.rooms) >= maxRooms {
		return fail("Room limit reached")
	}
	id, e := randomHex(4)
	if e != nil {
		return fail("Server error")
	}
	id = strings.ToUpper(id)
	if s.rooms[id] != nil {
		return fail("Try again")
	}
	r := &Room{ID: id, Owner: n, Mode: m, Difficulty: d, Private: private, Rated: rated && ratedMode(m), Phase: "lobby", Players: []string{n}, Updated: s.now(), Seen: map[string]time.Time{n: s.now()}}
	if m == "daily" {
		r.Difficulty = 1
		r.Private = true
	}
	if m == "ranked" {
		r.Private = true
	}
	s.rooms[id] = r
	s.membership[n] = id
	if m == "daily" || m == "ranked" {
		res := s.start(r, n)
		if strings.HasPrefix(res, "error\t") {
			delete(s.rooms, id)
			delete(s.membership, n)
		}
		return res
	}
	return s.snapshot(r, n)
}
func (s *Service) join(n, id string, watch bool) string {
	r := s.rooms[id]
	if r == nil || r.Phase == "ended" {
		return fail("Room not found")
	}
	if r.Banned[n] {
		return fail("The host removed you from this room")
	}
	if watch {
		if len(r.Watchers) >= 16 || r.Mode == "daily" || r.Mode == "ranked" {
			return fail("Spectating unavailable")
		}
		r.Watchers = append(r.Watchers, n)
	} else {
		if r.Phase != "lobby" || len(r.Players) >= capacity(r.Mode) {
			return fail("Room is full or started")
		}
		r.Players = append(r.Players, n)
	}
	s.membership[n] = id
	if r.Seen == nil {
		r.Seen = map[string]time.Time{}
	}
	r.Seen[n] = s.now()
	r.Updated = s.now()
	r.touch()
	return s.snapshot(r, n)
}
func (s *Service) leave(r *Room, n string) {
	delete(s.membership, n)
	delete(r.Seen, n)
	r.touch()
	if contains(r.Watchers, n) {
		r.Watchers = remove(r.Watchers, n)
		delete(r.WatchTargets, n)
		return
	}
	if r.Phase == "playing" && contains(r.Roster, n) {
		// Leaving a live round counts as a loss at the progress reached.
		if r.Left == nil {
			r.Left = map[string]int{}
		}
		r.Left[n] = r.progress(n)
	}
	turnName := ""
	if len(r.Players) > 0 {
		turnName = r.Players[r.Turn%len(r.Players)]
	}
	r.Players = remove(r.Players, n)
	delete(r.WatchTargets, n)
	for watcher, target := range r.WatchTargets {
		if target == n {
			delete(r.WatchTargets, watcher)
		}
	}
	if len(r.Players) > 0 {
		r.Turn %= len(r.Players)
		for i, p := range r.Players {
			if p == turnName {
				r.Turn = i
				break
			}
		}
	}
	if len(r.Players) == 0 {
		if r.Phase == "playing" {
			s.end(r, "Abandoned")
		}
		for _, w := range r.Watchers {
			delete(s.membership, w)
		}
		delete(s.rooms, r.ID)
		s.orphanResults(r)
		return
	}
	if r.Owner == n {
		r.Owner = r.Players[0]
	}
	if r.Phase == "playing" {
		switch r.Mode {
		case "coop", "relay":
			s.end(r, "Abandoned")
		case "duel":
			s.end(r, r.Players[0])
		default:
			delete(r.Boards, n)
			delete(r.Stages, n)
			active := false
			for _, p := range r.Players {
				if b := r.Boards[p]; b != nil && b.Phase == "playing" {
					active = true
					break
				}
			}
			if !active {
				s.end(r, "No winner")
			}
		}
	}
	r.Updated = s.now()
}

// orphanResults keeps retrying the results of a room nobody is left in.
func (s *Service) orphanResults(r *Room) {
	if s.persistScores(r); r.unsaved() {
		s.orphans = append(s.orphans, r)
	}
}

func (s *Service) start(r *Room, n string) string {
	if r.Mode == "duel" && len(r.Players) != 2 {
		return fail("A duel needs exactly two players")
	}
	day := s.now().UTC().Format("2006-01-02")
	seed, e := randomHex(8)
	if e != nil {
		return fail("Server error")
	}
	raw, _ := hex.DecodeString(seed)
	r.Seed = binary.LittleEndian.Uint64(raw)
	if r.Mode == "daily" {
		a := s.data.Accounts[n]
		if a.Daily == day {
			return fail("Daily attempt already used")
		}
		mac := hmac.New(sha256.New, []byte(s.data.Secret))
		mac.Write([]byte(day))
		r.Seed = binary.LittleEndian.Uint64(mac.Sum(nil))
		a.Daily = day
		if s.commit(transaction{Accounts: map[string]Account{n: a}}) != nil {
			return fail("Could not save daily attempt")
		}
		r.Day = day
	}
	if !resetRound(r) {
		return fail("Create a new room")
	}
	r.Boards = map[string]*game.Board{}
	r.Stages = map[string][]Stage{}
	r.Roster = append([]string(nil), r.Players...)
	for _, p := range r.Players {
		if (r.Mode == "coop" || r.Mode == "relay") && r.Boards[r.Players[0]] != nil {
			r.Boards[p] = r.Boards[r.Players[0]]
		} else {
			r.Boards[p] = game.New(r.Difficulty, r.Seed)
			r.Boards[p].Revision = r.RevisionBase
		}
	}
	r.Updated = s.now()
	r.Started = r.Updated.Add(3 * time.Second)
	r.countdown = true
	r.Phase = "playing"
	return s.snapshot(r, n)
}

func (s *Service) playable(r *Room, n string) (*game.Board, string) {
	if r.Phase != "playing" || !contains(r.Players, n) {
		return nil, "Game is not playable"
	}
	if s.now().Before(r.Started) {
		return nil, "Wait for the countdown"
	}
	b := r.Boards[n]
	if b == nil || b.Phase != "playing" {
		return nil, "Board unavailable"
	}
	return b, ""
}

func (s *Service) move(r *Room, n string, rev, i int, kind string) string {
	b, err := s.playable(r, n)
	if err != "" {
		return fail(err)
	}
	// stale but unaffected moves are fine, so shared-board clicks aren't bounced
	if b.Revision != rev && !b.Unchanged(rev, i, kind) {
		return s.snapshot(r, n) + "notice\tBoard changed; try again\n"
	}
	if r.Mode == "relay" && r.Players[r.Turn] != n {
		return fail("Wait for your turn")
	}
	notice, e := s.apply(r, n, b, i, kind)
	if e != "" {
		return fail(e)
	}
	s.persistScores(r)
	return s.snapshot(r, n) + notice
}

var moveKinds = map[string]string{"o": "open", "f": "flag", "c": "chord"}

// moves applies a batch of clicks sent from revision rev. Earlier clicks in the
// batch count as seen, so "flag, then chord next to it" works.
func (s *Service) moves(r *Room, n string, rev int, list string) string {
	items := strings.Split(list, ",")
	if len(items) == 0 || len(items) > maxBatch {
		return fail("Invalid move")
	}
	type click struct {
		cell int
		kind string
	}
	clicks := make([]click, 0, len(items))
	for _, it := range items {
		cell, kind, ok := strings.Cut(it, ":")
		i, e := strconv.Atoi(cell)
		if !ok || e != nil || moveKinds[kind] == "" {
			return fail("Invalid move")
		}
		clicks = append(clicks, click{i, moveKinds[kind]})
	}
	b, err := s.playable(r, n)
	if err != "" {
		return fail(err)
	}
	own, stale, notice := len(b.Moves), false, ""
	for _, c := range clicks {
		// stop when the round ends, a survival stage changes or a relay turn passes
		if r.Phase != "playing" || r.Boards[n] != b || b.Phase != "playing" || (r.Mode == "relay" && r.Players[r.Turn] != n) {
			break
		}
		if b.Revision != rev && !b.UnchangedSince(rev, c.cell, c.kind, own) {
			stale = true
			continue
		}
		note, e := s.apply(r, n, b, c.cell, c.kind)
		if e == "Replay rejected" {
			return fail(e)
		}
		notice += note
	}
	s.persistScores(r)
	if stale {
		notice += "notice\tBoard changed; try again\n"
	}
	return s.snapshot(r, n) + notice
}

// apply makes one move and settles the round; it returns a notice or an error.
func (s *Service) apply(r *Room, n string, b *game.Board, i int, kind string) (string, string) {
	ms := s.now().Sub(r.Started).Milliseconds()
	if e := b.Apply(game.Move{Cell: i, Kind: kind, Player: n, MS: ms}); e != nil {
		return "", e.Error()
	}
	if b.Revision >= r.RevisionBase {
		r.RevisionBase = b.Revision + 1
	}
	r.Updated = s.now()
	if len(b.Moves) >= game.MaxMoves && b.Phase == "playing" {
		b.Phase = "lost"
	}
	if r.Mode == "relay" {
		r.Turn = (r.Turn + 1) % len(r.Players)
	}
	if b.Phase == "won" {
		if r.Mode == "survival" {
			level := len(r.Stages[n])
			d := min(2, r.Difficulty+level)
			seed := stageSeed(r.Seed, level)
			if !game.Verify(d, seed, b.Moves) {
				return "", "Replay rejected"
			}
			r.Stages[n] = append(r.Stages[n], Stage{Difficulty: d, Seed: seed, Moves: append([]game.Move(nil), b.Moves...)})
			if level < 2 {
				next := game.New(min(2, r.Difficulty+level+1), stageSeed(r.Seed, level+1))
				next.Revision = b.Revision + 1
				if next.Revision >= r.RevisionBase {
					r.RevisionBase = next.Revision + 1
				}
				r.Boards[n] = next
				return "notice\tNext board\n", ""
			}
		}
		winner := n
		if r.Mode == "coop" || r.Mode == "relay" {
			winner = "Team"
		}
		if r.Mode == "survival" || game.Verify(r.Difficulty, r.Seed, b.Moves) {
			names := []string{n}
			if winner == "Team" {
				names = r.Players
			}
			for _, p := range names {
				score := Score{Generator: game.Generator, Name: p, Mode: r.Mode, Day: r.Day, Difficulty: r.Difficulty, MS: max(1, ms), Seed: r.Seed, Moves: append([]game.Move(nil), b.Moves...)}
				if r.Mode == "survival" {
					score.Moves = nil
					score.Stages = append([]Stage(nil), r.Stages[p]...)
				}
				r.Scores = append(r.Scores, score)
			}
		}
		s.end(r, winner)
		return "", ""
	}
	if r.Mode == "duel" && b.Phase == "lost" {
		for _, p := range r.Players {
			if p != n {
				s.end(r, p)
				return "", ""
			}
		}
	}
	all := true
	for _, p := range r.Players {
		if b := r.Boards[p]; b != nil && b.Phase == "playing" {
			all = false
		}
	}
	if all {
		s.end(r, "No winner")
	}
	return "", ""
}

func (s *Service) snapshot(r *Room, n string) string {
	return s.snapshotSince(r, n, "")
}

func (s *Service) snapshotSince(r *Room, n, knownBoard string) string {
	var out strings.Builder
	out.Grow(1024)
	role := "player"
	if contains(r.Watchers, n) {
		role = "watch"
	}
	if r.Owner == n {
		role = "host"
	}
	turn := "-"
	if r.Mode == "relay" && len(r.Players) > 0 {
		turn = r.Players[r.Turn%len(r.Players)]
	}
	now := s.now()
	r.updateCountdown(now)
	countdown := r.Phase == "playing" && r.countdown
	fmt.Fprintf(&out, "room\t%s\t%s\t%s\t%d\t%s\t%s\t%s\n", r.ID, r.Mode, r.Phase, r.Difficulty, role, turn, r.Winner)
	fmt.Fprintf(&out, "version\t%d\n", r.Version)
	target, watching := viewTarget(r, n)
	fmt.Fprintf(&out, "view\t%s\t%d\n", target, boolInt(watching))
	fmt.Fprintf(&out, "privacy\t%d\n", boolInt(r.Private))
	fmt.Fprintf(&out, "rated\t%d\n", boolInt(r.Rated))
	b := r.Boards[target]
	if b != nil {
		elapsed := now.Sub(r.Started).Milliseconds()
		if r.Phase == "ended" {
			elapsed = r.Ended.Sub(r.Started).Milliseconds()
		}
		// A revision is unique within one player's boards in this room,
		// including rematches and survival stages. Never reuse a hidden grid.
		boardID := ""
		if r.Phase == "playing" && !countdown && r.Mode != "ranked" && r.Mode != "daily" {
			boardID = r.ID + ":" + target + ":" + strconv.Itoa(b.Revision)
		}
		if countdown {
			left := (r.Started.Sub(now) + time.Millisecond - 1).Milliseconds()
			fmt.Fprintf(&out, "countdown\t%d\nstartin\t%d\n", (left+999)/1000, left)
		} else {
			out.WriteString("countdown\t0\n")
		}
		if boardID != "" && boardID == knownBoard {
			fmt.Fprintf(&out, "elapsed\t%d\n", elapsed)
		} else {
			var visible string
			if countdown {
				visible = strings.Repeat(".", len(b.Cells))
			} else {
				visible = b.Visible()
			}
			fmt.Fprintf(&out, "board\t%d\t%d\t%d\t%d\t%d\t%s\t%d\t%s\n", b.W, b.H, b.Mines, b.Flags, b.Revision, b.Phase, max(0, elapsed), visible)
			if boardID != "" {
				fmt.Fprintf(&out, "boardid\t%s\n", boardID)
			}
		}
	}
	for _, p := range r.Players {
		progress := 0
		phase := "ready"
		if b := r.Boards[p]; b != nil {
			progress = r.progress(p)
			phase = b.Phase
			if r.Mode == "survival" {
				phase = fmt.Sprintf("%s %d/3", phase, min(3, len(r.Stages[p])+1))
			}
		}
		if countdown {
			progress = 0
			phase = "ready"
		}
		fmt.Fprintf(&out, "player\t%s\t%d%%\t%s\n", p, progress, phase)
		fmt.Fprintf(&out, "rating\t%s\t%d\n", p, s.data.Players[p].rating())
	}
	if m := r.Match; m != nil && m.Rated && r.Phase == "ended" {
		for _, e := range m.Players {
			fmt.Fprintf(&out, "delta\t%s\t%s\n", e.Name, signed(e.Delta))
		}
	}
	for _, c := range r.Chat {
		fmt.Fprintf(&out, "chat\t%s\n", c)
	}
	if r.unsaved() {
		s.persistScores(r)
		if r.unsaved() {
			out.WriteString("notice\tResult not saved yet; retrying\n")
		}
	}
	out.WriteString(s.dailyStatus(n))
	return out.String()
}
func (s *Service) list() string {
	var b strings.Builder
	b.WriteString("rooms\n")
	ids := make([]string, 0, len(s.rooms))
	for id := range s.rooms {
		ids = append(ids, id)
	}
	sort.Strings(ids)
	count := 0
	for _, id := range ids {
		r := s.rooms[id]
		if r.Private || r.Phase == "ended" {
			continue
		}
		fmt.Fprintf(&b, "listing\t%s\t%s\t%s\t%d\t%s\n", id, r.Mode, r.Owner, len(r.Players), r.Phase)
		// ignored by older clients
		fmt.Fprintf(&b, "listinfo\t%s\t%d\t%d\n", id, r.Difficulty, boolInt(r.Rated))
		count++
		if count >= 50 {
			break
		}
	}
	return b.String()
}

func stageSeed(seed uint64, level int) uint64 { return seed ^ uint64(level)*0x9e3779b97f4a7c15 }
