// Package service implements the online server's accounts, rooms, rankings, and storage.
package service

import (
	"context"
	"crypto/subtle"
	"encoding/binary"
	"encoding/hex"
	"fmt"
	"log"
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
	waitHold      time.Duration
	// last request per player, for the online count and status
	active map[string]time.Time
	// players removed by a host, told once
	kicked map[string]time.Time
	// emptied rooms whose results are not saved yet
	orphans []*Room
}

func New(path string) (*Service, error) {
	d, e := recoverDatabase(path)
	if e != nil {
		return nil, e
	}
	// older databases record daily completion only in scores
	for _, v := range d.Scores {
		if a, ok := d.Accounts[v.Name]; ok && v.Mode == "daily" && a.DailyComplete < v.Day {
			a.DailyComplete = v.Day
			d.Accounts[v.Name] = a
		}
	}
	s := &Service{path: path, data: d, sessions: map[string]session{}, rooms: map[string]*Room{}, membership: map[string]string{}, rates: newLimiter(maxRateKeys), nameRates: newLimiter(0), authSlots: make(chan struct{}, 4), now: time.Now, registration: true, checkpointSeq: d.Sequence, waitHold: defaultWaitHold, active: map[string]time.Time{}, kicked: map[string]time.Time{}}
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

// Maintain runs cleanup and, when due, a checkpoint that doesn't block requests.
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
	// empty the journal first so score writes never need a checkpoint
	err := s.checkpoint()
	rooms := append([]*Room(nil), s.orphans...)
	for _, r := range s.rooms {
		rooms = append(rooms, r)
	}
	for _, r := range rooms {
		r.NextSave = time.Time{}
		s.persistScores(r)
		if r.unsaved() {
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
	// per-name budgets only for real accounts, so made-up names cannot grow the table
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
		// use the current record, not the copy from before hashing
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
	tx := transaction{Accounts: map[string]Account{name: a}}
	if p[0] == "register" {
		tx.Players = map[string]Player{name: {Joined: s.now().UTC().Format("2006-01-02")}}
	}
	if e := s.commit(tx); e != nil {
		if p[0] == "register" {
			return fail("Could not save account")
		}
		// sign in anyway; this session ends at the next restart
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
	for n, t := range s.active {
		if now.Sub(t) > onlineFor {
			delete(s.active, n)
		}
	}
	for n, t := range s.kicked {
		if now.Sub(t) > 10*time.Minute {
			delete(s.kicked, n)
		}
	}
	// retry results of emptied rooms
	kept := s.orphans[:0]
	for _, r := range s.orphans {
		if s.persistScores(r); r.unsaved() {
			kept = append(kept, r)
		}
	}
	s.orphans = kept[:min(len(kept), maxRooms)]
	for id, r := range s.rooms {
		if r.unsaved() {
			s.persistScores(r)
			if r.unsaved() {
				continue
			}
			r.touch()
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
			r.touch()
		}
	}
}

// Command runs one protocol line for the client holding token.
func (s *Service) Command(token, ip, line string) string {
	return s.CommandContext(context.Background(), token, ip, line)
}

// readOnly commands change nothing other players see.
var readOnly = map[string]bool{"state": true, "wait": true, "rooms": true, "scores": true, "cloud_get": true, "cloud_put": true, "profile": true, "avatars": true, "avatar_set": true, "watch_player": true}

// CommandContext is Command with a context that ends a held wait.
func (s *Service) CommandContext(ctx context.Context, token, ip, line string) string {
	ip = rateKey(ip)
	if len(line) == 0 || len(line) > 32768 {
		return fail("Bad command")
	}
	// SplitN bounds the work for a line of many tabs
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
	s.active[name] = s.now()
	budget, bucket := 1200, "request:"
	switch p[0] {
	case "state":
		budget, bucket = 900, "state:"
	case "wait":
		// waits are cheap and frequent on a busy shared board
		budget, bucket = 3000, "wait:"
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
	if p[0] == "wait" {
		return s.wait(ctx, sessionKey, name, p)
	}
	// touch first so the reply already carries the new version
	if r != nil && !readOnly[p[0]] {
		r.touch()
	}
	return s.dispatch(name, sessionKey, ip, r, p)
}

func (s *Service) dispatch(name, sessionKey, ip string, r *Room, p []string) string {
	switch p[0] {
	case "logout":
		if len(p) != 1 {
			return fail("Bad command")
		}
		if r != nil {
			if r.unsaved() {
				s.persistScores(r)
				if r.unsaved() {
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
		return s.list() + s.online() + s.dailyStatus(name)
	case "state":
		if r == nil {
			return s.noRoom(name)
		}
		return s.snapshot(r, name)
	case "leave":
		if r != nil {
			if r.unsaved() {
				s.persistScores(r)
				if r.unsaved() {
					return fail("Score not saved; try again")
				}
			}
			s.leave(r, name)
		}
		return ok("Left room")
	case "create":
		if (len(p) != 4 && len(p) != 5) || r != nil {
			return fail("Leave your room first")
		}
		d, e := strconv.Atoi(p[2])
		if e != nil || d < 0 || d > 2 || !contains([]string{"race", "duel", "coop", "relay", "daily", "ranked", "survival"}, p[1]) || (p[3] != "0" && p[3] != "1") || (len(p) == 5 && p[4] != "0" && p[4] != "1") {
			return fail("Invalid room settings")
		}
		return s.create(name, p[1], d, p[3] == "1", len(p) == 5 && p[4] == "1")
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
		// Quick matches in competitive modes are rated.
		rated := ratedMode(p[1])
		for _, id := range ids {
			q := s.rooms[id]
			if !q.Private && q.Phase == "lobby" && q.Mode == p[1] && q.Difficulty == d && q.Rated == rated && len(q.Players) < capacity(q.Mode) && !q.Banned[name] {
				return s.join(name, id, false)
			}
		}
		return s.create(name, p[1], d, false, rated)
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
		if r.unsaved() {
			s.persistScores(r)
			if r.unsaved() {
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
			r.Rated = r.Rated && ratedMode(r.Mode)
		}
		return s.snapshot(r, name)
	case "rated":
		if len(p) != 2 || r == nil || r.Owner != name || r.Phase != "lobby" || (p[1] != "0" && p[1] != "1") {
			return fail("Rating unavailable")
		}
		if p[1] == "1" && !ratedMode(r.Mode) {
			return fail("Race, duel and survival can be rated")
		}
		r.Rated = p[1] == "1"
		r.Updated = s.now()
		return s.snapshot(r, name)
	case "kick":
		if len(p) != 2 || r == nil || r.Owner != name || r.Phase != "lobby" || p[1] == name || (!contains(r.Players, p[1]) && !contains(r.Watchers, p[1])) {
			return fail("Player unavailable")
		}
		s.leave(r, p[1])
		if r.Banned == nil {
			r.Banned = map[string]bool{}
		}
		r.Banned[p[1]] = true
		s.kicked[p[1]] = s.now()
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
	case "moves":
		if len(p) != 4 || r == nil || r.ID != p[1] {
			return fail("No matching game")
		}
		rev, e := strconv.Atoi(p[2])
		if e != nil {
			return fail("Invalid move")
		}
		return s.moves(r, name, rev, p[3])
	case "profile":
		return s.profile(p)
	case "avatars":
		return s.avatars(p)
	case "avatar_set":
		return s.setAvatar(name, p)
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
		if p[1] == "rating" && len(p) == 3 {
			return s.ratings(name)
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
