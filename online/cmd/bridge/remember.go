package main

import (
	"encoding/hex"
	"encoding/json"
	"io"
	"os"
	"path/filepath"
)

// The client remembers the last server and player name, and with "keep me
// signed in" also the session token. The token stays inside the bridge: the
// game only ever learns the server and name.
type remembered struct {
	Server, Name, Token string
	Keep                bool
}

// configDir is replaced in tests so they never touch the player's files.
var configDir = os.UserConfigDir

func rememberPath() (string, error) {
	dir, err := configDir()
	if err != nil {
		return "", err
	}
	return filepath.Join(dir, "minesweeper-plus", "online.json"), nil
}

func loadRemembered() (remembered, bool) {
	var r remembered
	path, err := rememberPath()
	if err != nil {
		return r, false
	}
	f, err := os.Open(path)
	if err != nil {
		return r, false
	}
	defer f.Close()
	b, err := io.ReadAll(io.LimitReader(f, 4097))
	if err != nil || len(b) > 4096 || json.Unmarshal(b, &r) != nil || !validName(r.Name) {
		return remembered{}, false
	}
	if _, err := hex.DecodeString(r.Token); err != nil || (r.Token != "" && len(r.Token) != 64) {
		r.Token = ""
	}
	return r, true
}

func saveRemembered(r remembered) error {
	path, err := rememberPath()
	if err != nil {
		return err
	}
	if err = os.MkdirAll(filepath.Dir(path), 0700); err != nil {
		return err
	}
	b, err := json.Marshal(r)
	if err != nil {
		return err
	}
	f, err := os.CreateTemp(filepath.Dir(path), ".online-*")
	if err != nil {
		return err
	}
	defer os.Remove(f.Name())
	if _, err = f.Write(b); err == nil {
		err = f.Sync()
	}
	if ce := f.Close(); err == nil {
		err = ce
	}
	if err != nil {
		return err
	}
	return os.Rename(f.Name(), path)
}

// forgetToken drops a remembered token once it stops working or the player
// signs out, keeping the server and name for the sign-in form.
func forgetToken(token string) {
	r, ok := loadRemembered()
	if !ok || r.Token == "" || r.Token != token {
		return
	}
	r.Token = ""
	_ = saveRemembered(r)
}
