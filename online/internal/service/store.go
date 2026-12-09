package service

import (
	"crypto/hmac"
	"crypto/rand"
	"crypto/sha256"
	"encoding/hex"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"minesweeperplusplus/online/internal/game"
	"os"
	"path/filepath"
)

const rounds = 600000
const maxDatabaseBytes = 256 << 20

func randomHex(n int) (string, error) {
	b := make([]byte, n)
	if _, e := rand.Read(b); e != nil {
		return "", e
	}
	return hex.EncodeToString(b), nil
}
func passwordHash(password, salt string) []byte {
	// PBKDF2-HMAC-SHA256, one 32-byte block.
	mac := hmac.New(sha256.New, []byte(password))
	mac.Write([]byte(salt))
	mac.Write([]byte{0, 0, 0, 1})
	u := mac.Sum(nil)
	out := append([]byte(nil), u...)
	for i := 1; i < rounds; i++ {
		mac.Reset()
		mac.Write(u)
		u = mac.Sum(u[:0])
		for j := range out {
			out[j] ^= u[j]
		}
	}
	return out
}

type Account struct {
	Name, Salt, Hash, Cloud, Daily, DailyComplete string
	Disabled                                      bool            `json:",omitempty"`
	Sessions                                      []StoredSession `json:",omitempty"`
}
type Stage struct {
	Difficulty int
	Seed       uint64
	Moves      []game.Move
}
type Score struct {
	Generator       int `json:",omitempty"`
	Name, Mode, Day string
	Difficulty      int
	MS              int64
	Seed            uint64
	Moves           []game.Move
	Stages          []Stage `json:",omitempty"`
}
type disk struct {
	Sequence uint64 `json:",omitempty"`
	Secret   string
	Accounts map[string]Account
	Scores   []Score
}

func load(path string) (disk, error) {
	var d disk
	f, e := os.Open(path)
	if errors.Is(e, os.ErrNotExist) {
		s, e := randomHex(32)
		return disk{Secret: s, Accounts: map[string]Account{}}, e
	}
	if e != nil {
		return d, e
	}
	defer f.Close()
	b, e := io.ReadAll(io.LimitReader(f, maxDatabaseBytes+1))
	if e != nil {
		return d, e
	}
	if len(b) > maxDatabaseBytes {
		return d, errors.New("database too large")
	}
	e = json.Unmarshal(b, &d)
	if e == nil {
		if d.Accounts == nil || len(d.Secret) != 64 || len(d.Accounts) > maxAccounts || len(d.Scores) > maxScores {
			return d, errors.New("invalid database")
		}
		if _, err := hex.DecodeString(d.Secret); err != nil {
			return d, errors.New("invalid database secret")
		}
		for name, a := range d.Accounts {
			if !validName(name) || a.Name != name || (len(a.Hash) != 64 || len(a.Salt) != 32) || len(a.Cloud) > maxCloud*2 {
				return d, fmt.Errorf("invalid account record: %s", name)
			}
			if _, err := hex.DecodeString(a.Hash); err != nil {
				return d, errors.New("invalid password hash")
			}
			if _, err := hex.DecodeString(a.Salt); err != nil {
				return d, errors.New("invalid password salt")
			}
			if len(a.Sessions) > maxDeviceSessions {
				return d, fmt.Errorf("too many sessions: %s", name)
			}
			for _, v := range a.Sessions {
				if _, err := hex.DecodeString(v.Hash); err != nil || len(v.Hash) != 64 {
					return d, fmt.Errorf("invalid session: %s", name)
				}
			}
		}
	}
	return d, e
}
func save(path string, d disk) error {
	b, e := json.Marshal(d)
	if e != nil {
		return e
	}
	if len(b) > maxDatabaseBytes {
		return errors.New("database too large")
	}
	return atomicWrite(path, b)
}

func atomicWrite(path string, b []byte) error {
	var e error
	dir := filepath.Dir(path)
	if e = os.MkdirAll(dir, 0700); e != nil {
		return e
	}
	f, e := os.CreateTemp(dir, ".ms-*")
	if e != nil {
		return e
	}
	defer os.Remove(f.Name())
	if _, e = f.Write(b); e == nil {
		e = f.Sync()
	}
	ce := f.Close()
	if e == nil {
		e = ce
	}
	if e != nil {
		return e
	}
	if e = os.Rename(f.Name(), path); e != nil {
		return e
	}
	return syncDir(dir)
}
