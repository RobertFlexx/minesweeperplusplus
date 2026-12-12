package minesweeper

import rl "vendor:raylib"
import "core:fmt"
import "core:strings"
import "core:time"
import "profile"
import "field"

NET_DEFAULT_SERVER :: "https://minesweeper.robertflexx.dev"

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
net_signed_int :: proc(s: string) -> (int, bool) {
	if len(s) > 1 && (s[0] == '+' || s[0] == '-') {
		v, ok := net_int(s[1:])
		return -v if s[0] == '-' else v, ok
	}
	return net_int(s)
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
	Profile,
	Avatar,
}
Net_Board :: struct {
	w, h, mines, flags, revision, ms: int,
	phase:                            Net_Text,
	grid:                             [field.CAP]u8,
}
Net_Row :: struct {
	code, label: Net_Text,
	// player on leaderboard rows
	name:        Net_Text,
}
Net_Player :: struct {
	name, phase:   Net_Text,
	progress, elo: int,
	// eased toward progress so bars move smoothly
	shown:         f32,
	delta:         int,
	has_delta:     bool,
}
net_active, net_signed, net_wait: bool
net_page: Net_Page
net_name, net_message, net_room, net_phase, net_role, net_turn, net_winner, net_room_mode: Net_Text
net_board: Net_Board
net_countdown: int
// local time the countdown ends
net_start_at: f64
net_view, net_rank_date, net_rank_personal: Net_Text
net_spectating, net_room_private, net_room_rated: bool
net_rank_offset, net_rank_total, net_room_diff, net_version: int
net_board_at, net_rooms_at: f64
net_online_players, net_online_rooms: int
// saved by the bridge, which keeps the token
net_saved_name: Net_Text
net_saved_session: bool
net_remember := true
net_show_password: bool
// switched off when an older server doesn't know the command
net_push, net_batch, net_profiles := true, true, true
// when each cell opened, for the reveal flash
net_reveal_at: [field.CAP]f32

NET_BATCH :: 16
Net_Intent :: struct {
	cell: int,
	kind: string,
}
// clicks not sent yet, and sent but unanswered; both are drawn
net_queue, net_flight: [NET_BATCH]Net_Intent
net_queue_n, net_flight_n: int
net_clear_moves :: proc() { net_queue_n = 0; net_flight_n = 0 }

net_in_room :: proc() -> bool { return net_room.n > 0 }
net_interval :: proc() -> f64 {
	if net_str(&net_phase) == "playing" {
		if net_countdown > 0 ||
		   net_spectating ||
		   net_str(&net_room_mode) == "coop" ||
		   net_str(&net_room_mode) == "relay" { return 0.12 }
		return 0.22
	}
	return 0.5
}
net_countdown_left :: proc() -> int {
	if net_start_at > 0 {
		left := net_start_at - rl.GetTime()
		return int(left) + 1 if left > 0 else 0
	}
	return net_countdown
}
net_elapsed :: proc() -> int {
	if net_countdown > 0 || net_str(&net_phase) != "playing" || net_retry_delay > 0 { return net_board.ms }
	return net_board.ms + int(max(0.0, rl.GetTime() - net_board_at) * 1000)
}
net_rows: [50]Net_Row
net_players: [8]Net_Player
net_chats: [6]Net_Text
net_count, net_player_count, net_chat_count, net_list_page: int
net_mode, net_diff := 0, 0
// leaderboard category: a mode index, or NET_RATING
net_score_mode: int
NET_RATING :: 7
net_private: bool
net_daily: Net_Text
net_modes := [7]string{"race", "duel", "coop", "relay", "survival", "ranked", "daily"}
net_labels := [7]string{"Race", "Duel", "Co-op", "Relay", "Survival", "Ranked solo", "Ranked daily"}
net_diffs := [3]string{"Beginner", "Intermediate", "Expert"}
net_response: [32768]u8
net_last: string
net_poll_at: f64
net_retry_delay: f64
net_cloud_pending: bool
net_cloud: profile.Profile

net_clear_cloud :: proc() { net_cloud_pending = false; net_cloud = {} }

// reads an action may replace
net_background :: proc(kind: string) -> bool {
	return kind == "state" || kind == "wait" || kind == "rooms_auto" || kind == "avatars"
}
net_idle :: proc() -> bool { return !net_wait || net_background(net_last) }
net_mode_index :: proc(m: string) -> int {
	for v, i in net_modes { if v == m { return i } }
	return -1
}
net_mode_label :: proc(m: string) -> string {
	i := net_mode_index(m)
	return net_labels[i] if i >= 0 else m
}
net_rated_mode :: proc(m: string) -> bool { return m == "race" || m == "duel" || m == "survival" }
net_request :: proc(cmd, kind: string) -> bool {
	// actions replace background reads; avatar lookups may replace a wait
	if net_wait &&
	   !(net_background(net_last) && (!net_background(kind) || (kind == "avatars" && net_last == "wait"))) {
		return false
	}
	if ms_send(rawptr(raw_data(cmd)), i32(len(cmd))) ==
	   0 { net_set(&net_message, "Not connected or busy."); return false }
	if net_last == "avatars" && kind != "avatars" { net_avatar_requeue() }
	net_last = kind; net_wait = true
	return true
}
net_sign_out_local :: proc(message: string) {
	ms_reset()
	net_signed =
		false; net_saved_session = false; net_clear_cloud(); net_page = .Login; net_name = {}; net_leave_state()
	net_daily = {}; net_focus = -1
	net_inputs[2] = {}; net_inputs[5] = {}; net_inputs[6] = {}; net_inputs[7] = {}
	net_avatar_reset()
	net_set(&net_message, message); net_layout()
}
net_restore :: proc() {
	if !net_saved_session { return }
	if net_request(
		"state",
		"restore",
	) { net_set(&net_message, fmt.tprintf("Signing in as %s...", net_str(&net_saved_name))) }
}
// leave the room on exit so others aren't kept waiting
net_shutdown :: proc() {
	if !net_active || !net_signed || !net_in_room() { return }
	cmd := "leave"
	sent := false
	deadline := rl.GetTime() + 1.5
	for rl.GetTime() < deadline {
		n := ms_poll(rawptr(&net_response[0]), i32(len(net_response)))
		if n != 0 {
			net_wait = false
			if sent { return }
		}
		if !sent && net_idle() {
			if ms_send(rawptr(raw_data(cmd)), i32(len(cmd))) == 0 { return }
			sent = true; net_wait = true; net_last = "leave"
		}
		time.sleep(10 * time.Millisecond)
	}
}
net_transport_error :: proc(r: string) -> bool {
	return(
		r == "error\tConnection failed\n" ||
		r == "error\tInvalid response\n" ||
		r == "error\tToo many requests\n" ||
		strings.has_prefix(r, "error\tServer HTTP ") \
	)
}
net_leave_state :: proc() {
	net_clear_moves()
	net_spectating = false; net_view = {}; net_room = {}; net_board = {}; net_countdown = 0; net_start_at = 0
	net_player_count = 0; net_chat_count = 0; net_version = 0; net_room_rated = false
}
net_leave_local :: proc() {
	net_leave_state()
	if net_page == .Room { net_page = .Home }
	net_count = 0; net_list_page = 0; net_focus = -1; net_layout()
}
net_login :: proc(register: bool) {
	if net_wait { return }
	net_clear_cloud(); net_daily = {}; net_leave_state(); net_retry_delay = 0
	net_push, net_batch, net_profiles = true, true, true
	net_online_players, net_online_rooms = 0, 0
	url := net_input_str(0)
	if len(url) == 0 { net_set(&net_message, "Enter a server address."); return }
	net_saved_session = false
	ms_remember(1 if net_remember else 0)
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
		a, ok := net_unhex(s[i * 2]); b, ok2 := net_unhex(s[i * 2 + 1])
		if !ok || !ok2 { net_set(&net_message, "Invalid cloud save."); return }
		data[i] = (a << 4) | b
	}
	if !profile.decode(&net_cloud, data[:]) { net_set(&net_message, "Invalid cloud save."); return }
	net_cloud_pending = true; net_set(&net_message, "Replace local scores and settings? Confirm below.")
}
net_player :: proc(name: string) -> ^Net_Player {
	for i in 0 ..< net_player_count { if net_str(&net_players[i].name) == name { return &net_players[i] } }
	return nil
}
// fall back when an older server lacks a command
net_unsupported :: proc(kind: string) -> bool {
	switch kind {
	case "wait":
		net_push = false; net_poll_at = rl.GetTime()
	case "move":
		if net_flight_n > 1 {
			// resend one click at a time
			net_batch = false
			for i := net_queue_n - 1;
			    i >= 0;
			    i -= 1 { if i + net_flight_n < NET_BATCH { net_queue[i + net_flight_n] = net_queue[i] } }
			for i in 0 ..< net_flight_n { net_queue[i] = net_flight[i] }
			net_queue_n = min(NET_BATCH, net_queue_n + net_flight_n); net_flight_n = 0
		}
	case "avatars", "profile", "avatar_set":
		net_profiles = false; net_avatar_reset()
		if kind != "avatars" { net_set(&net_message, "This server has no player profiles yet.") }
	case:
		return false
	}
	return true
}
net_parse :: proc(s: string) {
	start := 0
	kind := net_last
	poll := kind == "state" || kind == "wait"
	prev: [8]Net_Player
	prev_n := 0
	for i in 0 ..= len(s) {
		if i < len(s) && s[i] != '\n' { continue }
		line := s[start:i]; start = i + 1
		if len(line) == 0 { continue }
		p: [10]string
		n := net_parts(line, p[:]); if n == 0 { continue }
		switch p[0] {
		case "error":
			if n != 2 { continue }
			if p[1] == "Unknown command" && net_unsupported(kind) { continue }
			if p[1] == "Cancelled" { continue }
			net_set(&net_message, p[1])
			if strings.has_prefix(
				p[1],
				"Server HTTP ",
			) { net_set(&net_message, fmt.tprintf("Server unavailable (HTTP %s).", p[1][12:])) }
			switch {
			case p[1] == "Sign in first":
				net_sign_out_local("Session ended. Please sign in again.")
			case p[1] == "No room" && (kind == "resume" || kind == "restore"):
				net_set(&net_message, fmt.tprintf("Signed in as %s.", net_str(&net_name))); net_leave_local()
				_ = net_request("rooms", "rooms")
			case p[1] == "No room" && kind == "rejoin":
				net_set(&net_message, "You are not in a room.")
			case (p[1] == "No room" || p[1] == "The host removed you from the room") &&
			     (poll || kind == "resume"):
				if p[1] == "No room" { net_set(&net_message, "The room has closed.") }
				net_leave_local()
				if net_page == .Home { _ = net_request("rooms", "rooms") }
			}
		case "auth":
			if n != 2 { continue }
			net_clear_cloud(
				
			); net_signed = true; net_show_password = false; net_set(&net_name, p[1]); net_page = .Home
			net_set(&net_message, "Signed in."); net_layout(); _ = net_request("state", "resume")
		case "ok":
			if n == 2 { net_set(&net_message, p[1]) }
			if kind ==
			   "leave" { net_leave_local(); if net_page == .Home { _ = net_request("rooms", "rooms") } }
			if kind == "logout" ||
			   kind == "change_password" { net_sign_out_local(p[1] if n == 2 else "Signed out.") }
			if kind == "avatar_set" { net_avatar_saved() }
		case "rooms":
			// a background refresh keeps the page, list position and focus
			if kind == "rooms_auto" && net_page != .Home { return }
			if kind != "rooms_auto" { net_page = .Home; net_list_page = 0; net_focus = -1; net_layout() }
			net_count = 0; net_rooms_at = rl.GetTime()
		case "online":
			if n == 3 { net_online_players, _ = net_int(p[1]); net_online_rooms, _ = net_int(p[2]) }
		case "scores":
			net_clear_cloud(); net_page = .Scores; net_count = 0; net_rank_personal = {}; net_rank_total = 0
			net_rank_date = {}; net_list_page = 0; net_focus = -1
			net_layout()
		case "listing":
			if n != 6 || net_count >= len(net_rows) { continue }
			row := &net_rows[net_count]; net_count += 1
			net_set(&row.code, p[1]); net_set(&row.name, p[3])
			net_set(
				&row.label,
				fmt.tprintf(
					"%s  %s  %s  (%s/%d)  %s",
					p[1],
					net_mode_label(p[2]),
					p[3],
					p[4],
					2 if p[2] == "duel" else 8,
					p[5],
				),
			)
		case "listinfo":
			// difficulty and rating, from newer servers
			if n != 4 || net_count == 0 || net_str(&net_rows[net_count - 1].code) != p[1] { continue }
			d, ok := net_int(p[2])
			if !ok || d > 2 { continue }
			row := &net_rows[net_count - 1]
			label := fmt.tprintf(
				"%s  %c%s",
				net_str(&row.label),
				net_diffs[d][0],
				"  Rated" if p[3] == "1" else "",
			)
			net_set(&row.label, label)
		case "score":
			if n != 4 || net_count >= len(net_rows) { continue }
			row := &net_rows[net_count]; net_count += 1
			net_set(&row.name, p[2]); net_set(&row.label, fmt.tprintf("%s.  %s   %s", p[1], p[2], p[3]))
		case "room":
			if n != 8 || len(p[1]) != 8 { continue }
			changed_room := !net_in_room() || net_str(&net_room) != p[1]
			was := net_str(&net_phase)
			if changed_room || p[3] != "playing" || was != "playing" { net_clear_moves() }
			if changed_room {
				net_spectating =
					p[5] == "watch"; net_view = {}; net_room_private = false; net_room_rated = false
				net_clear_cloud(
					
				); net_board = {}; net_countdown = 0; net_start_at = 0; net_focus = -1; net_inputs[4] = {}
			}
			// Stay on a profile page unless a game is starting.
			if net_page != .Profile && net_page != .Avatar ||
			   changed_room ||
			   (p[3] == "playing" && was != "playing") {
				if net_page != .Room { net_page = .Room; net_layout() }
			}
			net_set(
				&net_room,
				p[1],
			); net_set(&net_room_mode, p[2]); net_set(&net_phase, p[3]); net_set(&net_role, p[5])
			net_set(&net_turn, p[6]); net_set(&net_winner, p[7])
			if d, ok := net_int(p[4]); ok { net_room_diff = clamp(d, 0, 2) }
			prev = net_players; prev_n = net_player_count
			net_player_count = 0; net_chat_count = 0
			if p[3] != "playing" { net_start_at = 0 }
			if p[3] == "lobby" &&
			   (changed_room || net_board.w > 0) { net_board = {}; net_countdown = 0; net_layout() }
			if !poll { net_set(&net_message, "") }
		case "version":
			if n == 2 { net_version, _ = net_int(p[1]) }
		case "view":
			if n ==
			   3 { net_set(&net_view, p[1]); net_spectating = p[2] == "1"; if net_spectating { net_clear_moves() } }
		case "privacy":
			if n == 2 { net_room_private = p[1] == "1" }
		case "rated":
			if n == 2 { net_room_rated = p[1] == "1" }
		case "rankdate":
			if n == 3 { net_set(&net_rank_date, p[1]) }
		case "personal":
			if n == 3 { net_set(&net_rank_personal, fmt.tprintf("Your rank: #%s  %s", p[1], p[2])) }
		case "ranktotal":
			if n == 2 { v, ok := net_int(p[1]); if ok { net_rank_total = v } }
		case "board":
			if n != 9 || !net_in_room() { continue }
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
			now := f32(rl.GetTime())
			for j in 0 ..< w * h {
				old, c := net_board.grid[j], p[8][j]
				// flash newly opened cells, not a whole new board
				if !changed && (old == '.' || old == 'F') && c != '.' && c != 'F' { net_reveal_at[j] = now }
				net_board.grid[j] = c
			}
			net_board.w =
				w; net_board.h = h; net_board.mines = m; net_board.flags = f; net_board.revision = rev
			net_board.ms = ms; net_set(&net_board.phase, p[6])
			net_board_at = rl.GetTime()
			if changed { net_clear_moves(); if net_page == .Room { net_layout() } }
			net_board_sound(&net_board)
		case "player":
			if n != 4 || net_player_count >= len(net_players) { continue }
			pl := &net_players[net_player_count]; net_player_count += 1
			pl^ = {}
			net_set(&pl.name, p[1]); net_set(&pl.phase, p[3])
			pl.progress, _ = net_int(strings.trim_suffix(p[2], "%"))
			pl.progress = clamp(pl.progress, 0, 100)
			pl.shown = f32(pl.progress)
			pl.elo = 0
			for j in 0 ..< prev_n {
				if net_str(&prev[j].name) == p[1] { pl.shown = prev[j].shown; pl.elo = prev[j].elo }
			}
			net_avatar_want(p[1])
		case "rating":
			if n == 3 { if pl := net_player(p[1]); pl != nil { pl.elo, _ = net_int(p[2]) } }
		case "delta":
			if n == 3 {
				if pl := net_player(p[1]); pl != nil { pl.delta, pl.has_delta = net_signed_int(p[2]) }
			}
		case "chat":
			if n == 2 &&
			   net_chat_count <
				   len(net_chats) { net_set(&net_chats[net_chat_count], p[1]); net_chat_count += 1 }
		case "notice":
			if n ==
			   2 { net_set(&net_message, p[1]); if p[1] == "Next board" || p[1] == "Board changed; try again" { net_queue_n = 0 } }
		case "daily":
			if n == 2 { net_set(&net_daily, p[1]) }
		case "countdown":
			if n == 2 { v, ok := net_int(p[1]); if ok { net_countdown = v; if v == 0 { net_start_at = 0 } } }
		case "startin":
			if n == 2 { v, ok := net_int(p[1]); if ok { net_start_at = rl.GetTime() + f64(v) / 1000 } }
		case "cloud":
			if n == 2 { net_decode_cloud(p[1]) }
		case "profile", "record", "where", "best", "match", "history":
			net_profile_line(p[:n])
		case "avatar":
			if n == 3 { net_avatar_set(p[1], p[2]) }
		}
	}
}
net_tick :: proc() {
	n := ms_poll(rawptr(&net_response[0]), i32(len(net_response)))
	if n > 0 && int(n) <= len(net_response) {
		net_wait = false
		last := net_last
		response := string(net_response[:int(n)])
		if net_transport_error(response) {
			if last == "avatars" { net_avatar_requeue() }
			net_clear_moves()
			net_retry_delay = min(8.0, max(1.0, net_retry_delay * 2))
			net_parse(response)
			net_poll_at = rl.GetTime() + net_retry_delay
			net_rooms_at = rl.GetTime()
		} else {
			if net_retry_delay > 0 { net_set(&net_message, "Connected.") }
			net_retry_delay = 0
			if last == "move" &&
			   strings.has_prefix(response, "error\t") &&
			   response != "error\tUnknown command\n" { net_clear_moves() }
			if last == "restore" && response != "error\tSign in first\n" {
				net_signed =
					true; net_name = net_saved_name; net_page = .Home; net_focus = -1; net_inputs[2] = {}; net_layout()
			}
			net_parse(response)
			// the reply settles the clicks in flight
			if last == "move" { net_flight_n = 0 }
			if last == "avatars" { net_avatar_done() }
			// waits go out at once; polls keep their interval
			net_poll_at = rl.GetTime() + (0 if net_push else net_interval())
		}
	}
	if n < 0 { net_wait = false; net_sign_out_local("Response too large.") }
	if net_queue_n > 0 && net_idle() && net_retry_delay == 0 { net_send_moves(); return }
	if net_profiles && net_avatar_pending() && (!net_wait || net_last == "wait") { net_avatar_fetch() }
	if net_wait || rl.GetTime() < net_poll_at { return }
	if net_in_room() {
		if net_push {
			_ = net_request(fmt.tprintf("wait\t%d", net_version), "wait")
		} else {
			_ = net_request("state", "state"); net_poll_at = rl.GetTime() + net_interval()
		}
		return
	}
	// refresh the room list on the home page
	if net_signed && net_page == .Home && !net_cloud_pending && rl.GetTime() >= net_rooms_at + 10 {
		net_rooms_at = rl.GetTime(); _ = net_request("rooms", "rooms_auto")
	}
}
// server board plus clicks in flight; returns the flag count
net_view_grid :: proc(out: ^[field.CAP]u8) -> int {
	b := &net_board
	out^ = b.grid
	flags := b.flags
	apply :: proc(out: ^[field.CAP]u8, flags: ^int, it: Net_Intent) {
		b := &net_board
		if it.cell < 0 || it.cell >= b.w * b.h { return }
		switch it.kind {
		case "flag":
			if out[it.cell] ==
			   '.' { out[it.cell] = 'F'; flags^ += 1 } else if out[it.cell] == 'F' { out[it.cell] = '.'; flags^ -= 1 }
		case "open":
			if out[it.cell] == '.' { out[it.cell] = 'p' }
		case "chord":
			x, y := it.cell % b.w, it.cell / b.w
			for dy in -1 ..= 1 {
				for dx in -1 ..= 1 {
					xx, yy := x + dx, y + dy
					if xx >= 0 &&
					   yy >= 0 &&
					   xx < b.w &&
					   yy < b.h &&
					   out[yy * b.w + xx] == '.' { out[yy * b.w + xx] = 'p' }
				}
			}
		}
	}
	for i in 0 ..< net_flight_n { apply(out, &flags, net_flight[i]) }
	for i in 0 ..< net_queue_n { apply(out, &flags, net_queue[i]) }
	return flags
}
net_can_move :: proc() -> bool {
	return(
		net_retry_delay == 0 &&
		net_countdown == 0 &&
		net_countdown_left() == 0 &&
		net_str(&net_phase) == "playing" &&
		net_str(&net_role) != "watch" &&
		!net_spectating &&
		net_str(&net_board.phase) == "playing" \
	)
}
net_move :: proc(i: int, kind: string) {
	if !net_can_move() { return }
	mode := net_str(&net_room_mode)
	if mode == "relay" &&
	   net_str(&net_turn) != net_str(&net_name) { net_set(&net_message, "Wait for your turn."); return }
	if i < 0 || i >= net_board.w * net_board.h { return }
	view: [field.CAP]u8
	_ = net_view_grid(&view)
	c := view[i]
	if (kind == "open" && c != '.') ||
	   (kind == "flag" && c != '.' && c != 'F') ||
	   (kind == "chord" && (c < '1' || c > '8')) { return }
	// relay turns and survival stages take one click at a time
	if (mode == "relay" || mode == "survival") && (net_queue_n > 0 || net_flight_n > 0) { return }
	if net_queue_n == NET_BATCH { return }
	net_queue[net_queue_n] = Net_Intent{i, kind}; net_queue_n += 1
	if net_idle() && net_retry_delay == 0 { net_send_moves() }
}
net_send_moves :: proc() {
	if net_queue_n == 0 { return }
	count := net_queue_n if net_batch else 1
	cmd: string
	if count == 1 {
		cmd = fmt.tprintf(
			"move\t%s\t%d\t%d\t%s",
			net_str(&net_room),
			net_board.revision,
			net_queue[0].cell,
			net_queue[0].kind,
		)
	} else {
		sb := strings.builder_make(context.temp_allocator)
		fmt.sbprintf(&sb, "moves\t%s\t%d\t", net_str(&net_room), net_board.revision)
		for j in 0 ..< count {
			if j > 0 { strings.write_byte(&sb, ',') }
			fmt.sbprintf(&sb, "%d:%c", net_queue[j].cell, net_queue[j].kind[0])
		}
		cmd = strings.to_string(sb)
	}
	if !net_request(cmd, "move") { return }
	for j in 0 ..< count { net_flight[j] = net_queue[j] }
	net_flight_n = count
	for j in count ..< net_queue_n { net_queue[j - count] = net_queue[j] }
	net_queue_n -= count
}
