package main

import (
	"io"
	"net/http"
	"net/http/httptest"
	"os"
	"path/filepath"
	"runtime"
	"strings"
	"sync"
	"testing"
	"time"
)

func TestActionPreemptsState(t *testing.T) {
	stateStarted := make(chan struct{})
	release := make(chan struct{})
	server := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		b, _ := io.ReadAll(r.Body)
		if string(b) == "state" {
			close(stateStarted)
			select {
			case <-release:
			case <-r.Context().Done():
			}
			_, _ = io.WriteString(w, "old state\n")
		} else {
			_, _ = io.WriteString(w, "ok\tMove accepted\n")
		}
	}))
	defer server.Close()
	defer close(release)
	bridge.Lock()
	bridge.url = server.URL
	bridge.Unlock()
	defer ms_reset()
	if !submit("state") {
		t.Fatal("state rejected")
	}
	select {
	case <-stateStarted:
	case <-time.After(2 * time.Second):
		t.Fatal("state did not start")
	}
	if !submit("move\tROOM\t0\t1\topen") {
		t.Fatal("move blocked by state")
	}
	if submit("leave") || submit("rooms") {
		t.Fatal("mutation interrupted")
	}
	deadline := time.Now().Add(2 * time.Second)
	for time.Now().Before(deadline) {
		bridge.Lock()
		result := bridge.result
		bridge.Unlock()
		if result != "" {
			if result != "ok\tMove accepted\n" {
				t.Fatal(result)
			}
			return
		}
		time.Sleep(time.Millisecond)
	}
	t.Fatal("move timed out behind state")
}

func waitResult(t *testing.T) string {
	t.Helper()
	deadline := time.Now().Add(2 * time.Second)
	for time.Now().Before(deadline) {
		bridge.Lock()
		result := bridge.result
		bridge.result = ""
		bridge.Unlock()
		if result != "" {
			return result
		}
		time.Sleep(time.Millisecond)
	}
	t.Fatal("no result")
	return ""
}

func TestFailedConnectAlwaysReports(t *testing.T) {
	defer ms_reset()
	for _, raw := range []string{"", "ftp://example.org", "http://example.org", strings.Repeat("a", 600)} {
		if connect(raw) {
			t.Fatal("accepted", raw)
		}
		if r := waitResult(t); !strings.HasPrefix(r, "error\t") {
			t.Fatal(raw, r)
		}
	}
}

func TestRememberedSession(t *testing.T) {
	dir := t.TempDir()
	configDir = func() (string, error) { return dir, nil }
	defer func() { configDir = os.UserConfigDir }()
	const tok = "0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef"
	var seen []string
	var mu sync.Mutex
	server := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		b, _ := io.ReadAll(r.Body)
		mu.Lock()
		seen = append(seen, r.Header.Get("Authorization"))
		mu.Unlock()
		switch {
		case strings.HasPrefix(string(b), "login\t"):
			_, _ = io.WriteString(w, "auth\t"+tok+"\tplayer_one\n")
		case r.Header.Get("Authorization") == "Bearer "+tok && string(b) == "rooms":
			_, _ = io.WriteString(w, "error\tSign in first\n")
		case string(b) == "logout":
			_, _ = io.WriteString(w, "ok\tSigned out\n")
		default:
			_, _ = io.WriteString(w, "error\tNo room\n")
		}
	}))
	defer server.Close()
	defer ms_reset()
	ms_remember(rememberSession)
	defer ms_remember(rememberOff)
	if !connect(server.URL) || !submit("login\tplayer_one\tsecret-password") {
		t.Fatal("login not sent")
	}
	if r := waitResult(t); r != "auth\tplayer_one\n" {
		t.Fatal("token leaked to the game:", r)
	}
	b, err := os.ReadFile(filepath.Join(dir, "minesweeper-plus", "online.json"))
	if err != nil || !strings.Contains(string(b), tok) {
		t.Fatal("session not remembered", err)
	}
	if st, _ := os.Stat(filepath.Join(dir, "minesweeper-plus", "online.json")); st.Mode().Perm()&0077 != 0 && runtime.GOOS != "windows" {
		t.Fatal("remembered token readable by others")
	}
	ms_reset()
	if got := restore(); got != server.URL+"\tplayer_one\t1\t1" {
		t.Fatal(got)
	}
	if !submit("state") {
		t.Fatal("restored session unusable")
	}
	waitResult(t)
	mu.Lock()
	if seen[len(seen)-1] != "Bearer "+tok {
		t.Fatal("restored token not sent")
	}
	mu.Unlock()
	// An expired session is forgotten, but the address and name stay.
	if !submit("rooms") || waitResult(t) != "error\tSign in first\n" {
		t.Fatal("expiry not reported")
	}
	if got := restore(); got != server.URL+"\tplayer_one\t0\t1" {
		t.Fatal("expired token kept:", got)
	}
	// Opting out keeps no token at all.
	ms_remember(rememberAddress)
	if !connect(server.URL) || !submit("login\tplayer_one\tsecret-password") {
		t.Fatal("login not sent")
	}
	waitResult(t)
	if b, _ := os.ReadFile(filepath.Join(dir, "minesweeper-plus", "online.json")); strings.Contains(string(b), tok) {
		t.Fatal("token stored without keep-signed-in")
	}
	if got := restore(); got != server.URL+"\tplayer_one\t0\t0" {
		t.Fatal("keep choice not remembered:", got)
	}
	// signing out of a restored session forgets it, whatever the remember mode
	ms_remember(rememberSession)
	if !connect(server.URL) || !submit("login\tplayer_one\tsecret-password") {
		t.Fatal("login not sent")
	}
	waitResult(t)
	ms_reset()
	ms_remember(rememberOff)
	if got := restore(); !strings.HasSuffix(got, "\t1\t1") || !submit("logout") {
		t.Fatal("no restorable session:", got)
	}
	waitResult(t)
	if got := restore(); !strings.HasSuffix(got, "\t0\t1") {
		t.Fatal("signed-out token kept:", got)
	}
}

func TestReadsYieldToActions(t *testing.T) {
	release := make(chan struct{})
	server := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		b, _ := io.ReadAll(r.Body)
		if string(b) == "rooms" {
			select {
			case <-release:
			case <-r.Context().Done():
			}
		}
		_, _ = io.WriteString(w, "ok\t"+string(b)+"\n")
	}))
	defer server.Close()
	defer close(release)
	defer ms_reset()
	if !connect(server.URL) || !submit("rooms") {
		t.Fatal("refresh not sent")
	}
	if !submit("wait\t7") {
		t.Fatal("a wait could not replace a refresh")
	}
	if !submit("join\tABCD1234") || waitResult(t) != "ok\tjoin\tABCD1234\n" {
		t.Fatal("action blocked behind a refresh")
	}
}

func TestMovePreemptsAvatarLookup(t *testing.T) {
	started := make(chan struct{})
	release := make(chan struct{})
	server := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		b, _ := io.ReadAll(r.Body)
		if strings.HasPrefix(string(b), "avatars\t") {
			close(started)
			select {
			case <-release:
			case <-r.Context().Done():
			}
			_, _ = io.WriteString(w, "avatars\n")
			return
		}
		_, _ = io.WriteString(w, "ok\tmove\n")
	}))
	defer server.Close()
	defer close(release)
	defer ms_reset()
	if !connect(server.URL) || !submit("avatars\talice") {
		t.Fatal("lookup not sent")
	}
	select {
	case <-started:
	case <-time.After(2 * time.Second):
		t.Fatal("lookup never started")
	}
	if !submit("move\tABCD1234\t0\t1\tflag") || waitResult(t) != "ok\tmove\n" {
		t.Fatal("lookup blocked input or replaced the move response")
	}
}
