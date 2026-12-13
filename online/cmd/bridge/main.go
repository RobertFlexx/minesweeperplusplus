package main

/*
#include <stdint.h>
*/
import "C"
import (
	"context"
	"encoding/hex"
	"errors"
	"minesweeperplusplus/online/internal/transport"
	"strings"
	"sync"
	"unsafe"
)

// ms_remember modes; nothing is written to disk until the game picks one.
const (
	rememberOff     = -1
	rememberAddress = 0 // server and player name
	rememberSession = 1 // also stay signed in
)

var bridge struct {
	sync.Mutex
	url, token, result string
	server             string // normalized address, stored for the sign-in form
	command            string
	busy               bool
	generation         uint64
	cancel             context.CancelFunc
	remember           int
}
var client = transport.Client()

const maxAddress = 512

func init() { bridge.remember = rememberOff }

// resetLocked drops the connection, token and any in-flight request.
func resetLocked() {
	if bridge.cancel != nil {
		bridge.cancel()
	}
	bridge.generation++
	bridge.url = ""
	bridge.server = ""
	bridge.token = ""
	bridge.result = ""
	bridge.command = ""
	bridge.busy = false
}

//export ms_connect
func ms_connect(p *C.char, n C.int) C.int {
	raw := ""
	if p != nil && n > 0 && n <= maxAddress+1 {
		raw = C.GoStringN(p, n)
	}
	if connect(raw) {
		return 1
	}
	return 0
}

// connect leaves an error to poll on failure; the game waits for one.
func connect(raw string) bool {
	url, e := transport.Endpoint(raw)
	if len(raw) > maxAddress {
		e = errors.New("Server address too long")
	}
	bridge.Lock()
	defer bridge.Unlock()
	resetLocked()
	if e != nil {
		bridge.result = "error\t" + e.Error() + "\n"
		return false
	}
	bridge.url = url
	bridge.server = strings.TrimSuffix(url, "/v1/command")
	return true
}

//export ms_remember
func ms_remember(mode C.int) {
	bridge.Lock()
	defer bridge.Unlock()
	switch mode {
	case rememberSession:
		bridge.remember = rememberSession
	case rememberAddress:
		bridge.remember = rememberAddress
		if r, ok := loadRemembered(); ok && (r.Token != "" || r.Keep) {
			r.Token, r.Keep = "", false
			_ = saveRemembered(r)
		}
	default:
		bridge.remember = rememberOff
	}
}

//export ms_restore
func ms_restore(p *C.char, capacity C.int) C.int {
	out := restore()
	n := len(out)
	if n == 0 {
		return 0
	}
	if p == nil || int(capacity) < n {
		return -C.int(n)
	}
	copy(unsafe.Slice((*byte)(unsafe.Pointer(p)), n), out)
	return C.int(n)
}

// restore returns "server\tname\tsigned\tkeep" and connects with a saved token.
func restore() string {
	r, ok := loadRemembered()
	if !ok {
		return ""
	}
	url, e := transport.Endpoint(r.Server)
	if e != nil {
		return ""
	}
	server := strings.TrimSuffix(url, "/v1/command")
	signed := "0"
	if r.Token != "" {
		bridge.Lock()
		resetLocked()
		bridge.url, bridge.server, bridge.token = url, server, r.Token
		bridge.Unlock()
		signed = "1"
	}
	keep := "0"
	if r.Keep {
		keep = "1"
	}
	return server + "\t" + r.Name + "\t" + signed + "\t" + keep
}

//export ms_send
func ms_send(p *C.char, n C.int) C.int {
	if p == nil || n < 1 || n > transport.MaxMessage {
		return 0
	}
	if submit(C.GoStringN(p, n)) {
		return 1
	}
	return 0
}

func submit(cmd string) bool {
	bridge.Lock()
	defer bridge.Unlock()
	if bridge.url == "" {
		return false
	}
	if bridge.busy || bridge.result != "" {
		// A pending read may be dropped for whatever comes next.
		if bridge.command != "read" {
			return false
		}
		if bridge.cancel != nil {
			bridge.cancel()
		}
		bridge.generation++
		bridge.result = ""
	}
	// Only a marker is kept, never credentials or chat text.
	bridge.command = "action"
	if cmd == "state" || cmd == "rooms" || strings.HasPrefix(cmd, "wait\t") || strings.HasPrefix(cmd, "avatars\t") {
		bridge.command = "read"
	}
	bridge.busy = true
	g, url, token := bridge.generation, bridge.url, bridge.token
	ctx, cancel := context.WithTimeout(context.Background(), transport.Timeout(cmd))
	bridge.cancel = cancel
	go func() {
		defer cancel()
		out, e := transport.Request(ctx, client, url, token, cmd)
		bridge.Lock()
		defer bridge.Unlock()
		if g != bridge.generation {
			return
		}
		bridge.busy = false
		if e != nil {
			bridge.result = "error\t" + e.Error() + "\n"
			return
		}
		if strings.HasPrefix(out, "auth\t") {
			parts := strings.Split(strings.TrimSuffix(out, "\n"), "\t")
			if len(parts) != 3 || len(parts[1]) != 64 || !validName(parts[2]) || !(strings.HasPrefix(cmd, "login\t") || strings.HasPrefix(cmd, "register\t")) {
				bridge.result = "error\tInvalid login response\n"
				return
			}
			if _, err := hex.DecodeString(parts[1]); err != nil {
				bridge.result = "error\tInvalid login response\n"
				return
			}
			bridge.token = parts[1]
			if bridge.remember != rememberOff {
				r := remembered{Server: bridge.server, Name: parts[2], Keep: bridge.remember == rememberSession}
				if r.Keep {
					r.Token = parts[1]
				}
				_ = saveRemembered(r)
			}
			out = "auth\t" + parts[2] + "\n"
		}
		signedOut := (cmd == "logout" || strings.HasPrefix(cmd, "change_password\t")) && strings.HasPrefix(out, "ok\t")
		if signedOut || out == "error\tSign in first\n" {
			// only touches a file holding this token
			forgetToken(bridge.token)
			bridge.token = ""
		}
		bridge.result = out
	}()
	return true
}

//export ms_poll
func ms_poll(p *C.char, cap C.int) C.int {
	bridge.Lock()
	defer bridge.Unlock()
	if bridge.result == "" {
		return 0
	}
	n := len(bridge.result)
	if p == nil || int(cap) < n {
		return -C.int(n)
	}
	copy(unsafe.Slice((*byte)(unsafe.Pointer(p)), n), bridge.result)
	bridge.result = ""
	bridge.command = ""
	return C.int(n)
}

//export ms_reset
func ms_reset() {
	bridge.Lock()
	defer bridge.Unlock()
	resetLocked()
}
func validName(s string) bool {
	if len(s) < 3 || len(s) > 20 {
		return false
	}
	for _, c := range s {
		if !(c >= 'a' && c <= 'z' || c >= '0' && c <= '9' || c == '_') {
			return false
		}
	}
	return true
}
func main() {}
