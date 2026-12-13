package service

import (
	"context"
	"strconv"
	"time"
)

// how long a wait is held; well under Cloudflare's 100 s limit
const defaultWaitHold = 20 * time.Second

// WaitHold is how long a wait may be held.
func (s *Service) WaitHold() time.Duration { return s.waitHold }

// SetWaitHold changes the hold time; call it before serving requests.
func (s *Service) SetWaitHold(d time.Duration) {
	s.mu.Lock()
	defer s.mu.Unlock()
	s.waitHold = d
}

// wait returns the room once it differs from the client's version. Called with
// s.mu held; it unlocks while sleeping.
func (s *Service) wait(ctx context.Context, sessionKey, name string, p []string) string {
	if len(p) != 2 && len(p) != 3 {
		return fail("Bad command")
	}
	// New clients can echo the ID of the last visible board. The room
	// version alone also changes for chat and other players' moves.
	knownBoard := ""
	if len(p) == 3 {
		knownBoard = p[2]
	}
	since, err := strconv.ParseUint(p[1], 10, 64)
	if err != nil {
		return fail("Bad command")
	}
	r := s.rooms[s.membership[name]]
	if r == nil {
		return s.noRoom(name)
	}
	now := s.now()
	r.updateCountdown(now)
	if r.Version != since {
		return s.snapshotSince(r, name, knownBoard)
	}
	if r.changed == nil {
		r.changed = make(chan struct{})
	}
	changed := r.changed
	hold := s.waitHold
	// wake when the countdown ends
	if until := r.Started.Sub(now); r.Phase == "playing" && until > 0 && until < hold {
		hold = until
	}
	s.mu.Unlock()
	timer := time.NewTimer(hold)
	select {
	case <-changed:
	case <-timer.C:
	case <-ctx.Done():
	}
	timer.Stop()
	s.mu.Lock()
	if ctx.Err() != nil {
		return fail("Cancelled")
	}
	// the player may have signed out or left meanwhile
	if ss, ok := s.sessions[sessionKey]; !ok || ss.Name != name || !s.now().Before(ss.Expiry) {
		return fail("Sign in first")
	}
	r = s.rooms[s.membership[name]]
	if r == nil {
		return s.noRoom(name)
	}
	if r.Seen == nil {
		r.Seen = map[string]time.Time{}
	}
	r.Seen[name] = s.now()
	return s.snapshotSince(r, name, knownBoard)
}

// noRoom tells a removed player why, once.
func (s *Service) noRoom(name string) string {
	if _, ok := s.kicked[name]; ok {
		delete(s.kicked, name)
		return fail("The host removed you from the room")
	}
	return fail("No room")
}
