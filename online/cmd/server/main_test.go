package main

import (
	"minesweeperplusplus/online/internal/service"
	"minesweeperplusplus/online/internal/transport"
	"net/http/httptest"
	"path/filepath"
	"strings"
	"testing"
)

func TestRequestBoundaries(t *testing.T) {
	s, e := service.New(filepath.Join(t.TempDir(), "db.json"))
	if e != nil {
		t.Fatal(e)
	}
	h := handler(s)
	cases := []struct {
		method, path, body, content, auth, origin, remote string
		status                                            int
	}{
		{"GET", "/healthz", "", "", "", "", "127.0.0.1:1234", 200},
		{"GET", "/v1/command", "", "", "", "", "127.0.0.1:1234", 405},
		{"POST", "/v1/command", "rooms", "text/plain", "", "", "198.51.100.1:1234", 403},
		{"POST", "/v1/command", "rooms", "application/json", "", "", "127.0.0.1:1234", 415},
		{"POST", "/v1/command", "rooms", "text/plain", "Basic secret", "", "127.0.0.1:1234", 401},
		{"POST", "/v1/command", "rooms", "text/plain", "Bearer " + strings.Repeat("g", 64), "", "127.0.0.1:1234", 401},
		{"POST", "/v1/command", "rooms", "text/plain", "", "https://example.org", "127.0.0.1:1234", 403},
		{"POST", "/v1/command", strings.Repeat("a", transport.MaxMessage+1), "text/plain", "", "", "127.0.0.1:1234", 400},
		{"POST", "/v1/command", "rooms", "text/plain", "", "", "127.0.0.1:1234", 200},
	}
	for i, c := range cases {
		r := httptest.NewRequest(c.method, c.path, strings.NewReader(c.body))
		r.RemoteAddr = c.remote
		r.Header.Set("Content-Type", c.content)
		r.Header.Set("Authorization", c.auth)
		r.Header.Set("Origin", c.origin)
		w := httptest.NewRecorder()
		h.ServeHTTP(w, r)
		if w.Code != c.status {
			t.Errorf("case %d: %d != %d", i, w.Code, c.status)
		}
	}
}

func TestDatabaseLock(t *testing.T) {
	path := filepath.Join(t.TempDir(), "db.json")
	a, e := lockDatabase(path)
	if e != nil {
		t.Fatal(e)
	}
	if b, e := lockDatabase(path); e == nil {
		b.Close()
		a.Close()
		t.Fatal("second writer allowed")
	}
	a.Close()
	b, e := lockDatabase(path)
	if e != nil {
		t.Fatal(e)
	}
	b.Close()
}
