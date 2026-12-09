package service

import (
	"net"
	"time"
)

// maxRateKeys bounds the general limiter. Unauthenticated clients can only
// add per-address keys, so reaching it evicts entries instead of refusing new
// clients: a full table must never lock everyone out.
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

// hit counts one event for key and reports whether the key is over n events
// in the current period.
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

// evict drops finished windows, then arbitrary entries (map order is random)
// until an eighth of the table is free, so floods cost amortized O(1).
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

// prune drops windows that can no longer limit anything. Every period in use
// is at most a minute.
func (l *limiter) prune(now time.Time) {
	for k, v := range l.entries {
		if now.Sub(v.Start) > 2*time.Minute {
			delete(l.entries, k)
		}
	}
}

// rateKey names the network a request came from. IPv6 clients are grouped by
// /64, the smallest block a home or cloud network normally receives, so
// rotating addresses inside one network does not multiply its budget.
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
