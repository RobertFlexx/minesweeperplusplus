package service

import (
	"crypto/subtle"
	"encoding/hex"
	"time"
)

func (s *Service) changePassword(token string, p []string) string {
	if len(p) != 3 || len(p[1]) < 8 || len(p[1]) > 128 || len(p[2]) < 15 || len(p[2]) > 128 {
		return fail("New passwords need 15-128 characters")
	}
	if p[1] == p[2] {
		return fail("Choose a different password")
	}
	s.mu.Lock()
	ss, ok := s.sessions[token]
	if !ok || !s.now().Before(ss.Expiry) {
		s.mu.Unlock()
		return fail("Sign in first")
	}
	if s.membership[ss.Name] != "" {
		s.mu.Unlock()
		return fail("Leave your room first")
	}
	a := s.data.Accounts[ss.Name]
	if a.Disabled || s.limited("password:"+ss.Name, 4, time.Minute) {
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
	expected, _ := hex.DecodeString(a.Hash)
	if subtle.ConstantTimeCompare(passwordHash(p[1], a.Salt), expected) != 1 {
		return fail("Incorrect password")
	}
	salt, err := randomHex(16)
	if err != nil {
		return fail("Server error")
	}
	hash := hex.EncodeToString(passwordHash(p[2], salt))
	s.mu.Lock()
	defer s.mu.Unlock()
	current, ok := s.sessions[token]
	latest := s.data.Accounts[ss.Name]
	if !ok || !s.now().Before(current.Expiry) || current.Name != ss.Name || latest.Hash != a.Hash || latest.Salt != a.Salt || latest.Disabled {
		return fail("Sign in first")
	}
	if s.membership[ss.Name] != "" {
		return fail("Leave your room first")
	}
	latest.Salt = salt
	latest.Hash = hash
	if err = s.commit(transaction{Accounts: map[string]Account{ss.Name: latest}}); err != nil {
		return fail("Could not save password")
	}
	for k, v := range s.sessions {
		if v.Name == ss.Name {
			delete(s.sessions, k)
		}
	}
	return okResponsePassword
}

const okResponsePassword = "ok\tPassword changed; sign in again\n"
