package minesweeper

import rl "vendor:raylib"
import "core:fmt"
import "core:strings"
import "avatar"
import "field"

net_mouse_press, net_mouse_release, net_field_hit, net_hover_edit: bool
net_action, net_pressed, net_cell_pressed := -1, -1, -1
net_chord_pending: bool
net_grid_x: int
net_grid_y :: 106
net_initialized: bool
net_row_click := -1
net_row_click_at: f64

online_open :: proc() {
	if !ONLINE { say("Build with make online to play online."); return }
	// the offline board is hidden while online
	if board.phase == .Playing && !paused && mode != .Daily && mode != .Blitz { toggle_pause() }
	if !net_initialized { net_initialized = true; net_load_remembered() }
	click_until = {}
	net_active =
		true; net_page = .Home if net_signed else .Login; net_focus = -1; menu = .None; close_dialog()
	press_cell = -1; face_down = false; chord_pending = false; net_layout()
	if net_idle() { if net_signed { _ = net_request("state", "resume") } else { net_restore() } }
}
net_load_remembered :: proc() {
	net_input_set(0, NET_DEFAULT_SERVER)
	buf: [1024]u8
	n := ms_restore(rawptr(&buf[0]), i32(len(buf)))
	if n <= 0 || int(n) > len(buf) { return }
	p: [4]string
	if net_parts(string(buf[:n]), p[:]) != 4 { return }
	net_input_set(0, p[0]); net_input_set(1, p[1]); net_set(&net_saved_name, p[1])
	net_saved_session = p[2] == "1"; net_remember = p[3] == "1"
	ms_remember(1 if net_remember else 0)
}
// a room has to be left first, unless the server is unreachable
net_can_close :: proc() -> bool { return net_idle() && (!net_in_room() || net_retry_delay > 0) }
net_close :: proc() {
	if net_in_room() && net_retry_delay == 0 { net_set(&net_message, "Leave the room first."); return }
	if !net_idle() { return }
	click_until = {}
	net_active =
		false; net_inputs[5] = {}; net_inputs[6] = {}; net_inputs[7] = {}; net_clear_cloud(); net_focus = -1; net_drag = false; net_inputs[2] = {}; dialog_press = {}; net_pressed = -1; last_frame = rl.GetTime(); resize()
}
net_layout :: proc() {
	w, h := 360, 350
	if net_page == .Room {
		if net_board.w >
		   0 { w = max(w, net_board.w * TILE + 20); h = net_grid_y + net_board.h * TILE + 182 } else { h = 320 }
	}
	window_w = w; window_h = h
	net_grid_x = (w - net_board.w * TILE) / 2
	mon := rl.GetCurrentMonitor(); mw, mh := int(rl.GetMonitorWidth(mon)), int(rl.GetMonitorHeight(mon))
	scale = clamp(preferred_scale, 1, max(1, min((mw - 40) / w, (mh - 100) / h)))
	rl.SetWindowSize(i32(w * scale), i32(h * scale)); keep_on_screen()
	net_pressed = -1; dialog_press = {}; net_cell_pressed = -1; net_chord_pending = false
}
net_button :: proc(id: int, r: Rect, label: string, enabled: bool = true) {
	mx, my := mouse(); hit := inside(r, mx, my)
	if enabled && net_mouse_press && hit { net_pressed = id; dialog_press = r }
	if enabled && net_mouse_release && hit && net_pressed == id { net_action = id }
	if enabled { button(r, label) } else { bevel(r, false, 1); outline(r, SHADOW); center_text(label, r, SHADOW) }
}
net_checkbox :: proc(id: int, x, y: int, label: string, checked: bool) {
	r := Rect{x, y, 16 + text_width(label, 9) + 4, 14}
	mx, my := mouse(); hit := inside(r, mx, my)
	if net_mouse_press && hit { net_pressed = id }
	if net_mouse_release && hit && net_pressed == id { net_action = id }
	bevel({x, y + 1, 12, 12}, true, 1); fill({x + 2, y + 3, 8, 8}, WHITE)
	if checked { checkmark(x + 1, y + 2, BLACK) }
	text(label, x + 16, y + 3, BLACK, 9)
}
// net_hit turns a click on r into action id; right clicks give alt.
net_hit :: proc(r: Rect, id, alt: int) -> bool {
	mx, my := mouse()
	if !inside(r, mx, my) { return false }
	if net_mouse_press { net_pressed = id }
	if net_mouse_release && net_pressed == id { net_action = id }
	if alt >= 0 && rl.IsMouseButtonPressed(.RIGHT) { net_action = alt }
	return true
}
net_title :: proc(label: string) {
	rect(0, 0, window_w, 20, NAVY); text(fit_text(label, window_w - 75), 7, 5, WHITE)
	net_button(1, {window_w - 60, 2, 55, 16}, "Offline", net_can_close())
}
net_status :: proc() {
	r := Rect{5, window_h - 20, window_w - 10, 15}; bevel(r, true, 1)
	msg := net_str(&net_message)
	if !net_idle() && net_last != "move" { msg = "Working..." }
	text(fit_text(msg, r.w - 8, 9), r.x + 4, r.y + 3, BLACK, 9)
}
net_login_ui :: proc() {
	net_title("Minesweeper++ - Sign in")
	text("Server", 16, 30); net_field(0, {16, 44, 328, 22})
	text("Username", 16, 74); net_field(1, {16, 88, 328, 22})
	text("Password", 16, 118); net_field(2, {16, 132, 272, 22})
	net_button(43, {294, 132, 50, 22}, "Hide" if net_show_password else "Show")
	net_checkbox(42, 16, 161, "Keep me signed in on this computer", net_remember)
	text("Names: 3-20 letters, digits or underscores.", 16, 183, BLACK, 9)
	text("New passwords: at least 15 characters.", 16, 196, BLACK, 9)
	net_button(2, {16, 214, 158, 24}, "Sign in", !net_wait)
	net_button(3, {186, 214, 158, 24}, "Create account", !net_wait)
	if net_saved_session {
		label := fit_text(fmt.tprintf("Continue as %s", net_str(&net_saved_name)), 316)
		net_button(44, {16, 246, 328, 24}, label, !net_wait)
	}
	text("Remote servers require HTTPS. Enter to sign in.", 16, 284, SHADOW, 9)
}
net_home_ui :: proc() {
	net_title(fmt.tprintf("Online - %s", net_str(&net_name)))
	net_list_page = clamp(net_list_page, 0, max(0, (net_count - 1) / 5))
	idle := net_idle()
	text("New room", 10, 27)
	net_button(10, {10, 42, 124, 22}, net_labels[net_mode], idle)
	net_button(11, {140, 42, 108, 22}, net_diffs[1 if net_mode == 6 else net_diff], idle && net_mode != 6)
	net_button(
		12,
		{254, 42, 96, 22},
		"Private" if net_private || net_mode >= 5 else "Public",
		idle && net_mode < 5,
	)
	can_create := !(net_mode == 6 && net_str(&net_daily) != "ready" && net_daily.n > 0)
	net_button(13, {10, 69, 108, 22}, "Create / play", idle && can_create)
	net_button(27, {124, 69, 108, 22}, "Quick match", idle && net_mode < 5 && !net_private)
	net_button(14, {238, 69, 112, 22}, "Leaderboard", idle)
	if net_mode == 6 && net_str(&net_daily) == "completed" { checkmark(112, 47, GREEN) }
	text("Room code", 10, 102); net_field(3, {80, 96, 100, 22})
	net_button(15, {185, 96, 77, 22}, "Join", idle); net_button(16, {267, 96, 83, 22}, "Watch", idle)
	text("Public rooms", 10, 129)
	if net_online_players > 0 { text(fmt.tprintf("%d online", net_online_players), 88, 131, GREEN, 9) }
	net_button(17, {278, 123, 72, 20}, "Refresh", idle)
	bevel({10, 146, 340, 93}, true, 1); fill({12, 148, 336, 89}, WHITE)
	for i in 0 ..< 5 {
		j := net_list_page * 5 + i; if j >= net_count { break }
		r := Rect{12, 148 + i * 17, 336, 17}; mx, my := mouse(); hover := inside(r, mx, my)
		chosen := net_str(&net_rows[j].code) == net_input_str(3)
		if hover || chosen { fill(r, NAVY) }
		text(
			fit_text(net_str(&net_rows[j].label), r.w - 8, 9),
			r.x + 3,
			r.y + 3,
			WHITE if hover || chosen else BLACK,
			9,
		)
		if hover && net_mouse_release && idle {
			now := rl.GetTime()
			if net_row_click == j &&
			   now - net_row_click_at <
				   0.4 { net_action = 15; net_row_click = -1 } else { net_row_click = j; net_row_click_at = now }
			net_input_set(3, net_str(&net_rows[j].code))
		}
	}
	if net_count == 0 { text("No public rooms. Create one or use Quick match.", 17, 151, SHADOW, 9) }
	net_button(18, {10, 243, 38, 19}, "<", net_list_page > 0)
	net_button(19, {53, 243, 38, 19}, ">", (net_list_page + 1) * 5 < net_count)
	text(fmt.tprintf("Page %d of %d", net_list_page + 1, max(1, (net_count + 4) / 5)), 100, 248, BLACK, 9)
	text("Double-click a room to join", 350 - text_width("Double-click a room to join", 9), 248, SHADOW, 9)
	net_button(20, {10, 270, 108, 22}, "Upload save", idle && !net_cloud_pending)
	net_button(21, {124, 270, 108, 22}, "Get cloud save", idle && !net_cloud_pending)
	net_button(22, {238, 270, 112, 22}, "Sign out", idle && !net_cloud_pending)
	if net_cloud_pending {
		net_button(
			23,
			{10, 298, 166, 21},
			"Replace local save",
		); net_button(24, {184, 298, 166, 21}, "Cancel")
	} else {
		net_button(25, {10, 298, 166, 21}, "Resume room", idle)
		net_button(28, {184, 298, 166, 21}, "My profile", idle)
	}
}
net_account_ui :: proc() {
	net_title("Account")
	text("Current password", 16, 48); net_field(5, {16, 62, 328, 22})
	text("New password", 16, 100); net_field(6, {16, 114, 328, 22})
	text("Confirm password", 16, 152); net_field(7, {16, 166, 328, 22})
	text("Use at least 15 characters.", 16, 202, BLACK, 9)
	text("Every device will need to sign in again.", 16, 217, BLACK, 9)
	net_button(29, {16, 244, 158, 24}, "Change password", net_idle())
	net_button(33, {186, 244, 158, 24}, "Cancel", net_idle())
}
net_score_label :: proc() -> string {
	return "Rating" if net_score_mode == NET_RATING else net_labels[net_score_mode]
}
net_load_scores :: proc() {
	switch {
	case net_score_mode == NET_RATING:
		_ = net_request("scores\trating\t0", "scores")
	case net_score_mode == 6 && net_rank_offset > 0:
		_ = net_request(fmt.tprintf("scores\tdaily\t1\t%d", net_rank_offset), "scores")
	case:
		// daily boards are always intermediate
		d := 1 if net_score_mode == 6 else net_diff
		_ = net_request(fmt.tprintf("scores\t%s\t%d", net_modes[net_score_mode], d), "scores")
	}
}
net_scores_ui :: proc() {
	net_title("Global leaderboard")
	idle := net_idle()
	rating := net_score_mode == NET_RATING
	net_button(10, {10, 28, 124, 22}, net_score_label(), idle)
	diff := "-" if rating else net_diffs[1 if net_score_mode == 6 else net_diff]
	net_button(11, {140, 28, 108, 22}, diff, idle && net_score_mode < 6)
	net_button(14, {254, 28, 96, 22}, "Refresh", idle)
	if net_score_mode == 6 {
		net_button(37, {10, 55, 40, 20}, "<", idle && net_rank_offset < 365)
		center_text(fmt.tprintf("%s UTC", net_str(&net_rank_date)), {54, 55, 252, 20})
		net_button(38, {310, 55, 40, 20}, ">", idle && net_rank_offset > 0)
	} else { text("Elo from rated games" if rating else "Best times", 12, 61, BLACK, 9) }
	text(
		"Click a player for their profile",
		350 - text_width("Click a player for their profile", 9),
		61,
		SHADOW,
		9,
	)
	bevel({10, 80, 340, 174}, true, 1); fill({12, 82, 336, 170}, WHITE)
	mx, my := mouse()
	for i in 0 ..< 10 {
		j := net_list_page * 10 + i; if j >= net_count { break }
		r := Rect{12, 82 + i * 17, 336, 17}
		name := net_str(&net_rows[j].name)
		hover := net_profiles && inside(r, mx, my)
		if hover { fill(r, NAVY) }
		if net_profiles { draw_avatar(name, 15, r.y + 2, 13); net_avatar_want(name); _ = net_hit(r, 140 + i, -1) }
		text(fit_text(net_str(&net_rows[j].label), 310), 32, r.y + 4, WHITE if hover else BLACK)
	}
	if net_count == 0 { text("No scores retained.", 17, 85, SHADOW) }
	personal := net_str(&net_rank_personal) if net_rank_personal.n > 0 else "Not ranked"
	text(fit_text(personal, 340, 9), 10, 260, BLACK, 9)
	text(fmt.tprintf("%d ranked players", net_rank_total), 10, 273, SHADOW, 9)
	net_button(18, {10, 291, 42, 20}, "<", net_list_page > 0)
	net_button(19, {58, 291, 42, 20}, ">", (net_list_page + 1) * 10 < net_count)
	net_button(26, {250, 289, 100, 24}, "Back", idle)
}
net_hover_cell :: proc() -> int {
	mx, my := mouse()
	b := &net_board
	if !inside({net_grid_x, net_grid_y, b.w * TILE, b.h * TILE}, mx, my) { return -1 }
	return (my - net_grid_y) / TILE * b.w + (mx - net_grid_x) / TILE
}

net_board_input :: proc() {
	if !net_can_move() { net_cell_pressed = -1; return }
	hover := net_hover_cell()
	if net_mouse_press {
		net_cell_pressed = hover
		net_chord_pending = false
	}
	if hover < 0 { return }
	if rl.IsMouseButtonDown(.LEFT) && rl.IsMouseButtonDown(.RIGHT) { net_chord_pending = true }
	if rl.IsMouseButtonPressed(.MIDDLE) {
		net_move(hover, "chord")
	} else if rl.IsMouseButtonPressed(.RIGHT) && !net_chord_pending {
		net_move(hover, "flag")
	} else if net_mouse_release && net_cell_pressed == hover {
		c := net_board.grid[hover]
		chord := net_chord_pending || (c >= '1' && c <= '8' && player.quick_chord)
		net_move(hover, "chord" if chord else "open")
	}
}

net_grid :: proc(view: ^[field.CAP]u8) {
	b := &net_board; x, y := net_grid_x, net_grid_y
	bevel({x - 3, y - 3, b.w * TILE + 6, b.h * TILE + 6}, true, 3)
	hover := net_hover_cell()
	playable := net_can_move()
	now := rl.GetTime()
	for i in 0 ..< b.w * b.h {
		r := Rect{x + (i % b.w) * TILE, y + (i / b.w) * TILE, TILE, TILE}; c := view[i]
		switch c {
		case '.', 'F':
			pressed := playable && i == hover && i == net_cell_pressed && rl.IsMouseButtonDown(.LEFT)
			bevel(r, pressed, 2)
			if c == 'F' { flag(r.x, r.y) }
		case 'p':
			// sent, waiting for the server to say what is underneath
			fill(r, GRAY); rect(r.x, r.y, TILE, 1, SHADOW); rect(r.x, r.y, 1, TILE, SHADOW)
		case:
			fill(r, RED if c == 'X' else GRAY); rect(r.x, r.y, TILE, 1, SHADOW)
			rect(r.x, r.y, 1, TILE, SHADOW)
			if c == 'X' { mine(r.x, r.y) } else { clue(int(c - '0'), r.x, r.y) }
			if age := f32(now) - net_reveal_at[i]; net_reveal_at[i] > 0 && age < 0.12 {
				fill(r, rl.Color{255, 255, 255, u8(60 * (1 - age / 0.12))})
			}
		}
		draw_click(r, i, now)
	}
}
// lobby modes; ranked and daily rooms start at once
NET_LOBBY_MODES :: 5
net_player_status :: proc(pl: ^Net_Player, lobby: bool) -> (string, rl.Color) {
	if pl.has_delta &&
	   net_str(&net_phase) ==
		   "ended" { return fmt.tprintf("%+d", pl.delta), GREEN if pl.delta >= 0 else RED }
	if lobby { return fmt.tprintf("%d", pl.elo) if net_room_rated && pl.elo > 0 else "ready", SHADOW }
	phase := net_str(&pl.phase)
	switch {
	case strings.has_prefix(phase, "won"):
		return "won", GREEN
	case strings.has_prefix(phase, "lost"):
		return "lost", RED
	case strings.has_prefix(phase, "playing "):
		return phase[8:], BLACK
	}
	return "" if phase == "playing" else phase, SHADOW
}
net_room_ui :: proc() {
	now := rl.GetTime()
	mode := net_str(&net_room_mode)
	mode_label := net_mode_label(mode)
	title := fmt.tprintf(
		"%s - %s - %s%s",
		mode_label,
		net_diffs[net_room_diff],
		net_str(&net_room),
		" - Rated" if net_room_rated else "",
	)
	net_title(title)
	text(fmt.tprintf("Room %s  |  %s", net_str(&net_room), net_str(&net_role)), 10, 27)
	idle := net_idle()
	host := net_str(&net_role) == "host"
	net_button(30, {window_w - 76, 24, 66, 20}, "Leave", idle)
	base := 66
	lobby := net_board.w == 0
	if !lobby {
		b := &net_board
		view: [field.CAP]u8
		flags := net_view_grid(&view)
		led(10, 48, b.mines - flags); led(window_w - 53, 48, int(net_clock_ms(&b.clock, now)) / 1000)
		label := net_str(&net_phase)
		switch {
		case label == "ended":
			label = fmt.tprintf("Result: %s", net_str(&net_winner))
		case net_countdown > 0:
			left := net_countdown_left()
			label = fmt.tprintf("Starts in %d", left) if left > 0 else "Starting..."
		case net_spectating:
			label = fmt.tprintf("Watching %s", net_str(&net_view))
		case mode == "relay":
			label = fmt.tprintf("Turn: %s", net_str(&net_turn))
		case:
			label = net_str(&b.phase)
		}
		center_text(fit_text(label, window_w - 116), {58, 51, window_w - 116, 20})
		if net_str(&net_phase) == "ended" && host && mode != "daily" {
			if mode == "ranked" {
				net_button(34, {window_w / 2 - 50, 77, 100, 21}, "Rematch", idle)
			} else {
				net_button(34, {window_w / 2 - 104, 77, 100, 21}, "Rematch", net_player_count >= 2 && idle)
				net_button(39, {window_w / 2 + 4, 77, 100, 21}, "Lobby", idle)
			}
		} else if net_str(&net_phase) == "ended" && mode != "daily" && mode != "ranked" {
			center_text("Waiting for the host", {10, 78, window_w - 20, 18}, SHADOW)
		} else if net_spectating { center_text("Select a player below", {10, 78, window_w - 20, 18}) }
		net_grid(&view); base = net_grid_y + b.h * TILE + 8
		text("Players", 10, base, BLACK, 9)
	} else {
		mi := net_mode_index(mode)
		configurable := host && idle && mi >= 0 && mi < NET_LOBBY_MODES
		net_button(40, {10, 48, 124, 20}, mode_label, configurable)
		net_button(41, {140, 48, 108, 20}, net_diffs[net_room_diff], configurable)
		net_button(31, {254, 48, 96, 20}, "Start", host && net_player_count >= 2 && idle)
		net_button(35, {10, 72, 80, 20}, "Copy code")
		net_button(36, {94, 72, 76, 20}, "Private" if net_room_private else "Public", host && idle)
		net_button(
			45,
			{174, 72, 76, 20},
			"Rated" if net_room_rated else "Casual",
			host && idle && net_rated_mode(mode),
		)
		hint := "Waiting for host."
		if host { hint = "Ready." if net_player_count >= 2 else "Invite a player." }
		text(fit_text(hint, 94, 9), 256, 78, SHADOW, 9)
		base = 98
		text(fmt.tprintf("Players %d/%d", net_player_count, 2 if mode == "duel" else 8), 10, base, BLACK, 9)
	}
	watching := net_spectating || net_str(&net_role) == "watch"
	cw := window_w / 2 - 16
	for i in 0 ..< net_player_count {
		pl := &net_players[i]
		x := 10 + (i % 2) * (window_w / 2); y := base + 13 + (i / 2) * 14
		r := Rect{x, y - 1, cw, 14}
		name := net_str(&pl.name)
		hover := net_hit(r, 100 + i, 120 + i)
		selected := net_spectating && name == net_str(&net_view)
		if (hover && (watching || net_profiles)) || selected { fill(r, NAVY) }
		ink := WHITE if (hover && (watching || net_profiles)) || selected else BLACK
		draw_avatar(name, x + 1, y, 12)
		text(fit_text(name, cw - 92, 9), x + 16, y + 2, ink, 9)
		if !lobby {
			bar := Rect{x + cw - 74, y + 3, 36, 8}
			phase := net_str(&pl.phase)
			color := NAVY
			if strings.has_prefix(
				phase,
				"won",
			) { color = GREEN } else if strings.has_prefix(phase, "lost") { color = rl.Color{128, 0, 0, 255} }
			bevel(bar, true, 1)
			width := int(f32(bar.w - 2) * net_progress(pl, now) / 100 + 0.5)
			fill({bar.x + 1, bar.y + 1, width, bar.h - 2}, color)
		}
		status, color := net_player_status(pl, lobby)
		text(fit_text(status, 34, 9), x + cw - 34, y + 2, WHITE if ink == WHITE else color, 9)
	}
	chat_y := base + 72
	bevel({10, chat_y, window_w - 20, 47}, true, 1); fill({12, chat_y + 2, window_w - 24, 43}, WHITE)
	for i in max(0, net_chat_count - 3) ..< net_chat_count {
		text(
			fit_text(net_str(&net_chats[i]), window_w - 30, 9),
			15,
			chat_y + 4 + (i - max(0, net_chat_count - 3)) * 13,
			BLACK,
			9,
		)
	}
	if net_chat_count == 0 { text("No messages yet.", 15, chat_y + 4, SHADOW, 9) }
	net_field(4, {10, chat_y + 51, window_w - 85, 21})
	net_button(32, {window_w - 69, chat_y + 51, 59, 21}, "Send", idle)
	if lobby { text("Share the room code. Right-click a player for their profile.", 10, chat_y + 82, SHADOW, 9) }
}
net_submit :: proc(cmd, kind: string) -> bool {
	sent := net_request(cmd, kind)
	if sent && kind != "move" { net_clear_moves() }
	return sent
}
net_room_code :: proc() -> string {
	return strings.to_upper(strings.trim_space(net_input_str(3)), context.temp_allocator)
}
net_do :: proc(id: int) {
	switch {
	case id >= 100 && id < 100 + net_player_count:
		name := net_str(&net_players[id - 100].name)
		if net_spectating || net_str(&net_role) == "watch" {
			_ = net_submit(fmt.tprintf("watch_player\t%s", name), "watch_player")
		} else { net_open_profile(name) }
		return
	case id >= 120 && id < 120 + net_player_count:
		net_open_profile(net_str(&net_players[id - 120].name)); return
	case id >= 140 && id < 150:
		if j := net_list_page * 10 + id - 140; j < net_count { net_open_profile(net_str(&net_rows[j].name)) }
		return
	}
	switch id {
	case 1:
		net_close()
	case 2:
		net_login(false)
	case 3:
		net_login(true)
	case 10:
		if net_page == .Scores {
			net_score_mode = (net_score_mode + 1) % (NET_RATING + 1); net_rank_offset = 0; net_load_scores()
		} else { net_mode = (net_mode + 1) % len(net_modes) }
	case 11:
		net_diff = (net_diff + 1) % 3; if net_page == .Scores { net_load_scores() }
	case 12:
		net_private = !net_private
	case 13:
		cmd := fmt.tprintf(
			"create\t%s\t%d\t%d",
			net_modes[net_mode],
			1 if net_mode == 6 else net_diff,
			1 if net_private else 0,
		)
		_ = net_request(cmd, "create")
	case 14:
		if net_page != .Scores { net_rank_offset = 0; net_score_mode = net_mode }
		net_load_scores()
	case 15, 16:
		code := net_room_code()
		if len(code) == 0 { net_set(&net_message, "Enter a room code."); net_focus = 3; return }
		net_input_set(3, code)
		_ = net_request(fmt.tprintf("%s\t%s", "join" if id == 15 else "watch", code), "join")
	case 17, 26:
		_ = net_request("rooms", "rooms")
	case 18:
		net_list_page = max(0, net_list_page - 1)
	case 19:
		net_list_page += 1
	case 20:
		net_upload()
	case 21:
		_ = net_request("cloud_get", "cloud_get")
	case 22:
		_ = net_request("logout", "logout")
	case 23:
		if !net_signed || !net_cloud_pending { return }; player = net_cloud; questions = player.questions
		board.questions = questions
		preferred_scale = player.scale
		save()
		net_clear_cloud()
		net_set(&net_message, "Cloud save restored.")
		net_layout()
	case 24:
		net_clear_cloud(); net_set(&net_message, "Cancelled.")
	case 25:
		_ = net_request("state", "rejoin")
	case 27:
		_ = net_request(fmt.tprintf("quick\t%s\t%d", net_modes[net_mode], net_diff), "quick")
	case 28:
		net_open_profile(net_str(&net_name))
	case 29:
		if len(net_input_str(6)) < 15 ||
		   net_input_str(6) != net_input_str(7) { net_set(&net_message, "Check the new passwords."); return }
		cmd := fmt.tprintf("change_password\t%s\t%s", net_input_str(5), net_input_str(6))
		if net_request(
			cmd,
			"change_password",
		) { net_inputs[5] = {}; net_inputs[6] = {}; net_inputs[7] = {}; net_focus = -1 }
	case 33:
		net_inputs[5] = {}; net_inputs[6] = {}; net_inputs[7] = {}; net_focus = -1
		net_page = .Profile if net_prof.name.n > 0 else .Home
		net_layout()
	case 30:
		_ = net_submit("leave", "leave")
	case 31:
		_ = net_submit("start", "start")
	case 34:
		_ = net_submit("rematch", "rematch")
	case 35:
		buf: [257]u8
		for i in 0 ..< net_room.n { buf[i] = net_room.data[i] }
		rl.SetClipboardText(cstring(&buf[0])); net_set(&net_message, "Room code copied.")
	case 36:
		_ = net_submit("privacy\t0" if net_room_private else "privacy\t1", "privacy")
	case 37:
		net_rank_offset = min(365, net_rank_offset + 1); net_load_scores()
	case 38:
		net_rank_offset = max(0, net_rank_offset - 1); net_load_scores()
	case 39:
		_ = net_submit("lobby", "lobby")
	case 40:
		mi := net_mode_index(net_str(&net_room_mode)); if mi < 0 || mi >= NET_LOBBY_MODES { return }
		next := (mi + 1) % NET_LOBBY_MODES
		// a duel holds two players
		if net_modes[next] == "duel" && net_player_count > 2 { next = (next + 1) % NET_LOBBY_MODES }
		_ = net_submit(fmt.tprintf("settings\t%s\t%d", net_modes[next], net_room_diff), "settings")
	case 41:
		mi := net_mode_index(net_str(&net_room_mode)); if mi < 0 || mi >= NET_LOBBY_MODES { return }
		_ = net_submit(fmt.tprintf("settings\t%s\t%d", net_modes[mi], (net_room_diff + 1) % 3), "settings")
	case 42:
		net_remember = !net_remember
		if !net_remember { ms_remember(0) }
	case 43:
		net_show_password = !net_show_password
	case 44:
		net_restore()
	case 45:
		_ = net_submit("rated\t0" if net_room_rated else "rated\t1", "rated")
	case 50:
		net_profile_close()
	case 51, 52:
		net_open_profile(net_str(&net_prof.name), id - 51)
	case 53, 54:
		net_open_profile(net_str(&net_prof.name), net_prof.category, net_prof.page + (1 if id == 54 else -1))
	case 55:
		net_open_editor()
	case 56:
		net_page = .Account; net_focus = -1; net_set(&net_message, ""); net_layout()
	case 57:
		room := net_str(&net_prof.where_room)
		_ = net_request(
			fmt.tprintf("%s\t%s", "join" if net_str(&net_prof.where_phase) == "lobby" else "watch", room),
			"join",
		)
	case 58:
		if net_submit(
			fmt.tprintf("kick\t%s", net_str(&net_prof.name)),
			"kick",
		) { net_page = .Room; net_layout() }
	case 59:
		net_open_profile(net_input_str(8))
	case 60:
		edit_undo()
	case 61:
		edit_checkpoint()
		for i in 0 ..< avatar.PIXELS { net_edit_pixels[i] = avatar.BACKGROUND }
	case 62:
		net_edit_mirror = !net_edit_mirror
	case 63:
		net_avatar_send(false)
	case 64:
		net_avatar_send(true)
	case 65:
		net_page = .Profile; net_focus = -1; net_set(&net_message, ""); net_layout()
	case 66:
		net_editor_import(strings.trim_space(net_input_str(9)))
	case 32:
		msg := strings.trim_space(net_input_str(4))
		if len(msg) == 0 { return }
		if len(msg) > 100 { net_set(&net_message, "Chat messages are limited to 100 characters."); return }
		if net_submit(fmt.tprintf("chat\t%s", msg), "chat") { net_inputs[4] = {} }
	}
}
online_frame :: proc() {
	net_receive()
	net_action = -1; net_field_hit = false; net_hover_edit = false
	focused := rl.IsWindowFocused()
	net_mouse_press =
		focused &&
		rl.IsMouseButtonPressed(.LEFT); net_mouse_release = focused && rl.IsMouseButtonReleased(.LEFT)
	if !focused {
		net_pressed = -1; net_cell_pressed = -1; net_chord_pending = false; net_drag = false; dialog_press = {}
	}
	if focused && net_page == .Room && net_board.w > 0 { net_board_input() }
	net_dispatch()
	if rl.IsFileDropped() {
		files := rl.LoadDroppedFiles()
		if net_page == .Avatar && files.count > 0 { net_editor_import(string(files.paths[0])) }
		rl.UnloadDroppedFiles(files)
	}
	rl.BeginDrawing(); rl.ClearBackground(GRAY); bevel({0, 20, window_w, window_h - 20}, false, 2)
	switch net_page {
	case .Login:
		net_login_ui()
	case .Home:
		net_home_ui()
	case .Room:
		net_room_ui()
	case .Scores:
		net_scores_ui()
	case .Account:
		net_account_ui()
	case .Profile:
		net_profile_ui()
	case .Avatar:
		net_avatar_editor_ui()
	}
	net_status()
	if net_mouse_press && !net_field_hit { net_focus = -1; net_drag = false }
	if net_mouse_release {
		net_pressed = -1; net_drag = false; net_cell_pressed = -1; net_chord_pending = false; dialog_press = {}
	}
	escape := focused && rl.IsKeyPressed(.ESCAPE)
	if focused {
		net_edit_key()
		if (rl.IsKeyPressed(.ENTER) || rl.IsKeyPressed(.KP_ENTER)) && net_action < 0 {
			switch net_page {
			case .Login:
				net_action = 2
			case .Home:
				if net_focus == 3 { net_action = 15 }
			case .Room:
				if net_focus == 4 { net_action = 32 }
			case .Account:
				net_action = 29
			case .Profile:
				if net_focus == 8 { net_action = 59 }
			case .Avatar:
				if net_focus == 9 { net_action = 66 }
			case .Scores:
			}
		}
		if net_page == .Avatar && net_focus != 9 && command_down() && rl.IsKeyPressed(.Z) { edit_undo() }
	}
	// EndDrawing polls the next frame's input. Finish reading keys first,
	// then apply page changes that may resize the window.
	rl.EndDrawing()
	if escape && net_idle() {
		switch {
		case net_page == .Avatar:
			net_do(65)
		case net_page == .Account:
			net_do(33)
		case net_page == .Profile:
			net_profile_close()
		case net_page == .Room && net_retry_delay == 0:
			_ = net_submit("leave", "leave")
		case:
			net_close()
		}
	} else if focused && net_action >= 0 {
		net_do(net_action)
	}
	cursor := rl.MouseCursor.IBEAM if net_hover_edit else rl.MouseCursor.ARROW
	if cursor != last_cursor { rl.SetMouseCursor(cursor); last_cursor = cursor }
}
