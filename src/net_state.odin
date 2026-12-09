package minesweeper

import rl "vendor:raylib"
import "core:fmt"
import "profile"
import "field"

Net_Text :: struct {
	data: [256]u8,
	n:    int,
}
net_set :: proc(t: ^Net_Text, s: string) {
	t.n = min(len(t.data), len(s))
	for i in 0 ..< t.n { t.data[i] = s[i] }
}
net_str :: proc(t: ^Net_Text) -> string { return string(t.data[:t.n]) }
net_int :: proc(s: string) -> (v: int, ok: bool) {
	if len(s) == 0 || len(s) > 10 { return 0, false }
	for c in s { if c < '0' || c > '9' { return 0, false }; v = v * 10 + int(c - '0') }
	return v, true
}
net_parts :: proc(s: string, out: []string) -> int {
	start, n := 0, 0
	for i in 0 ..= len(s) {
		if i == len(s) || s[i] == '\t' {
			if n == len(out) { return 0 }
			out[n] = s[start:i]; n += 1; start = i + 1
		}
	}
	return n
}
Net_Page :: enum {
	Login,
	Home,
	Room,
	Scores,
	Account,
}
Net_Board :: struct {
	w, h, mines, flags, revision, ms: int,
	phase:                            Net_Text,
	grid:                             [field.CAP]u8,
}
Net_Row :: struct {
	code, label: Net_Text,
}
net_active, net_signed, net_wait: bool
net_page: Net_Page
net_name, net_message, net_room, net_phase, net_role, net_turn, net_winner, net_room_mode: Net_Text
net_board: Net_Board
net_countdown: int
net_rows: [50]Net_Row
net_players: [8]Net_Text
net_player_names: [8]Net_Text
net_chats: [6]Net_Text
net_count, net_player_count, net_chat_count, net_list_page: int
net_mode, net_diff := 0, 0
net_private: bool
net_daily: Net_Text
net_modes := [7]string{"race", "duel", "coop", "relay", "survival", "ranked", "daily"}
net_labels := [7]string{"Race", "Duel", "Co-op", "Relay", "Survival", "Ranked solo", "Ranked daily"}
net_diffs := [3]string{"Beginner", "Intermediate", "Expert"}
net_response: [32768]u8
net_last: string
net_queued: Net_Text
net_poll_at: f64
net_retry_delay: f64
net_cloud_pending: bool
net_cloud: profile.Profile

net_clear_cloud :: proc() { net_cloud_pending = false; net_cloud = {} }

net_request :: proc(cmd, kind: string) -> bool {
	if net_wait { return false }
	if ms_send(rawptr(raw_data(cmd)), i32(len(cmd))) ==
	   0 { net_set(&net_message, "Not connected or busy."); return false }
	net_last = kind; net_wait = true
	return true
}
net_leave_local :: proc() {
	net_room =
		{}; net_board = {}; net_countdown = 0; net_player_count = 0; net_chat_count = 0; net_queued = {}
	net_page = .Home; net_count = 0; net_list_page = 0; net_focus = -1; net_layout()
}
net_login :: proc(register: bool) {
	if net_wait { return }
	net_clear_cloud(

	); net_daily = {}; net_queued = {}; net_room = {}; net_board = {}; net_countdown = 0; net_retry_delay = 0
	url := net_input_str(0)
	if len(url) == 0 { net_set(&net_message, "Enter a server address."); return }
	if ms_connect(rawptr(raw_data(url)), i32(len(url))) == 0 {
		net_wait = true; net_last = "login"; net_set(&net_message, "Invalid server address."); return
	}
	cmd := fmt.tprintf("%s\t%s\t%s", "register" if register else "login", net_input_str(1), net_input_str(2))
	if net_request(
		cmd,
		"login",
	) { net_inputs[2] = {}; net_focus = -1; net_set(&net_message, "Signing in...") }
}
net_hex :: "0123456789abcdef"
net_upload :: proc() {
	data := profile.encode(&player)
	cmd: [profile.SAVE_SIZE * 2 + 10]u8
	prefix := "cloud_put\t"
	for i in 0 ..< len(prefix) { cmd[i] = prefix[i] }
	hex := net_hex
	for v, i in data { cmd[10 + i * 2] = hex[v >> 4]; cmd[11 + i * 2] = hex[v & 15] }
	_ = net_request(string(cmd[:]), "cloud_put")
}
net_unhex :: proc(c: u8) -> (u8, bool) {
	if c >= '0' && c <= '9' { return c - '0', true }
	if c >= 'a' && c <= 'f' { return c - 'a' + 10, true }
	return 0, false
}
net_decode_cloud :: proc(s: string) {
	if len(s) != profile.SAVE_SIZE * 2 { net_set(&net_message, "Invalid cloud save."); return }
	data: [profile.SAVE_SIZE]u8
	for i in 0 ..< len(data) {
		a, ok := net_unhex(s[i * 2]); b, ok2 := net_unhex(s[i * 2 + 1]); if !ok || !ok2 { return }
		data[i] = (a << 4) | b
	}
	if !profile.decode(&net_cloud, data[:]) { net_set(&net_message, "Invalid cloud save."); return }
	net_cloud_pending = true; net_set(&net_message, "Replace local scores and settings? Confirm below.")
}
net_parse :: proc(s: string) {
	start := 0
	kind := net_last
	for i in 0 ..= len(s) {
		if i < len(s) && s[i] != '\n' { continue }
		line := s[start:i]; start = i + 1
		if len(line) == 0 { continue }
		p: [10]string
		n := net_parts(line, p[:]); if n == 0 { continue }
		switch p[0] {
		case "error":
			if n ==
			   2 { net_set(&net_message, p[1]); if p[1] == "Sign in first" { net_signed = false; net_page = .Login; net_focus = -1; net_room = {}; net_board = {}; net_queued = {}; net_clear_cloud(); net_name = {}; net_daily = {}; ms_reset(); net_layout() } }
			if kind == "resume" &&
			   n == 2 &&
			   p[1] ==
				   "No room" { net_set(&net_message, "Signed in."); net_leave_local(); _ = net_request("rooms", "rooms") }
			if kind == "state" &&
			   n == 2 &&
			   p[1] == "No room" { net_leave_local(); _ = net_request("rooms", "rooms") }
		case "auth":
			if n != 2 { continue }
			net_clear_cloud(

			); net_signed = true; net_set(&net_name, p[1]); net_page = .Home; net_set(&net_message, "Signed in."); net_layout(); _ = net_request("state", "resume")
		case "ok":
			if n == 2 { net_set(&net_message, p[1]) }
			if kind == "leave" { net_leave_local(); _ = net_request("rooms", "rooms") }
			if kind == "logout" ||
			   kind ==
				   "change_password" { net_signed = false; net_clear_cloud(); net_page = .Login; net_name = {}; net_room = {}; net_board = {}; net_queued = {}; net_daily = {}; net_focus = -1; net_inputs[5] = {}; net_inputs[6] = {}; net_inputs[7] = {}; ms_reset(); net_layout() }
		case "rooms":
			net_page = .Home; net_count = 0; net_list_page = 0; net_focus = -1; net_layout()
		case "scores":
			net_clear_cloud(); net_page = .Scores; net_count = 0; net_list_page = 0; net_focus = -1
			net_layout()
		case "listing":
			if n != 6 || net_count >= len(net_rows) { continue }
			row := &net_rows[net_count]; net_count += 1
			net_set(
				&row.code,
				p[1],
			); net_set(&row.label, fmt.tprintf("%s  %s  %s  (%s) %s", p[1], p[2], p[3], p[4], p[5]))
		case "score":
			if n != 4 || net_count >= len(net_rows) { continue }
			row := &net_rows[net_count]; net_count += 1; net_set(&row.label, fmt.tprintf("%s.  %s   %s", p[1], p[2], p[3]))
		case "room":
			if n != 8 || len(p[1]) != 8 { continue }
			changed_room := net_page != .Room || net_str(&net_room) != p[1]
			if changed_room { net_clear_cloud(); net_board = {}; net_countdown = 0; net_queued = {}; net_focus = -1; net_inputs[4] = {} }
			net_page = .Room; net_set(&net_room, p[1]); net_set(&net_room_mode, p[2]); net_set(&net_phase, p[3]); net_set(&net_role, p[5]); net_set(&net_turn, p[6]); net_set(&net_winner, p[7]); net_player_count = 0; net_chat_count = 0
			if p[3] == "lobby" && changed_room { net_board = {}; net_layout() }
			if kind != "state" { net_set(&net_message, "") }
		case "board":
			if n != 9 || net_page != .Room { continue }
			w, ok := net_int(
				p[1],
			); h, ok2 := net_int(p[2]); m, ok3 := net_int(p[3]); f, ok4 := net_int(p[4]); rev, ok5 := net_int(p[5]); ms, ok6 := net_int(p[7])
			if !ok ||
			   !ok2 ||
			   !ok3 ||
			   !ok4 ||
			   !ok5 ||
			   !ok6 ||
			   w < 9 ||
			   h < 9 ||
			   w > field.MAX_W ||
			   h > field.MAX_H ||
			   m > w * h ||
			   f > w * h ||
			   len(p[8]) != w * h { continue }
			valid := true
			for c in p[8] { if c != '.' && c != 'F' && c != 'X' && !(c >= '0' && c <= '8') { valid = false; break } }
			if !valid { continue }
			changed := net_board.w != w || net_board.h != h
			net_board.w =
				w; net_board.h = h; net_board.mines = m; net_board.flags = f; net_board.revision = rev; net_board.ms = ms; net_set(&net_board.phase, p[6])
			for j in 0 ..< w * h { net_board.grid[j] = p[8][j] }
			if changed { net_layout() }
		case "player":
			if n == 4 &&
			   net_player_count <
				   len(
					   net_players,
				   ) { net_set(&net_player_names[net_player_count], p[1]); net_set(&net_players[net_player_count], fmt.tprintf("%s  %s  %s", p[1], p[2], p[3])); net_player_count += 1 }
		case "chat":
			if n == 2 &&
			   net_chat_count <
				   len(net_chats) { net_set(&net_chats[net_chat_count], p[1]); net_chat_count += 1 }
		case "notice":
			if n == 2 { net_set(&net_message, p[1]) }
		case "daily":
			if n == 2 { net_set(&net_daily, p[1]) }
		case "countdown":
			if n == 2 { v, ok := net_int(p[1]); if ok { net_countdown = v } }
		case "cloud":
			if n == 2 { net_decode_cloud(p[1]) }
		}
	}
}
net_tick :: proc() {
	n := ms_poll(rawptr(&net_response[0]), i32(len(net_response)))
	if n > 0 && int(n) <= len(net_response) {
		net_wait = false
		response := string(net_response[:int(n)])
		transport_error :=
			response == "error\tConnection failed\n" ||
			response == "error\tServer HTTP 503\n" ||
			response == "error\tInvalid response\n"
		if transport_error {
			net_queued = {}
			net_retry_delay = min(8.0, max(1.0, net_retry_delay * 2))
			net_parse(response)
			net_poll_at = rl.GetTime() + net_retry_delay
		} else {
			net_retry_delay = 0
			net_parse(response)
			net_poll_at = rl.GetTime() + 0.5
		}
	}
	if n <
	   0 { ms_reset(); net_wait = false; net_signed = false; net_clear_cloud(); net_room = {}; net_board = {}; net_queued = {}; net_name = {}; net_daily = {}; net_page = .Login; net_focus = -1; net_set(&net_message, "Response too large."); net_layout() }
	if !net_wait &&
	   net_queued.n > 0 { if net_request(net_str(&net_queued), net_queue_kind) { net_queued = {} }; return }
	if !net_wait &&
	   net_page == .Room &&
	   rl.GetTime() >= net_poll_at { _ = net_request("state", "state"); net_poll_at = rl.GetTime() + 0.5 }
}
net_move :: proc(i: int, kind: string) {
	if net_retry_delay > 0 ||
	   net_countdown > 0 ||
	   net_str(&net_phase) != "playing" ||
	   net_str(&net_role) == "watch" ||
	   net_str(&net_board.phase) != "playing" { return }
	if net_str(&net_room_mode) == "relay" &&
	   net_str(&net_turn) != net_str(&net_name) { net_set(&net_message, "Wait for your turn."); return }
	cmd := fmt.tprintf("move\t%s\t%d\t%d\t%s", net_str(&net_room), net_board.revision, i, kind)
	if net_wait { if net_last == "state" && net_queued.n == 0 { net_set(&net_queued, cmd); net_queue_kind = "move" }; return }
	_ = net_request(cmd, "move")
}
