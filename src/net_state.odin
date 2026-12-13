package minesweeper

import rl "vendor:raylib"
import "core:fmt"
import "core:math"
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
	clock:                            Net_Clock,
	id:                               Net_Text,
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
	from:          f32,
	changed_at:    f64,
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
net_rooms_at: f64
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
	cell:   int,
	kind:   string,
	before: u8,
}
// clicks not sent yet, and sent but unanswered; both are drawn
net_queue, net_flight: [NET_BATCH]Net_Intent
net_queue_n, net_flight_n: int
net_clear_moves :: proc() { net_queue_n = 0; net_flight_n = 0 }
net_reset_board_effects :: proc() {
	net_clear_moves()
	net_cell_pressed = -1
	net_chord_pending = false
	net_reveal_at = {}
	click_until = {}
}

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
		return max(0, int(math.ceil(left)))
	}
	return net_countdown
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
	if net_wait {
		if !net_background(net_last) { return false }
		if net_background(kind) && !(net_last == "wait" && (kind == "avatars" || kind == "state")) {
			return false
		}
	}
	if ms_send(rawptr(raw_data(cmd)), i32(len(cmd))) ==
	   0 { net_set(&net_message, "Not connected or busy."); return false }
	if net_wait && net_last == "avatars" {
		net_avatar_requeue()
		net_avatar_after = rl.GetTime() + 0.5
	}
	net_last = kind; net_wait = true; net_sent_at = rl.GetTime()
	return true
}
net_sign_out_local :: proc(message: string) {
	ms_reset()
	net_signed =
		false; net_saved_session = false; net_clear_cloud(); net_page = .Login; net_name = {}; net_leave_state()
	net_daily = {}; net_focus = -1
	net_inputs[2] = {}; net_inputs[5] = {}; net_inputs[6] = {}; net_inputs[7] = {}
	net_avatar_reset()
	net_prof = {}; net_one_way = 0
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
	net_reset_board_effects()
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
net_parse :: proc(s: string, now: f64) {
	start := 0
	kind := net_last
	if kind == "profile" && !strings.has_prefix(s, "error\t") {
		if !net_parse_profile(s) { net_set(&net_message, "Could not load match history.") }
		return
	}
	poll := kind == "state" || kind == "wait"
	prev: [8]Net_Player
	prev_n := 0
	new_board := false
	received_board := false
	for i in 0 ..= len(s) {
		if i < len(s) && s[i] != '\n' { continue }
		line := s[start:i]; start = i + 1
		if len(line) == 0 { continue }
		p: [10]string
		n := net_parts(line, p[:]); if n == 0 { continue }
		switch p[0] {
		case "error":
			if n != 2 { continue }
			if kind == "wait" && p[1] == "Bad command" && net_board.id.n > 0 {
				net_board.id = {}
				continue
			}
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
			net_count = 0; net_rooms_at = now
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
			new_board = changed_room || (p[3] == "playing" && was != "playing")
			if changed_room || p[3] != "playing" || was != "playing" { net_clear_moves() }
			if changed_room {
				net_spectating =
					p[5] == "watch"; net_view = {}; net_room_private = false; net_room_rated = false
				net_clear_cloud(
					
				); net_board = {}; net_countdown = 0; net_start_at = 0; net_focus = -1; net_inputs[4] = {}
			}
			// Background room updates should not close profile and account pages.
			if (net_page != .Profile && net_page != .Avatar && net_page != .Account) || new_board {
				if net_page == .Account { net_inputs[5] = {}; net_inputs[6] = {}; net_inputs[7] = {} }
				if net_page != .Room { net_focus = -1; net_page = .Room; net_layout() }
			}
			net_set(
				&net_room,
				p[1],
			); net_set(&net_room_mode, p[2]); net_set(&net_phase, p[3]); net_set(&net_role, p[5])
			net_set(&net_turn, p[6]); net_set(&net_winner, p[7])
			if d, ok := net_int(p[4]); ok { net_room_diff = clamp(d, 0, 2) }
			if !new_board && p[3] == "playing" { prev = net_players; prev_n = net_player_count }
			net_player_count = 0; net_chat_count = 0
			if p[3] != "playing" { net_start_at = 0 }
			if p[3] == "lobby" &&
			   (changed_room || net_board.w > 0) { net_board = {}; net_countdown = 0; net_layout() }
			if !poll { net_set(&net_message, "") }
		case "version":
			if n == 2 { net_version, _ = net_int(p[1]) }
		case "view":
			if n != 3 { continue }
			new_board = new_board || net_str(&net_view) != p[1]
			net_set(&net_view, p[1]); net_spectating = p[2] == "1"
			if net_spectating { net_clear_moves() }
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
			net_board.id = {}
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
			if changed || new_board || ms < net_board.ms {
				net_reset_board_effects()
				net_sound_rev = -1
				net_board.clock = {}
				new_board = true
			}
			for j in 0 ..< w * h {
				old, c := net_board.grid[j], p[8][j]
				// flash newly opened cells, not a whole new board
				if !new_board && (old == '.' || old == 'F') && c != '.' && c != 'F' {
					net_reveal_at[j] = f32(now)
				}
				net_board.grid[j] = c
			}
			net_board.w =
				w; net_board.h = h; net_board.mines = m; net_board.flags = f; net_board.revision = rev
			net_board.ms = ms; net_set(&net_board.phase, p[6])
			received_board = true
			running := net_countdown == 0 && net_str(&net_phase) == "playing"
			net_sync_clock(&net_board.clock, now, net_one_way, ms, running)
			if changed && net_page == .Room { net_layout() }
			net_board_sound(&net_board)
		case "boardid":
			if n == 2 && received_board { net_set(&net_board.id, p[1]) }
		case "elapsed":
			// On a wait for an unchanged board, only the timer needs syncing.
			if n == 2 && kind == "wait" && !new_board && net_board.id.n > 0 {
				if ms, ok := net_int(p[1]); ok {
					net_board.ms = ms
					net_sync_clock(&net_board.clock, now, net_one_way, ms, true)
				}
			}
		case "player":
			if n != 4 || net_player_count >= len(net_players) { continue }
			pl := &net_players[net_player_count]; net_player_count += 1
			pl^ = {}
			net_set(&pl.name, p[1]); net_set(&pl.phase, p[3])
			pl.progress, _ = net_int(strings.trim_suffix(p[2], "%"))
			pl.progress = clamp(pl.progress, 0, 100)
			pl.from = f32(pl.progress)
			for j in 0 ..< prev_n {
				if net_str(&prev[j].name) == p[1] {
					net_progress_update(pl, &prev[j], now)
					pl.elo = prev[j].elo
					break
				}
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
			if n != 2 { continue }
			net_set(&net_message, p[1])
			if p[1] == "Next board" { net_reset_board_effects() }
			if p[1] == "Board changed; try again" { net_queue_n = 0 }
		case "daily":
			if n == 2 { net_set(&net_daily, p[1]) }
		case "countdown":
			if n == 2 { v, ok := net_int(p[1]); if ok { net_countdown = v; if v == 0 { net_start_at = 0 } } }
		case "startin":
			if n == 2 {
				v, ok := net_int(p[1])
				if ok {
					deadline := now + f64(v) / 1000 - net_one_way
					if net_start_at == 0 || deadline < net_start_at { net_start_at = deadline }
				}
			}
		case "cloud":
			if n == 2 { net_decode_cloud(p[1]) }
		case "avatar":
			if n == 3 { net_avatar_set(p[1], p[2]) }
		}
	}
}
net_receive :: proc() {
	if !net_wait { return }
	n := ms_poll(rawptr(&net_response[0]), i32(len(net_response)))
	if n > 0 && int(n) <= len(net_response) {
		now := rl.GetTime()
		net_wait = false
		last := net_last
		response := string(net_response[:int(n)])
		if net_transport_error(response) {
			if last == "avatars" {
				net_avatar_requeue()
				net_avatar_after = now + 5
				return
			}
			net_clear_moves()
			net_retry_delay = min(8.0, max(1.0, net_retry_delay * 2))
			net_parse(response, now)
			net_poll_at = now + net_retry_delay
			net_rooms_at = now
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
			if last != "wait" && strings.has_prefix(response, "room\t") {
				net_sample_latency(now - net_sent_at)
			}
			net_parse(response, now)
			// the reply settles the clicks in flight
			if last == "move" { net_flight_n = 0 }
			if last == "avatars" { net_avatar_done() }
			// A private solo game has no remote players to wait for. Each
			// move supplies a snapshot, so only idle players need a heartbeat.
			net_poll_at = now + (0 if net_push else net_interval())
			if net_solo_playing() { net_poll_at = now + 15 }
		}
	}
	if n < 0 { net_wait = false; net_sign_out_local("Response too large.") }
}
net_solo_playing :: proc() -> bool {
	mode := net_str(&net_room_mode)
	return(
		net_in_room() &&
		(mode == "ranked" || mode == "daily") &&
		net_countdown == 0 &&
		net_str(&net_phase) == "playing" \
	)
}
// Run after processing this frame's input. Never start a wait just to cancel
// it for a click already queued in the same frame.
net_dispatch :: proc() {
	if net_queue_n > 0 && net_idle() && net_retry_delay == 0 { net_send_moves() }
	now := rl.GetTime()
	if net_retry_delay == 0 &&
	   net_profiles &&
	   net_avatar_pending() &&
	   now >= net_avatar_after &&
	   net_countdown == 0 &&
	   (!net_wait || net_last == "wait") { net_avatar_fetch() }
	if now < net_poll_at { return }
	// Older servers can miss the countdown boundary. Request a full state
	// if the opening board hasn't arrived after a round trip.
	overdue := net_start_at > 0 && now >= net_start_at + max(0.1, 2 * net_one_way)
	if net_wait && !(overdue && net_last == "wait") { return }
	if net_in_room() {
		if net_push && net_retry_delay == 0 && !overdue && !net_solo_playing() {
			cmd := fmt.tprintf("wait\t%d", net_version)
			if net_board.id.n > 0 { cmd = fmt.tprintf("%s\t%s", cmd, net_str(&net_board.id)) }
			_ = net_request(cmd, "wait")
		} else {
			_ = net_request("state", "state"); net_poll_at = now + net_interval()
		}
		return
	}
	// refresh the room list on the home page
	if net_signed && net_page == .Home && !net_cloud_pending && now >= net_rooms_at + 10 {
		net_rooms_at = now; _ = net_request("rooms", "rooms_auto")
	}
}
// Predict only what the player can already see. A pending reveal still
// needs the server to supply the clue. Never toggle a teammate's new flag.
net_predict :: proc(b: ^Net_Board, view: ^[field.CAP]u8, flags: ^int, it: Net_Intent) -> bool {
	i := it.cell
	if i < 0 || i >= b.w * b.h || view[i] != it.before { return false }
	switch it.kind {
	case "flag":
		if view[i] == '.' {
			view[i] = 'F'; flags^ += 1
		} else if view[i] == 'F' {
			view[i] = '.'; flags^ -= 1
		} else { return false }
	case "open":
		if view[i] != '.' { return false }
		view[i] = 'p'
	case "chord":
		if view[i] < '1' || view[i] > '8' { return false }
		x, y := i % b.w, i / b.w
		hidden: [8]int
		marked, n := 0, 0
		for yy in max(0, y - 1) ..= min(b.h - 1, y + 1) {
			for xx in max(0, x - 1) ..= min(b.w - 1, x + 1) {
				j := yy * b.w + xx
				if view[j] == 'F' { marked += 1 }
				if view[j] == '.' { hidden[n] = j; n += 1 }
			}
		}
		if n == 0 || marked != int(view[i] - '0') { return false }
		for j in hidden[:n] { view[j] = 'p' }
	case:
		return false
	}
	return true
}

// server board plus clicks in flight; returns the flag count
net_view_grid :: proc(out: ^[field.CAP]u8) -> int {
	b := &net_board
	out^ = b.grid
	flags := b.flags
	for it in net_flight[:net_flight_n] { _ = net_predict(b, out, &flags, it) }
	for it in net_queue[:net_queue_n] { _ = net_predict(b, out, &flags, it) }
	return flags
}
net_can_move :: proc() -> bool {
	return(
		net_retry_delay == 0 &&
		net_countdown == 0 &&
		(net_idle() || net_last == "move" || net_last == "chat") &&
		net_str(&net_phase) == "playing" &&
		net_str(&net_role) != "watch" &&
		!net_spectating &&
		net_str(&net_board.phase) == "playing" \
	)
}
net_move :: proc(i: int, kind: string) {
	if !net_can_move() || i < 0 || i >= net_board.w * net_board.h { return }
	if net_str(&net_room_mode) == "relay" {
		if net_str(&net_turn) != net_str(&net_name) {
			net_set(&net_message, "Wait for your turn.")
			return
		}
		if net_queue_n > 0 || net_flight_n > 0 { return }
	}
	if net_queue_n == NET_BATCH { return }
	view: [field.CAP]u8
	flags := net_view_grid(&view)
	it := Net_Intent{i, kind, view[i]}
	if !net_predict(&net_board, &view, &flags, it) { return }
	net_queue[net_queue_n] = it; net_queue_n += 1
	animate_click(i)
	if kind == "flag" { play(.Flag) }
}

// An earlier click may have opened a whole area while these were queued.
// Keep valid clicks, in order, including flag-then-chord combinations.
net_reconcile :: proc(b: ^Net_Board, queue: []Net_Intent) -> int {
	view, flags := b.grid, b.flags
	n := 0
	for it in queue {
		if net_predict(b, &view, &flags, it) { queue[n] = it; n += 1 }
	}
	return n
}
net_send_moves :: proc() {
	if !net_can_move() { net_clear_moves(); return }
	net_queue_n = net_reconcile(&net_board, net_queue[:net_queue_n])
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
