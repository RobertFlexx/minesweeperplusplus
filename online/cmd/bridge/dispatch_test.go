package main

import (
	"io"
	"net/http"
	"net/http/httptest"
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
	if submit("leave") {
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
