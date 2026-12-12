package main

import (
	"crypto/tls"
	"io"
	"minesweeperplusplus/online/internal/service"
	"minesweeperplusplus/online/internal/transport"
	"net/http"
	"net/http/httptest"
	"path/filepath"
	"strings"
	"testing"
	"time"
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

func TestClientAddr(t *testing.T) {
	cases := []struct {
		remote, header string
		tls            bool
		want           string
	}{
		{"127.0.0.1:1234", "203.0.113.7", false, "203.0.113.7"},
		{"[::1]:1234", "2001:db8::1", false, "2001:db8::1"},
		{"127.0.0.1:1234", "", false, "127.0.0.1:1234"},
		{"127.0.0.1:1234", "not-an-ip", false, "127.0.0.1:1234"},
		{"198.51.100.1:1234", "203.0.113.7", false, "198.51.100.1:1234"},
		{"198.51.100.1:1234", "203.0.113.7", true, "198.51.100.1:1234"},
		{"127.0.0.1:1234", "203.0.113.7", true, "127.0.0.1:1234"},
	}
	for i, c := range cases {
		r := httptest.NewRequest("POST", "/v1/command", nil)
		r.RemoteAddr = c.remote
		if c.header != "" {
			r.Header.Set("CF-Connecting-IP", c.header)
		}
		if c.tls {
			r.TLS = &tls.ConnectionState{}
		}
		if got := clientAddr(r); got != c.want {
			t.Errorf("case %d: %q != %q", i, got, c.want)
		}
	}
}

func TestHeldWaitOutlivesServerTimeouts(t *testing.T) {
	s, err := service.New(filepath.Join(t.TempDir(), "db.json"))
	if err != nil {
		t.Fatal(err)
	}
	s.SetWaitHold(1500 * time.Millisecond)
	// sign-up hashing is slow, so set up with normal timeouts, then hold the
	// wait on a server whose timeouts are far below the hold
	setup := httptest.NewServer(handler(s))
	defer setup.Close()
	strict := httptest.NewUnstartedServer(handler(s))
	strict.Config.ReadTimeout = 300 * time.Millisecond
	strict.Config.WriteTimeout = 300 * time.Millisecond
	strict.Start()
	defer strict.Close()
	url := setup.URL
	post := func(token, body string) string {
		req, _ := http.NewRequest("POST", url+"/v1/command", strings.NewReader(body))
		req.Header.Set("Content-Type", "text/plain")
		if token != "" {
			req.Header.Set("Authorization", "Bearer "+token)
		}
		res, err := http.DefaultClient.Do(req)
		if err != nil {
			t.Fatal(err)
		}
		defer res.Body.Close()
		b, _ := io.ReadAll(res.Body)
		if res.StatusCode != 200 {
			t.Fatal(res.StatusCode, string(b))
		}
		return string(b)
	}
	token := strings.Split(post("", "register\twait_user\tcorrect-horse-battery"), "\t")[1]
	created := post(token, "create\trace\t0\t0")
	version := ""
	for _, l := range strings.Split(created, "\n") {
		if v, ok := strings.CutPrefix(l, "version\t"); ok {
			version = v
		}
	}
	url = strict.URL
	start := time.Now()
	out := post(token, "wait\t"+version)
	if !strings.Contains(out, "room\t") || time.Since(start) < 1400*time.Millisecond {
		t.Fatalf("held wait ended early after %v: %q", time.Since(start), out)
	}
}
