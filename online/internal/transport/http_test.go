package transport

import (
	"context"
	"net/http"
	"net/http/httptest"
	"testing"
	"time"
)

func TestEndpoint(t *testing.T) {
	for _, u := range []string{"http://example.org", "file:///tmp/x", "https://user:pass@example.org", "https://example.org/path"} {
		if _, e := Endpoint(u); e == nil {
			t.Fatal("accepted", u)
		}
	}
	for _, u := range []string{"http://127.0.0.1:8848", "http://[::1]:8848", "https://example.org"} {
		if _, e := Endpoint(u); e != nil {
			t.Fatal(e)
		}
	}
	for in, want := range map[string]string{
		" example.org/ ":      "https://example.org/v1/command",
		"localhost:8848":      "http://localhost:8848/v1/command",
		"127.0.0.1:8848":      "http://127.0.0.1:8848/v1/command",
		"example.org:8443":    "https://example.org:8443/v1/command",
		"HTTPS://example.org": "https://example.org/v1/command",
	} {
		if got, e := Endpoint(in); e != nil || got != want {
			t.Errorf("%q: %q %v", in, got, e)
		}
	}
	if _, e := Endpoint(""); e == nil {
		t.Fatal("empty address accepted")
	}
}
func TestTimeouts(t *testing.T) {
	if Timeout("wait\t3") <= 30*time.Second || Timeout("move\tX\t1\t2\topen") > 15*time.Second {
		t.Fatal("wait requests need longer than actions")
	}
}

func TestNoRedirect(t *testing.T) {
	s := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) { http.Redirect(w, r, "/other", 307) }))
	defer s.Close()
	if _, e := Request(context.Background(), Client(), s.URL, "secret", "rooms"); e == nil {
		t.Fatal("redirect followed")
	}
}

func TestTLSValidationAndBodyLimit(t *testing.T) {
	tlsServer := httptest.NewTLSServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) { w.Write([]byte("ok\n")) }))
	defer tlsServer.Close()
	if _, err := Request(context.Background(), Client(), tlsServer.URL, "", "rooms"); err == nil {
		t.Fatal("untrusted TLS accepted")
	}
	bodyServer := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) { w.Write(make([]byte, MaxMessage+1)) }))
	defer bodyServer.Close()
	if _, err := Request(context.Background(), Client(), bodyServer.URL, "", "rooms"); err == nil {
		t.Fatal("oversized response accepted")
	}
}

func TestEmptyReplyIsAnError(t *testing.T) {
	server := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {}))
	defer server.Close()
	if _, err := Request(context.Background(), Client(), server.URL, "", "state"); err == nil {
		t.Fatal("an empty response is indistinguishable from a pending request")
	}
}
