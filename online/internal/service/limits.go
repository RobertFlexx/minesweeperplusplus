package service

import (
	"net"
	"time"
)

// A full limiter evicts rather than refuses, so a flood cannot lock everyone out.
const maxRateKeys = 16384

type rate struct {
	Start time.Time
	N     int
}

type limiter struct {
	entries map[string]rate
	max     int
}

func newLimiter(max int) limiter { return limiter{entries: map[string]rate{}, max: max} }

// hit counts an event and reports whether key is over n per period.
func (l *limiter) hit(key string, n int, period time.Duration, now time.Time) bool {
	r, ok := l.entries[key]
	if !ok || now.Sub(r.Start) >= period {
		r = rate{Start: now}
	}
	if r.N >= n {
		return true
	}
	if !ok && l.max > 0 && len(l.entries) >= l.max {
		l.evict(now)
	}
	r.N++
	l.entries[key] = r
	return false
}

// evict drops expired windows, then random ones until an eighth is free.
func (l *limiter) evict(now time.Time) {
	l.prune(now)
	target := l.max - l.max/8
	for k := range l.entries {
		if len(l.entries) <= target {
			break
		}
		delete(l.entries, k)
	}
}

// prune drops windows older than any period in use.
func (l *limiter) prune(now time.Time) {
	for k, v := range l.entries {
		if now.Sub(v.Start) > 2*time.Minute {
			delete(l.entries, k)
		}
	}
}

// rateKey groups IPv6 clients by /64 so rotating addresses gains nothing.
func rateKey(addr string) string {
	if host, _, err := net.SplitHostPort(addr); err == nil {
		addr = host
	}
	ip := net.ParseIP(addr)
	if ip == nil {
		return addr
	}
	if v4 := ip.To4(); v4 != nil {
		return v4.String()
	}
	return ip.Mask(net.CIDRMask(64, 128)).String() + "/64"
}
