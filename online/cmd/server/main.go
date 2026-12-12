// Command server runs the Minesweeper++ multiplayer server.
package main

import (
	"context"
	"crypto/tls"
	"encoding/hex"
	"flag"
	"fmt"
	"io"
	"log"
	"mime"
	"minesweeperplusplus/online/internal/service"
	"minesweeperplusplus/online/internal/transport"
	"net"
	"net/http"
	"os"
	"os/signal"
	"path/filepath"
	"strings"
	"syscall"
	"time"
)

// clientAddr returns the address used for per-client rate limits. A plain
// HTTP request from loopback comes from a local reverse proxy such as
// cloudflared, so its CF-Connecting-IP header names the real client. The
// header is ignored on every other request, where a client could forge it.
func clientAddr(r *http.Request) string {
	if r.TLS != nil {
		return r.RemoteAddr
	}
	host, _, err := net.SplitHostPort(r.RemoteAddr)
	if err != nil || !transport.Loopback(host) {
		return r.RemoteAddr
	}
	if ip := net.ParseIP(strings.TrimSpace(r.Header.Get("CF-Connecting-IP"))); ip != nil {
		return ip.String()
	}
	return r.RemoteAddr
}

// Held waits get their own pool: every online player keeps one open.
const maxWaits = 2048

func handler(s *service.Service) http.Handler {
	m := http.NewServeMux()
	slots := make(chan struct{}, 64)
	waits := make(chan struct{}, maxWaits)
	m.HandleFunc("GET /healthz", func(w http.ResponseWriter, r *http.Request) {
		w.Header().Set("Cache-Control", "no-store")
		_, _ = io.WriteString(w, "ok\n")
	})
	m.HandleFunc("GET /readyz", func(w http.ResponseWriter, r *http.Request) {
		w.Header().Set("Cache-Control", "no-store")
		if !s.Ready() {
			http.Error(w, "Storage unavailable", 503)
			return
		}
		_, _ = io.WriteString(w, "ok\n")
	})
	m.HandleFunc("POST /v1/command", func(w http.ResponseWriter, r *http.Request) {
		if r.TLS == nil {
			host, _, _ := net.SplitHostPort(r.RemoteAddr)
			if !transport.Loopback(host) {
				http.Error(w, "TLS required", 403)
				return
			}
		}
		media, _, err := mime.ParseMediaType(r.Header.Get("Content-Type"))
		if err != nil || media != "text/plain" {
			http.Error(w, "Unsupported content type", 415)
			return
		}
		if r.Header.Get("Origin") != "" || r.Header.Get("Sec-Fetch-Site") != "" {
			http.Error(w, "Browser requests are not supported", 403)
			return
		}
		token := ""
		if a := r.Header.Get("Authorization"); a != "" {
			if !strings.HasPrefix(a, "Bearer ") {
				http.Error(w, "Invalid authorization", 401)
				return
			}
			token = strings.TrimPrefix(a, "Bearer ")
			if len(token) != 64 {
				http.Error(w, "Invalid authorization", 401)
				return
			}
			if _, e := hex.DecodeString(token); e != nil {
				http.Error(w, "Invalid authorization", 401)
				return
			}
		}
		// read first so a slow upload cannot hold a slot
		r.Body = http.MaxBytesReader(w, r.Body, transport.MaxMessage)
		b, e := io.ReadAll(r.Body)
		if e != nil {
			http.Error(w, "Bad request", 400)
			return
		}
		pool := slots
		if strings.HasPrefix(string(b), "wait\t") {
			pool = waits
			// the server's timeouts would cut a held request short
			rc := http.NewResponseController(w)
			deadline := time.Now().Add(s.WaitHold() + 15*time.Second)
			_ = rc.SetReadDeadline(time.Time{})
			_ = rc.SetWriteDeadline(deadline)
		}
		select {
		case pool <- struct{}{}:
			defer func() { <-pool }()
		default:
			http.Error(w, "Server busy", 503)
			return
		}
		out := s.CommandContext(r.Context(), token, clientAddr(r), string(b))
		if r.Context().Err() != nil {
			return
		}
		w.Header().Set("Content-Type", "text/plain; charset=utf-8")
		w.Header().Set("Cache-Control", "no-store")
		w.Header().Set("X-Content-Type-Options", "nosniff")
		_, _ = io.WriteString(w, out)
	})
	return m
}

func main() {
	addr := flag.String("listen", "127.0.0.1:8848", "listen address")
	path := flag.String("data", "data/accounts.json", "database file")
	cert := flag.String("cert", "", "TLS certificate")
	key := flag.String("key", "", "TLS private key")
	registration := flag.Bool("registration", true, "allow new accounts")
	maxConns := flag.Int("max-conns", 2048, "most open connections; each online player keeps one")
	backup := flag.String("backup", "", "write a standalone backup and exit")
	check := flag.Bool("check-data", false, "recover and check the database, then exit")
	admin := flag.String("admin", "", "disable, enable or reset-password")
	account := flag.String("account", "", "account name for admin action")
	flag.Parse()
	host, _, e := net.SplitHostPort(*addr)
	if e != nil {
		log.Fatal(e)
	}
	if (*cert == "") != (*key == "") {
		log.Fatal("Both TLS files are required")
	}
	if *cert == "" && !transport.Loopback(host) {
		log.Fatal("Remote listening requires TLS")
	}
	absolute, err := filepath.Abs(*path)
	if err != nil {
		log.Fatal(err)
	}
	if err = os.MkdirAll(filepath.Dir(absolute), 0700); err != nil {
		log.Fatal(err)
	}
	parent, err := filepath.EvalSymlinks(filepath.Dir(absolute))
	if err != nil {
		log.Fatal(err)
	}
	*path = filepath.Join(parent, filepath.Base(absolute))
	if st, err := os.Lstat(*path); err == nil {
		if !st.Mode().IsRegular() {
			log.Fatal("Database must be a regular file")
		}
	} else if !os.IsNotExist(err) || *backup != "" || *admin != "" || *check {
		log.Fatal(err)
	}
	lock, e := lockDatabase(*path)
	if e != nil {
		log.Fatal(e)
	}
	defer lock.Close()
	s, e := service.New(*path)
	if e != nil {
		log.Fatal(e)
	}
	if *backup != "" {
		if e = s.Backup(*backup); e != nil {
			log.Fatal(e)
		}
		return
	}
	if *admin != "" {
		result, err := s.Admin(*admin, *account)
		if err != nil {
			log.Fatal(err)
		}
		if err = s.Flush(); err != nil {
			log.Fatal(err)
		}
		if result != "" {
			fmt.Println(result)
		}
		return
	}
	if *check {
		log.Print("Database OK")
		return
	}
	s.SetRegistration(*registration)
	srv := &http.Server{TLSConfig: &tls.Config{MinVersion: tls.VersionTLS12}, Addr: *addr, Handler: handler(s), ReadHeaderTimeout: 3 * time.Second, ReadTimeout: 8 * time.Second, WriteTimeout: 12 * time.Second, IdleTimeout: 30 * time.Second, MaxHeaderBytes: 8192}
	ctx, stop := signal.NotifyContext(context.Background(), os.Interrupt, syscall.SIGTERM)
	defer stop()
	shutdownDone := make(chan error, 1)
	go func() {
		<-ctx.Done()
		c, cancel := context.WithTimeout(context.Background(), 15*time.Second)
		defer cancel()
		shutdownDone <- srv.Shutdown(c)
	}()
	ln, e := net.Listen("tcp", *addr)
	if e != nil {
		log.Fatal(e)
	}
	ln = limitListener(ln, max(64, *maxConns))
	defer ln.Close()
	go func() {
		ticker := time.NewTicker(15 * time.Second)
		defer ticker.Stop()
		for {
			select {
			case <-ctx.Done():
				return
			case <-ticker.C:
				s.Maintain()
			}
		}
	}()
	log.Print("Listening on ", ln.Addr())
	if *cert != "" {
		e = srv.ServeTLS(ln, *cert, *key)
	} else {
		e = srv.Serve(ln)
	}
	if e != nil && e != http.ErrServerClosed {
		log.Fatal(e)
	}
	if ctx.Err() != nil {
		if err := <-shutdownDone; err != nil {
			log.Print("shutdown: ", err)
			_ = srv.Close()
		}
	}
	if err := s.Flush(); err != nil {
		log.Print("shutdown: ", err)
		os.Exit(1)
	}
}
