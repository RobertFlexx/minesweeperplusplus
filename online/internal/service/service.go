// Package service implements the online server's accounts, rooms, rankings, and storage.
package service

import (
	"crypto/hmac"
	"crypto/sha256"
	"crypto/subtle"
	"encoding/binary"
	"encoding/hex"
	"fmt"
	"log"
	"minesweeperplusplus/online/internal/game"
	"sort"
	"strconv"
	"strings"
	"sync"
	"time"
)

const maxRooms = 256
const maxAccounts = 10000
const maxScores = 2000
const maxCloud = 6360
const maxReplayMoves = 400000
const cleanupInterval = 15 * time.Second

// roomModes can be chosen in a lobby. Ranked and daily rooms start at once.
var roomModes = []string{"race", "duel", "coop", "relay", "survival"}

func capacity(mode string) int {
	if mode == "duel" {
		return 2
	}
	return 8
}

type Room struct {
	ID, Owner, Mode, Phase, Day string
	Difficulty                  int
	Private                     bool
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
}
type Service struct {
	// ckpt serializes checkpoints. Acquire it before mu, never after.
	ckpt          sync.Mutex
	mu            sync.Mutex
	path          string
	data          disk
	sessions      map[string]session // keyed by tokenKey
	rooms         map[string]*Room
	membership    map[string]string
	rates         limiter
	nameRates     limiter // login attempts per existing account
	authSlots     chan struct{}
	now           func() time.Time
	lastCleanup   time.Time
	registration  bool
	checkpointSeq uint64
	journalReady  bool
	renewRetry    time.Time
	storageErr    error
}

func New(path string) (*Service, error) {
	d, e := recoverDatabase(path)
	if e != nil {
		return nil, e
	}
	// Databases written before DailyComplete existed record completion only in
	// scores. Fold it into the accounts once so status checks stay O(1).
	for _, v := range d.Scores {
		if a, ok := d.Accounts[v.Name]; ok && v.Mode == "daily" && a.DailyComplete < v.Day {
			a.DailyComplete = v.Day
			d.Accounts[v.Name] = a
		}
	}
	s := &Service{path: path, data: d, sessions: map[string]session{}, rooms: map[string]*Room{}, membership: map[string]string{}, rates: newLimiter(maxRateKeys), nameRates: newLimiter(0), authSlots: make(chan struct{}, 4), now: time.Now, registration: true, checkpointSeq: d.Sequence}
	if e = s.checkpoint(); e != nil {
		return nil, e
	}
	s.loadSessions()
	return s, nil
}

// SetRegistration is called before the server starts accepting requests.
func (s *Service) SetRegistration(enabled bool) {
	s.mu.Lock()
	defer s.mu.Unlock()
	s.registration = enabled
}

// Maintain runs periodic cleanup and, when enough transactions have built
// up, a checkpoint that does not block requests.
func (s *Service) Maintain() {
	s.mu.Lock()
	s.cleanup()
	due := s.data.Sequence-s.checkpointSeq >= checkpointEvery
	s.mu.Unlock()
	if !due {
		return
	}
	if err := s.checkpointConcurrently(); err != nil {
		s.mu.Lock()
		if s.storageErr == nil || s.storageErr.Error() != err.Error() {
			log.Printf("checkpoint: %v", err)
		}
		s.storageErr = err
		s.mu.Unlock()
	}
}

// Flush retries pending results during a graceful shutdown.
func (s *Service) Flush() error {
	s.ckpt.Lock()
	defer s.ckpt.Unlock()
	s.mu.Lock()
	defer s.mu.Unlock()
	// Empty the journal first so the score writes below never need a
	// checkpoint of their own. If that fails, still try to journal scores.
	err := s.checkpoint()
	for _, r := range s.rooms {
		r.NextSave = time.Time{}
		s.persistScores(r)
		if len(r.Scores) > 0 && !r.Saved {
			err = fmt.Errorf("unsaved room %s", r.ID)
		}
	}
	if e := s.checkpoint(); e != nil && err == nil {
		err = e
	}
	return err
}
func fail(s string) string { return "error\t" + s + "\n" }
func ok(s string) string   { return "ok\t" + s + "\n" }
func validName(s string) bool {
	if len(s) < 3 || len(s) > 20 {
		return false
	}
	for _, c := range s {
		if !(c >= 'a' && c <= 'z' || c >= '0' && c <= '9' || c == '_') {
			return false
		}
	}
	return true
}
func printable(s string) bool {
	for _, c := range s {
		if c < 32 || c > 126 {
			return false
		}
	}
	return true
}
func contains(a []string, s string) bool {
	for _, v := range a {
		if v == s {
			return true
		}
	}
	return false
}
func remove(a []string, s string) []string {
	for i, v := range a {
		if v == s {
			return append(a[:i], a[i+1:]...)
		}
	}
	return a
}
func (s *Service) limited(key string, n int, period time.Duration) bool {
	return s.rates.hit(key, n, period, s.now())
}
func (s *Service) auth(p []string, ip string) string {
	if len(p) != 3 || !validName(strings.ToLower(p[1])) || len(p[2]) < 8 || len(p[2]) > 128 || !printable(p[2]) {
		return fail("Use a 3-20 character name and an 8-128 character password")
	}
	if p[0] == "register" && len(p[2]) < 15 {
		return fail("New passwords need at least 15 characters")
	}
	name := strings.ToLower(p[1])
	s.mu.Lock()
	if p[0] == "register" && !s.registration {
		s.mu.Unlock()
		return fail("Registration closed")
	}
	a, exists := s.data.Accounts[name]
	// Only existing accounts get a per-name budget: guessing a missing
	// account's password is pointless, and tracking arbitrary names would let
	// any client grow the table without bound.
	if s.limited("auth:"+ip, 12, time.Minute) || (exists && s.nameRates.hit(name, 8, time.Minute, s.now())) {
		s.mu.Unlock()
		return fail("Try again in a minute")
	}
	s.mu.Unlock()
	select {
	case s.authSlots <- struct{}{}:
		defer func() { <-s.authSlots }()
	default:
		return fail("Server busy")
	}
	if !exists {
		salt, e := randomHex(16)
		if e != nil {
			return fail("Server error")
		}
		a = Account{Name: name, Salt: salt}
	}
	h := passwordHash(p[2], a.Salt)
	actual, _ := hex.DecodeString(a.Hash)
	if p[0] == "login" && (!exists || a.Disabled || subtle.ConstantTimeCompare(h, actual) != 1) {
		return fail("Invalid name or password")
	}
	s.mu.Lock()
	defer s.mu.Unlock()
	if p[0] == "login" {
		current, ok := s.data.Accounts[name]
		if !ok || current.Disabled || current.Hash != a.Hash || current.Salt != a.Salt {
			return fail("Invalid name or password")
		}
		// Commit the account as it is now, not as it was before hashing.
		a = current
	} else {
		if !s.registration {
			return fail("Registration closed")
		}
		if _, found := s.data.Accounts[name]; found {
			return fail("Name already in use")
		}
		if len(s.data.Accounts) >= maxAccounts {
			return fail("Account limit reached")
		}
		a.Hash = hex.EncodeToString(h)
	}
	token, e := s.newSession(&a)
	if e != nil {
		return fail("Server error")
	}
	if e := s.commit(transaction{Accounts: map[string]Account{name: a}}); e != nil {
		if p[0] == "register" {
			return fail("Could not save account")
		}
		// Still let the player in; this session just ends at a restart.
		s.sessions[tokenKey(token)] = session{name, s.now().Add(sessionTTL)}
		return "auth\t" + token + "\t" + name + "\n"
	}
	s.syncSessions(a)
	return "auth\t" + token + "\t" + name + "\n"
}
func (s *Service) cleanup() {
	now := s.now()
	if !s.lastCleanup.IsZero() && now.Sub(s.lastCleanup) < cleanupInterval {
		return
	}
	s.lastCleanup = now
	for k, v := range s.sessions {
		if !now.Before(v.Expiry) {
			delete(s.sessions, k)
		}
	}
	s.rates.prune(now)
	s.nameRates.prune(now)
	for id, r := range s.rooms {
		if len(r.Scores) > 0 && !r.Saved {
			s.persistScores(r)
			if !r.Saved {
				continue
			}
		}
		if r.Phase != "ended" || now.Sub(r.Ended) > 2*time.Minute {
			for _, n := range append(append([]string{}, r.Players...), r.Watchers...) {
				if seen, ok := r.Seen[n]; ok && now.Sub(seen) > 2*time.Minute {
					s.leave(r, n)
				}
			}
			if s.rooms[id] == nil {
				continue
			}
		}
		if now.Sub(r.Updated) > 30*time.Minute && r.Phase == "ended" || (!r.Started.IsZero() && now.Sub(r.Started) > time.Hour) || (r.Phase == "lobby" && now.Sub(r.Updated) > 30*time.Minute) {
			for _, n := range append(append([]string{}, r.Players...), r.Watchers...) {
				if s.membership[n] == id {
					delete(s.membership, n)
				}
			}
			delete(s.rooms, id)
		}
	}
}
func (s *Service) Command(token, ip, line string) string {
	ip = rateKey(ip)
	if len(line) == 0 || len(line) > 32768 {
		return fail("Bad command")
	}
	// SplitN keeps a line of thousands of tabs from allocating thousands of strings.
	p := strings.SplitN(line, "\t", 9)
	if len(p) > 8 {
		return fail("Bad command")
	}
	for _, v := range p {
		if !printable(v) {
			return fail("Bad characters")
		}
	}
	if contains([]string{"logout", "rooms", "state", "leave", "start", "rematch", "lobby", "cloud_get"}, p[0]) && len(p) != 1 {
		return fail("Bad command")
	}
	if p[0] == "login" || p[0] == "register" {
		s.mu.Lock()
		s.cleanup()
		s.mu.Unlock()
		return s.auth(p, ip)
	}
	if p[0] == "change_password" {
		return s.changePassword(token, p)
	}
	s.mu.Lock()
	defer s.mu.Unlock()
	s.cleanup()
	sessionKey := tokenKey(token)
	ss, found := s.sessions[sessionKey]
	if token == "" || !found || !s.now().Before(ss.Expiry) {
		delete(s.sessions, sessionKey)
		return fail("Sign in first")
	}
	s.renew(sessionKey, ss)
	name := ss.Name
	budget, bucket := 1200, "request:"
	if p[0] == "state" {
		budget, bucket = 900, "state:"
	}
	if s.limited(bucket+name, budget, time.Minute) {
		return fail("Too many requests")
	}
	r := s.rooms[s.membership[name]]
	if r != nil {
		if r.Seen == nil {
			r.Seen = map[string]time.Time{}
		}
		r.Seen[name] = s.now()
	}
	switch p[0] {
	case "logout":
		if len(p) != 1 {
			return fail("Bad command")
		}
		if r != nil {
			if len(r.Scores) > 0 && !r.Saved {
				s.persistScores(r)
				if !r.Saved {
					return fail("Score not saved; try again")
				}
			}
			s.leave(r, name)
		}
		if s.closeSession(sessionKey, name) != nil {
			return fail("Could not sign out; try again")
		}
		return ok("Signed out")
	case "rooms":
		return s.list() + s.dailyStatus(name)
	case "state":
		if r == nil {
			return fail("No room")
		}
		return s.snapshot(r, name)
	case "leave":
		if r != nil {
			if len(r.Scores) > 0 && !r.Saved {
				s.persistScores(r)
				if !r.Saved {
					return fail("Score not saved; try again")
				}
			}
			s.leave(r, name)
		}
		return ok("Left room")
	case "create":
		if len(p) != 4 || r != nil {
			return fail("Leave your room first")
		}
		d, e := strconv.Atoi(p[2])
		if e != nil || d < 0 || d > 2 || !contains([]string{"race", "duel", "coop", "relay", "daily", "ranked", "survival"}, p[1]) || (p[3] != "0" && p[3] != "1") {
			return fail("Invalid room settings")
		}
		return s.create(name, p[1], d, p[3] == "1")
	case "quick":
		if len(p) != 3 || r != nil {
			return fail("Leave your room first")
		}
		d, e := strconv.Atoi(p[2])
		if e != nil || d < 0 || d > 2 || !contains(roomModes, p[1]) {
			return fail("Choose a multiplayer mode")
		}
		ids := make([]string, 0, len(s.rooms))
		for id := range s.rooms {
			ids = append(ids, id)
		}
		sort.Strings(ids)
		for _, id := range ids {
			q := s.rooms[id]
			if !q.Private && q.Phase == "lobby" && q.Mode == p[1] && q.Difficulty == d && len(q.Players) < capacity(q.Mode) {
				return s.join(name, id, false)
			}
		}
		return s.create(name, p[1], d, false)
	case "join", "watch":
		if len(p) != 2 || r != nil {
			return fail("Leave your room first")
		}
		if s.limited("join:"+name, 20, time.Minute) || s.limited("join-ip:"+ip, 120, time.Minute) {
			return fail("Too many join attempts")
		}
		return s.join(name, strings.ToUpper(p[1]), p[0] == "watch")
	case "start":
		if r == nil || r.Owner != name || r.Phase != "lobby" {
			return fail("Only the host can start")
		}
		if len(r.Players) < 2 && r.Mode != "daily" && r.Mode != "ranked" {
			return fail("Need another player")
		}
		return s.start(r, name)
	case "rematch", "lobby":
		if r == nil || r.Owner != name || r.Phase != "ended" || r.Mode == "daily" {
			return fail("Rematch unavailable")
		}
		if p[0] == "rematch" && r.Mode != "ranked" && len(r.Players) < 2 {
			return fail("Need another player")
		}
		if p[0] == "lobby" && r.Mode == "ranked" {
			return fail("Lobby unavailable")
		}
		if len(r.Scores) > 0 && !r.Saved {
			s.persistScores(r)
			if !r.Saved {
				return fail("Score not saved; try again")
			}
		}
		if p[0] == "lobby" {
			if !resetRound(r) {
				return fail("Create a new room")
			}
			r.Phase, r.Updated = "lobby", s.now()
			return s.snapshot(r, name)
		}
		return s.start(r, name)
	case "settings":
		if len(p) != 3 || r == nil || r.Owner != name || r.Phase != "lobby" || !contains(roomModes, r.Mode) {
			return fail("Only the host can change the room before it starts")
		}
		d, e := strconv.Atoi(p[2])
		if e != nil || d < 0 || d > 2 || !contains(roomModes, p[1]) {
			return fail("Invalid room settings")
		}
		if len(r.Players) > capacity(p[1]) {
			return fail("Duel rooms hold two players")
		}
		if r.Mode != p[1] || r.Difficulty != d {
			r.Mode, r.Difficulty, r.Updated = p[1], d, s.now()
		}
		return s.snapshot(r, name)
	case "privacy":
		if len(p) != 2 || r == nil || r.Owner != name || r.Phase != "lobby" || (p[1] != "0" && p[1] != "1") {
			return fail("Privacy unavailable")
		}
		r.Private = p[1] == "1"
		r.Updated = s.now()
		return s.snapshot(r, name)
	case "move":
		if len(p) != 5 || r == nil || r.ID != p[1] {
			return fail("No matching game")
		}
		rev, e := strconv.Atoi(p[2])
		i, e2 := strconv.Atoi(p[3])
		if e != nil || e2 != nil {
			return fail("Invalid move")
		}
		return s.move(r, name, rev, i, p[4])
	case "watch_player":
		if len(p) != 2 || r == nil || !canWatch(r, name) || !contains(r.Players, p[1]) {
			return fail("Player unavailable")
		}
		if r.WatchTargets == nil {
			r.WatchTargets = map[string]string{}
		}
		r.WatchTargets[name] = p[1]
		return s.snapshot(r, name)
	case "chat":
		if len(p) != 2 || r == nil || len(p[1]) < 1 || len(p[1]) > 100 {
			return fail("Chat: 1-100 characters")
		}
		if s.limited("chat:"+name, 20, time.Minute) {
			return fail("Chat rate limit")
		}
		r.Chat = append(r.Chat, name+": "+p[1])
		if len(r.Chat) > 6 {
			r.Chat = r.Chat[1:]
		}
		r.Updated = s.now()
		return s.snapshot(r, name)
	case "scores":
		if len(p) != 3 && len(p) != 4 {
			return fail("Choose a mode and difficulty")
		}
		d, e := strconv.Atoi(p[2])
		if e != nil || d < 0 || d > 2 || !contains([]string{"race", "duel", "daily", "ranked", "coop", "relay", "survival"}, p[1]) {
			return fail("Invalid category")
		}
		day := s.now().UTC().Format("2006-01-02")
		if len(p) == 4 {
			date, err := time.Parse("2006-01-02", p[3])
			today := s.now().UTC().Truncate(24 * time.Hour)
			if offset, e := strconv.Atoi(p[3]); e == nil && offset >= 0 && offset <= 365 {
				date, err = today.AddDate(0, 0, -offset), nil
			}
			if p[1] != "daily" || err != nil || date.After(today) || date.Before(today.AddDate(0, 0, -365)) {
				return fail("Invalid ranking date")
			}
			day = date.Format("2006-01-02")
		}
		return s.scoresForDay(p[1], d, name, day)
	case "cloud_put":
		if len(p) != 2 || len(p[1]) != maxCloud*2 {
			return fail("Invalid save")
		}
		b, e := hex.DecodeString(p[1])
		if e != nil || !validSave(b) {
			return fail("Invalid save")
		}
		a := s.data.Accounts[name]
		if a.Cloud == p[1] {
			return ok("Cloud save already current")
		}
		if s.limited("cloud:"+name, 3, time.Minute) {
			return fail("Cloud save rate limit")
		}
		a.Cloud = p[1]
		if s.commit(transaction{Accounts: map[string]Account{name: a}}) != nil {
			return fail("Save failed")
		}
		return ok("Cloud save uploaded")
	case "cloud_get":
		a := s.data.Accounts[name]
		if a.Cloud == "" {
			return fail("No cloud save")
		}
		b, e := hex.DecodeString(a.Cloud)
		if e != nil || !validSave(b) {
			return fail("Stored cloud save is invalid; upload a new one")
		}
		return "cloud\t" + a.Cloud + "\n"
	default:
		return fail("Unknown command")
	}
}
func validSave(b []byte) bool {
	if len(b) != maxCloud || string(b[:4]) != "MSP\x02" {
		return false
	}
	h := uint32(2166136261)
	for _, v := range b[:len(b)-4] {
		h = (h ^ uint32(v)) * 16777619
	}
	if h != binary.LittleEndian.Uint32(b[len(b)-4:]) {
		return false
	}
	for i := 0; i < 366; i++ {
		off := 20 + 40*12 + i*16
		day := binary.LittleEndian.Uint32(b[off:])
		attempts := binary.LittleEndian.Uint32(b[off+4:])
		ms := binary.LittleEndian.Uint32(b[off+8:])
		done := binary.LittleEndian.Uint32(b[off+12:])
		if done > 1 || (attempts > 0 && int(day%366) != i) || (done == 1 && (ms == 0 || attempts == 0)) {
			return false
		}
	}
	return true
}
func (s *Service) create(n, m string, d int, private bool) string {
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
	r := &Room{ID: id, Owner: n, Mode: m, Difficulty: d, Private: private, Phase: "lobby", Players: []string{n}, Updated: s.now(), Seen: map[string]time.Time{n: s.now()}}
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
	return s.snapshot(r, n)
}
func (s *Service) leave(r *Room, n string) {
	delete(s.membership, n)
	delete(r.Seen, n)
	if contains(r.Watchers, n) {
		r.Watchers = remove(r.Watchers, n)
		delete(r.WatchTargets, n)
		return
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
		for _, w := range r.Watchers {
			delete(s.membership, w)
		}
		delete(s.rooms, r.ID)
		return
	}
	if r.Owner == n {
		r.Owner = r.Players[0]
	}
	if r.Phase == "playing" {
		switch r.Mode {
		case "coop", "relay":
			r.Phase = "ended"
			r.Winner = "Abandoned"
		case "duel":
			r.Phase = "ended"
			r.Winner = r.Players[0]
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
				r.Phase = "ended"
				r.Winner = "No winner"
			}
		}
		if r.Phase == "ended" {
			r.Ended = s.now()
		}
	}
	r.Updated = s.now()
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
	r.Phase = "playing"
	return s.snapshot(r, n)
}
func (s *Service) move(r *Room, n string, rev, i int, kind string) string {
	if r.Phase != "playing" || !contains(r.Players, n) {
		return fail("Game is not playable")
	}
	if s.now().Before(r.Started) {
		return fail("Wait for the countdown")
	}
	b := r.Boards[n]
	if b == nil || b.Phase != "playing" {
		return fail("Board unavailable")
	}
	// A stale revision is fine when nothing the move reads has changed, so
	// players sharing a board are not bounced by each other's clicks.
	if b.Revision != rev && !b.Unchanged(rev, i, kind) {
		return s.snapshot(r, n) + "notice\tBoard changed; try again\n"
	}
	if r.Mode == "relay" && r.Players[r.Turn] != n {
		return fail("Wait for your turn")
	}
	ms := s.now().Sub(r.Started).Milliseconds()
	if e := b.Apply(game.Move{Cell: i, Kind: kind, Player: n, MS: ms}); e != nil {
		return fail(e.Error())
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
				return fail("Replay rejected")
			}
			r.Stages[n] = append(r.Stages[n], Stage{Difficulty: d, Seed: seed, Moves: append([]game.Move(nil), b.Moves...)})
			if level < 2 {
				next := game.New(min(2, r.Difficulty+level+1), stageSeed(r.Seed, level+1))
				next.Revision = b.Revision + 1
				if next.Revision >= r.RevisionBase {
					r.RevisionBase = next.Revision + 1
				}
				r.Boards[n] = next
				return s.snapshot(r, n) + "notice\tNext board\n"
			}
		}
		r.Ended = s.now()
		r.Phase = "ended"
		r.Winner = n
		if r.Mode == "coop" || r.Mode == "relay" {
			r.Winner = "Team"
		}
		if r.Mode == "survival" || game.Verify(r.Difficulty, r.Seed, b.Moves) {
			names := []string{n}
			if r.Winner == "Team" {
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
	} else {
		if r.Mode == "duel" && b.Phase == "lost" {
			r.Phase = "ended"
			r.Ended = s.now()
			for _, p := range r.Players {
				if p != n {
					r.Winner = p
				}
			}
			return s.snapshot(r, n)
		}
		all := true
		for _, p := range r.Players {
			if b := r.Boards[p]; b != nil && b.Phase == "playing" {
				all = false
			}
		}
		if all {
			r.Phase = "ended"
			r.Winner = "No winner"
			r.Ended = s.now()
		}
	}
	s.persistScores(r)
	return s.snapshot(r, n)
}
func (s *Service) persistScores(r *Room) {
	if r.Saved || len(r.Scores) == 0 || s.now().Before(r.NextSave) {
		return
	}
	accounts := map[string]Account{}
	for _, v := range r.Scores {
		if v.Mode == "daily" {
			a := s.data.Accounts[v.Name]
			if a.DailyComplete < v.Day {
				a.DailyComplete = v.Day
				accounts[v.Name] = a
			}
		}
	}
	if s.commit(transaction{Accounts: accounts, Scores: r.Scores, Day: s.now().UTC().Format("2006-01-02")}) != nil {
		r.NextSave = s.now().Add(5 * time.Second)
		return
	}
	r.Saved = true
}
func (s *Service) snapshot(r *Room, n string) string {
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
	fmt.Fprintf(&out, "room\t%s\t%s\t%s\t%d\t%s\t%s\t%s\n", r.ID, r.Mode, r.Phase, r.Difficulty, role, turn, r.Winner)
	target, watching := viewTarget(r, n)
	fmt.Fprintf(&out, "view\t%s\t%d\n", target, boolInt(watching))
	fmt.Fprintf(&out, "privacy\t%d\n", boolInt(r.Private))
	b := r.Boards[target]
	if b != nil {
		elapsed := s.now().Sub(r.Started).Milliseconds()
		if r.Phase == "ended" {
			elapsed = r.Ended.Sub(r.Started).Milliseconds()
		}
		if r.Phase == "playing" && s.now().Before(r.Started) {
			fmt.Fprintf(&out, "countdown\t%d\n", (r.Started.Sub(s.now()).Milliseconds()+999)/1000)
		} else {
			out.WriteString("countdown\t0\n")
		}
		visible := b.Visible()
		if r.Phase == "playing" && s.now().Before(r.Started) {
			visible = strings.Repeat(".", len(b.Cells))
		}
		fmt.Fprintf(&out, "board\t%d\t%d\t%d\t%d\t%d\t%s\t%d\t%s\n", b.W, b.H, b.Mines, b.Flags, b.Revision, b.Phase, max(0, elapsed), visible)
	}
	for _, p := range r.Players {
		progress := 0
		phase := "ready"
		if b := r.Boards[p]; b != nil {
			progress = b.Opened * 100 / (len(b.Cells) - b.Mines)
			phase = b.Phase
			if r.Mode == "survival" {
				level := len(r.Stages[p])
				if level == 3 {
					progress = 100
				} else {
					progress = (level*100 + progress) / 3
				}
				phase = fmt.Sprintf("%s %d/3", phase, min(3, level+1))
			}
		}
		if r.Phase == "playing" && s.now().Before(r.Started) {
			progress = 0
			phase = "ready"
		}
		fmt.Fprintf(&out, "player\t%s\t%d%%\t%s\n", p, progress, phase)
	}
	for _, c := range r.Chat {
		fmt.Fprintf(&out, "chat\t%s\n", c)
	}
	if len(r.Scores) > 0 && !r.Saved {
		s.persistScores(r)
		if !r.Saved {
			out.WriteString("notice\tScore not saved\n")
		}
	}
	return out.String() + s.dailyStatus(n)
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
		count++
		if count >= 50 {
			break
		}
	}
	return b.String()
}
func (s *Service) scoresForDay(mode string, d int, n, day string) string {
	best := map[string]Score{}
	for _, v := range s.data.Scores {
		if s.data.Accounts[v.Name].Disabled || v.Mode != mode || v.Difficulty != d || (mode == "daily" && (v.Day != day || v.Generator != game.Generator)) {
			continue
		}
		if x, ok := best[v.Name]; !ok || x.MS > v.MS {
			best[v.Name] = v
		}
	}
	a := make([]Score, 0, len(best))
	for _, v := range best {
		a = append(a, v)
	}
	sort.Slice(a, func(i, j int) bool {
		if a[i].MS == a[j].MS {
			return a[i].Name < a[j].Name
		}
		return a[i].MS < a[j].MS
	})
	var b strings.Builder
	fmt.Fprintf(&b, "scores\t%s\t%d\n", mode, d)
	fmt.Fprintf(&b, "rankdate\t%s\t%s\n", day, s.now().UTC().Format("2006-01-02"))
	if mode == "daily" {
		if _, ok := best[n]; ok || s.data.Accounts[n].DailyComplete == day {
			b.WriteString("notice\tDaily completed\n")
		}
	}
	for i, v := range a {
		if i < 50 {
			fmt.Fprintf(&b, "score\t%d\t%s\t%d.%03ds\n", i+1, v.Name, v.MS/1000, v.MS%1000)
		}
		if v.Name == n {
			fmt.Fprintf(&b, "personal\t%d\t%d.%03ds\n", i+1, v.MS/1000, v.MS%1000)
		}
	}
	fmt.Fprintf(&b, "ranktotal\t%d\n", len(a))
	return b.String()
}

func stageSeed(seed uint64, level int) uint64 { return seed ^ uint64(level)*0x9e3779b97f4a7c15 }
func (s *Service) dailyStatus(n string) string {
	day := s.now().UTC().Format("2006-01-02")
	switch a := s.data.Accounts[n]; {
	case a.DailyComplete == day:
		return "daily\tcompleted\n"
	case a.Daily == day:
		return "daily\tused\n"
	}
	return "daily\tready\n"
}
