package transport

import (
	"context"
	"net/http"
	"net/http/httptest"
	"testing"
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
