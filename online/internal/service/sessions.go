package service

import (
	"crypto/sha256"
	"encoding/hex"
	"time"
)

// Sessions are stored as SHA-256 hashes of their tokens, a few per account.
const sessionTTL = 30 * 24 * time.Hour
const sessionRenew = 15 * 24 * time.Hour
const maxDeviceSessions = 3

type StoredSession struct {
	Hash    string
	Expires int64
}

type session struct {
	Name   string
	Expiry time.Time
}

func tokenKey(token string) string {
	sum := sha256.Sum256([]byte(token))
	return hex.EncodeToString(sum[:])
}

// loadSessions rebuilds the in-memory table after recovery.
func (s *Service) loadSessions() {
	now := s.now()
	for name, a := range s.data.Accounts {
		if a.Disabled {
			continue
		}
		for _, v := range a.Sessions {
			if exp := time.Unix(v.Expires, 0); now.Before(exp) {
				s.sessions[v.Hash] = session{name, exp}
			}
		}
	}
}

// newSession adds a session to a and returns its token; the caller commits a.
// Sessions slices are replaced, not edited, as checkpoints read them unlocked.
func (s *Service) newSession(a *Account) (string, error) {
	token, err := randomHex(32)
	if err != nil {
		return "", err
	}
	now := s.now()
	kept := make([]StoredSession, 0, maxDeviceSessions+1)
	for _, v := range a.Sessions {
		if now.Before(time.Unix(v.Expires, 0)) {
			kept = append(kept, v)
		}
	}
	kept = append(kept, StoredSession{Hash: tokenKey(token), Expires: now.Add(sessionTTL).Unix()})
	if len(kept) > maxDeviceSessions {
		kept = kept[len(kept)-maxDeviceSessions:]
	}
	a.Sessions = kept
	return token, nil
}

// syncSessions makes the in-memory table match the sessions stored on a.
func (s *Service) syncSessions(a Account) {
	s.dropSessions(a.Name)
	if a.Disabled {
		return
	}
	now := s.now()
	for _, v := range a.Sessions {
		if exp := time.Unix(v.Expires, 0); now.Before(exp) {
			s.sessions[v.Hash] = session{a.Name, exp}
		}
	}
}

func (s *Service) dropSessions(name string) {
	for k, v := range s.sessions {
		if v.Name == name {
			delete(s.sessions, k)
		}
	}
}

// renew extends sessions past half their life, retrying a minute after a failed write.
func (s *Service) renew(key string, ss session) {
	now := s.now()
	if ss.Expiry.Sub(now) >= sessionRenew || now.Before(s.renewRetry) {
		return
	}
	a, ok := s.data.Accounts[ss.Name]
	if !ok {
		return
	}
	exp := now.Add(sessionTTL)
	sessions := append([]StoredSession(nil), a.Sessions...)
	found := false
	for i := range sessions {
		if sessions[i].Hash == key {
			sessions[i].Expires = exp.Unix()
			found = true
		}
	}
	if !found {
		// issued while storage was failing
		return
	}
	a.Sessions = sessions
	if s.commit(transaction{Accounts: map[string]Account{ss.Name: a}}) != nil {
		s.renewRetry = now.Add(time.Minute)
		return
	}
	s.sessions[key] = session{ss.Name, exp}
}

// closeSession removes the stored hash first, so a failed write cannot revive the token.
func (s *Service) closeSession(key, name string) error {
	a, ok := s.data.Accounts[name]
	if ok {
		kept := make([]StoredSession, 0, len(a.Sessions))
		for _, v := range a.Sessions {
			if v.Hash != key {
				kept = append(kept, v)
			}
		}
		if len(kept) != len(a.Sessions) {
			a.Sessions = kept
			if err := s.commit(transaction{Accounts: map[string]Account{name: a}}); err != nil {
				return err
			}
		}
	}
	delete(s.sessions, key)
	return nil
}
