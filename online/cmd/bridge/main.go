package main

/*
#include <stdint.h>
*/
import "C"
import (
	"context"
	"encoding/hex"
	"minesweeperplusplus/online/internal/transport"
	"strings"
	"sync"
	"unsafe"
)

var bridge struct {
	sync.Mutex
	url, token, result string
	busy               bool
	generation         uint64
	cancel             context.CancelFunc
}
var client = transport.Client()

//export ms_connect
func ms_connect(p *C.char, n C.int) C.int {
	if p == nil || n < 1 || n > 512 {
		return 0
	}
	url, e := transport.Endpoint(C.GoStringN(p, n))
	bridge.Lock()
	defer bridge.Unlock()
	if bridge.cancel != nil {
		bridge.cancel()
	}
	bridge.generation++
	bridge.busy = false
	bridge.result = ""
	bridge.token = ""
	bridge.url = ""
	if e != nil {
		bridge.result = "error\t" + e.Error() + "\n"
		return 0
	}
	bridge.url = url
	return 1
}

//export ms_send
func ms_send(p *C.char, n C.int) C.int {
	if p == nil || n < 1 || n > transport.MaxMessage {
		return 0
	}
	cmd := C.GoStringN(p, n)
	bridge.Lock()
	defer bridge.Unlock()
	if bridge.busy || bridge.result != "" || bridge.url == "" {
		return 0
	}
	bridge.busy = true
	g, url, token := bridge.generation, bridge.url, bridge.token
	ctx, cancel := context.WithCancel(context.Background())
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
			out = "auth\t" + parts[2] + "\n"
		}
		if (cmd == "logout" || strings.HasPrefix(cmd, "change_password\t")) && strings.HasPrefix(out, "ok\t") {
			bridge.token = ""
		}
		if out == "error\tSign in first\n" {
			bridge.token = ""
		}
		bridge.result = out
	}()
	return 1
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
	return C.int(n)
}

//export ms_reset
func ms_reset() {
	bridge.Lock()
	defer bridge.Unlock()
	if bridge.cancel != nil {
		bridge.cancel()
	}
	bridge.generation++
	bridge.url = ""
	bridge.token = ""
	bridge.result = ""
	bridge.busy = false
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
