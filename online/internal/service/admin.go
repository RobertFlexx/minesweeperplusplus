package service

import (
	"encoding/hex"
	"errors"
	"strings"
)

// Admin is intended for the offline server command, under the database lock.
func (s *Service) Admin(action, name string) (string, error) {
	name = strings.ToLower(name)
	s.mu.Lock()
	defer s.mu.Unlock()
	a, ok := s.data.Accounts[name]
	if !ok {
		return "", errors.New("account not found")
	}
	result := ""
	switch action {
	case "disable":
		a.Disabled = true
	case "enable":
		a.Disabled = false
	case "reset-password":
		password, err := randomHex(20)
		if err != nil {
			return "", err
		}
		salt, err := randomHex(16)
		if err != nil {
			return "", err
		}
		a.Salt = salt
		a.Hash = hex.EncodeToString(passwordHash(password, salt))
		result = password
	default:
		return "", errors.New("unknown admin action")
	}
	// Every action signs the account out everywhere, including remembered devices.
	a.Sessions = nil
	if err := s.commit(transaction{Accounts: map[string]Account{name: a}}); err != nil {
		return "", err
	}
	s.dropSessions(name)
	return result, nil
}
