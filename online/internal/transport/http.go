package transport

import (
	"context"
	"crypto/tls"
	"fmt"
	"io"
	"net"
	"net/http"
	"net/url"
	"strings"
	"time"
)

const MaxMessage = 32768

func Loopback(host string) bool {
	if strings.EqualFold(host, "localhost") {
		return true
	}
	ip := net.ParseIP(host)
	return ip != nil && ip.IsLoopback()
}

// Endpoint returns the command URL for a server address; without a scheme it
// uses https, or http for this computer.
func Endpoint(raw string) (string, error) {
	raw = strings.TrimSpace(raw)
	if raw != "" && !strings.Contains(raw, "://") {
		scheme := "https://"
		if u, e := url.Parse(scheme + raw); e == nil && Loopback(u.Hostname()) {
			scheme = "http://"
		}
		raw = scheme + raw
	}
	u, e := url.Parse(raw)
	if e != nil || u.Hostname() == "" || u.User != nil || u.RawQuery != "" || u.Fragment != "" || (u.Path != "" && u.Path != "/") {
		return "", fmt.Errorf("Use a server URL, including http:// or https://")
	}
	if u.Scheme != "https" && (u.Scheme != "http" || !Loopback(u.Hostname())) {
		return "", fmt.Errorf("HTTPS required for remote servers")
	}
	return strings.TrimRight(u.String(), "/") + "/v1/command", nil
}
func Client() *http.Client {
	tr := http.DefaultTransport.(*http.Transport).Clone()
	// Never send local credentials through an environment-configured proxy.
	tr.Proxy = nil
	// resume TLS sessions after idle spells
	tr.TLSClientConfig = &tls.Config{MinVersion: tls.VersionTLS12, ClientSessionCache: tls.NewLRUClientSessionCache(8)}
	tr.ForceAttemptHTTP2 = true
	tr.MaxIdleConnsPerHost = 4
	tr.MaxConnsPerHost = 4
	// under the server's 30 s idle timeout, so requests never hit a closing connection
	tr.IdleConnTimeout = 25 * time.Second
	tr.MaxResponseHeaderBytes = 8192
	dial := &net.Dialer{Timeout: 3 * time.Second, KeepAlive: 30 * time.Second}
	tr.DialContext = func(ctx context.Context, network, addr string) (net.Conn, error) {
		host, port, err := net.SplitHostPort(addr)
		if err != nil {
			return nil, err
		}
		if strings.EqualFold(host, "localhost") {
			addr = net.JoinHostPort("127.0.0.1", port)
		}
		return dial.DialContext(ctx, network, addr)
	}
	// each request sets a deadline; waits are held open by the server
	return &http.Client{Transport: tr, CheckRedirect: func(*http.Request, []*http.Request) error { return http.ErrUseLastResponse }}
}

// Timeout is how long a command may take, including a wait's hold.
func Timeout(command string) time.Duration {
	if strings.HasPrefix(command, "wait\t") {
		return 40 * time.Second
	}
	return 10 * time.Second
}
func Request(ctx context.Context, c *http.Client, url, token, command string) (string, error) {
	if len(command) == 0 || len(command) > MaxMessage {
		return "", fmt.Errorf("Command too long")
	}
	req, e := http.NewRequestWithContext(ctx, "POST", url, strings.NewReader(command))
	if e != nil {
		return "", e
	}
	req.Header.Set("Content-Type", "text/plain")
	if token != "" {
		req.Header.Set("Authorization", "Bearer "+token)
	}
	res, e := c.Do(req)
	if e != nil {
		return "", fmt.Errorf("Connection failed")
	}
	defer res.Body.Close()
	if res.StatusCode != 200 {
		// Drain a short error page so the connection can be reused.
		_, _ = io.Copy(io.Discard, io.LimitReader(res.Body, 4096))
		return "", fmt.Errorf("Server HTTP %d", res.StatusCode)
	}
	b, e := io.ReadAll(io.LimitReader(res.Body, MaxMessage+1))
	if e != nil || len(b) == 0 || len(b) > MaxMessage {
		return "", fmt.Errorf("Invalid response")
	}
	return string(b), nil
}
