package minesweeper

import rl "vendor:raylib"
import "core:fmt"

net_mouse_press, net_mouse_release, net_field_hit, net_hover_edit: bool
net_action, net_pressed, net_cell_pressed := -1, -1, -1
net_click_cell := -1
net_click_kind: string
net_grid_x: int
net_grid_y :: 106
net_initialized: bool

online_open :: proc() {
	if !ONLINE { say("Build with make online to play online."); return }
	if !net_initialized { net_input_set(0, "http://127.0.0.1:8848"); net_initialized = true }
	net_active =
		true; net_page = .Home if net_signed else .Login; net_focus = -1; menu = .None; close_dialog()
	press_cell = -1; face_down = false; chord_pending = false; net_layout()
	if net_signed && !net_wait { _ = net_request("state", "resume") }
}
net_close :: proc() {
	if net_page == .Room { net_set(&net_message, "Leave the room first."); return }
	if net_wait { return }
	net_active =
		false; net_inputs[5] = {}; net_inputs[6] = {}; net_inputs[7] = {}; net_clear_cloud(); net_focus = -1; net_drag = false; net_inputs[2] = {}; dialog_press = {}; net_pressed = -1; last_frame = rl.GetTime(); resize()
}
net_layout :: proc() {
	w, h := 360, 350
	if net_page == .Room {
		if net_board.w >
		   0 { w = max(w, net_board.w * TILE + 20); h = net_grid_y + net_board.h * TILE + 174 } else { h = 320 }
	}
	window_w = w; window_h = h
	net_grid_x = (w - net_board.w * TILE) / 2
	mon := rl.GetCurrentMonitor(); mw, mh := int(rl.GetMonitorWidth(mon)), int(rl.GetMonitorHeight(mon))
	scale = clamp(preferred_scale, 1, max(1, min((mw - 40) / w, (mh - 100) / h)))
	rl.SetWindowSize(
		i32(w * scale),
		i32(h * scale),
	); net_pressed = -1; dialog_press = {}; net_cell_pressed = -1
}
net_button :: proc(id: int, r: Rect, label: string, enabled: bool = true) {
	mx, my := mouse(); hit := inside(r, mx, my)
	if enabled && net_mouse_press && hit { net_pressed = id; dialog_press = r }
	if enabled && net_mouse_release && hit && net_pressed == id { net_action = id }
	if enabled { button(r, label) } else { bevel(r, false, 1); outline(r, SHADOW); center_text(label, r, SHADOW) }
}
net_title :: proc(label: string) {
	rect(0, 0, window_w, 20, NAVY); text(fit_text(label, window_w - 75), 7, 5, WHITE)
	net_button(1, {window_w - 60, 2, 55, 16}, "Offline", !net_wait && net_page != .Room)
}
net_status :: proc() {
	r := Rect{5, window_h - 20, window_w - 10, 15}; bevel(r, true, 1)
	msg := net_str(&net_message)
	if net_wait &&
	   net_last ==
		   "move" { msg = "Move pending" } else if net_wait && net_last != "state" { msg = "Working..." }
	text(fit_text(msg, r.w - 8, 9), r.x + 4, r.y + 3, BLACK, 9)
}
net_login_ui :: proc() {
	net_title("Minesweeper++ - Sign in")
	text("Server", 16, 48); net_field(0, {16, 62, 328, 22})
	text("Username", 16, 100); net_field(1, {16, 114, 328, 22})
	text("Password", 16, 152); net_field(2, {16, 166, 328, 22})
	text("Names: 3-20 letters, digits or underscores.", 16, 202, BLACK, 9)
	text("New passwords: at least 15 characters.", 16, 217, BLACK, 9)
	net_button(2, {16, 244, 158, 24}, "Sign in", !net_wait)
	net_button(3, {186, 244, 158, 24}, "Create account", !net_wait)
	text("Use a server URL. Remote connections require HTTPS.", 16, 283, SHADOW, 9)
}
net_home_ui :: proc() {
	net_title(fmt.tprintf("Online - %s", net_str(&net_name)))
	text("New room", 10, 27)
	net_button(10, {10, 42, 124, 22}, net_labels[net_mode], !net_wait)
	net_button(
		11,
		{140, 42, 108, 22},
		net_diffs[1 if net_mode == 6 else net_diff],
		!net_wait && net_mode != 6,
	)
	net_button(
		12,
		{254, 42, 96, 22},
		"Private" if net_private || net_mode >= 5 else "Public",
		!net_wait && net_mode < 5,
	)
	net_button(
		13,
		{10, 69, 108, 22},
		"Create / play",
		!net_wait && !(net_mode == 6 && net_str(&net_daily) != "ready" && net_daily.n > 0),
	)
	net_button(27, {124, 69, 108, 22}, "Quick match", !net_wait && net_mode < 5 && !net_private)
	net_button(14, {238, 69, 112, 22}, "Leaderboard", !net_wait)
	if net_mode == 6 && net_str(&net_daily) == "completed" { checkmark(112, 47, GREEN) }
	text("Room code", 10, 102); net_field(3, {80, 96, 100, 22})
	net_button(
		15,
		{185, 96, 77, 22},
		"Join",
		!net_wait,
	); net_button(16, {267, 96, 83, 22}, "Watch", !net_wait)
	text("Public rooms", 10, 129); net_button(17, {278, 123, 72, 20}, "Refresh", !net_wait)
	bevel({10, 146, 340, 93}, true, 1); fill({12, 148, 336, 89}, WHITE)
	for i in 0 ..< 5 {
		j := net_list_page * 5 + i; if j >= net_count { break }
		r := Rect{12, 148 + i * 17, 336, 17}; mx, my := mouse(); hover := inside(r, mx, my)
		if hover { fill(r, NAVY) }
		text(
			fit_text(net_str(&net_rows[j].label), r.w - 8, 9),
			r.x + 3,
			r.y + 3,
			WHITE if hover else BLACK,
			9,
		)
		if hover && net_mouse_release && !net_wait { net_input_set(3, net_str(&net_rows[j].code)) }
	}
	net_button(18, {10, 243, 38, 19}, "<", net_list_page > 0)
	net_button(19, {53, 243, 38, 19}, ">", (net_list_page + 1) * 5 < net_count)
	text(fmt.tprintf("Page %d", net_list_page + 1), 100, 248, BLACK, 9)
	net_button(20, {10, 270, 108, 22}, "Upload save", !net_wait && !net_cloud_pending)
	net_button(21, {124, 270, 108, 22}, "Get cloud save", !net_wait && !net_cloud_pending)
	net_button(22, {238, 270, 112, 22}, "Sign out", !net_wait && !net_cloud_pending)
	if net_cloud_pending { net_button(23, {10, 298, 166, 21}, "Replace local save"); net_button(24, {184, 298, 166, 21}, "Cancel") } else { net_button(25, {10, 298, 166, 21}, "Resume room", !net_wait); net_button(28, {184, 298, 166, 21}, "Account", !net_wait) }
}
net_account_ui :: proc() {
	net_title("Account")
	text("Current password", 16, 48); net_field(5, {16, 62, 328, 22})
	text("New password", 16, 100); net_field(6, {16, 114, 328, 22})
	text("Confirm password", 16, 152); net_field(7, {16, 166, 328, 22})
	text("Use at least 15 characters.", 16, 202, BLACK, 9)
	text("You will need to sign in again.", 16, 217, BLACK, 9)
	net_button(29, {16, 244, 158, 24}, "Change password", !net_wait)
	net_button(33, {186, 244, 158, 24}, "Cancel", !net_wait)
}
net_scores_ui :: proc() {
	net_title("Global leaderboard")
	net_button(10, {10, 28, 124, 22}, net_labels[net_mode], !net_wait)
	net_button(
		11,
		{140, 28, 108, 22},
		net_diffs[1 if net_mode == 6 else net_diff],
		!net_wait && net_mode != 6,
	)
	net_button(14, {254, 28, 96, 22}, "Refresh", !net_wait)
	if net_mode == 6 {
		net_button(37, {10, 55, 40, 20}, "<", !net_wait && net_rank_offset < 365)
		center_text(fmt.tprintf("%s UTC", net_str(&net_rank_date)), {54, 55, 252, 20})
		net_button(38, {310, 55, 40, 20}, ">", !net_wait && net_rank_offset > 0)
	} else { text("Best times", 12, 61, BLACK, 9) }
	bevel({10, 80, 340, 174}, true, 1); fill({12, 82, 336, 170}, WHITE)
	for i in 0 ..< 10 {
		j := net_list_page * 10 + i; if j >= net_count { break }
		text(fit_text(net_str(&net_rows[j].label), 326), 17, 85 + i * 16)
	}
	if net_count == 0 { text("No scores retained.", 17, 85, SHADOW) }
	text(
		fit_text(net_str(&net_rank_personal) if net_rank_personal.n > 0 else "Not ranked", 340, 9),
		10,
		260,
		BLACK,
		9,
	)
	text(fmt.tprintf("%d ranked players", net_rank_total), 10, 273, SHADOW, 9)
	net_button(18, {10, 291, 42, 20}, "<", net_list_page > 0)
	net_button(19, {58, 291, 42, 20}, ">", (net_list_page + 1) * 10 < net_count)
	net_button(26, {250, 289, 100, 24}, "Back", !net_wait)
}
net_grid :: proc() {
	b := &net_board; x, y := net_grid_x, net_grid_y
	bevel({x - 3, y - 3, b.w * TILE + 6, b.h * TILE + 6}, true, 3)
	mx, my := mouse(); hover := -1
	if inside({x, y, b.w * TILE, b.h * TILE}, mx, my) { hover = (my - y) / TILE * b.w + (mx - x) / TILE }
	playable :=
		net_retry_delay == 0 &&
		net_countdown == 0 &&
		net_str(&net_phase) == "playing" &&
		net_str(&net_role) != "watch" &&
		!net_spectating &&
		net_str(&b.phase) == "playing"
	if net_mouse_press { net_cell_pressed = hover }
	if playable && hover >= 0 {
		if rl.IsMouseButtonPressed(.RIGHT) { net_click_cell = hover; net_click_kind = "flag" }
		if rl.IsMouseButtonPressed(.MIDDLE) { net_click_cell = hover; net_click_kind = "chord" }
		if net_mouse_release && net_cell_pressed == hover {
			c :=
				b.grid[hover]; net_click_cell = hover; net_click_kind = "chord" if c >= '0' && c <= '8' && player.quick_chord else "open"
		}
	}
	for i in 0 ..< b.w * b.h {
		r := Rect{x + (i % b.w) * TILE, y + (i / b.w) * TILE, TILE, TILE}; c := b.grid[i]
		if c == '.' ||
		   c ==
			   'F' { bevel(r, playable && i == hover && i == net_cell_pressed && rl.IsMouseButtonDown(.LEFT), 2); if c == 'F' { flag(r.x, r.y) } } else { fill(r, RED if c == 'X' else GRAY); rect(r.x, r.y, TILE, 1, SHADOW); rect(r.x, r.y, 1, TILE, SHADOW); if c == 'X' { mine(r.x, r.y) } else { clue(int(c - '0'), r.x, r.y) } }
	}
}
net_room_ui :: proc() {
	net_title(fmt.tprintf("%s - %s", net_str(&net_room_mode), net_str(&net_room)))
	text(fmt.tprintf("Room %s  |  %s", net_str(&net_room), net_str(&net_role)), 10, 27)
	net_button(30, {window_w - 76, 24, 66, 20}, "Leave", !net_wait || net_last == "state")
	base := 66
	if net_board.w > 0 {
		b := &net_board; led(10, 48, b.mines - b.flags); led(window_w - 53, 48, net_elapsed() / 1000)
		label := net_str(&net_phase)
		if label ==
		   "ended" { label = fmt.tprintf("Result: %s", net_str(&net_winner)) } else if net_countdown > 0 { label = fmt.tprintf("Starts in %d", net_countdown) } else if net_spectating { label = fmt.tprintf("Watching %s", net_str(&net_view)) } else if net_str(&net_room_mode) == "relay" { label = fmt.tprintf("Turn: %s", net_str(&net_turn)) } else { label = net_str(&b.phase) }
		center_text(fit_text(label, window_w - 116), {58, 51, window_w - 116, 20})
		if net_str(&net_phase) == "ended" &&
		   net_str(&net_role) == "host" &&
		   net_str(&net_room_mode) != "daily" {
			if net_str(&net_room_mode) == "ranked" {
				net_button(34, {window_w / 2 - 50, 77, 100, 21}, "Rematch", !net_wait || net_last == "state")
			} else {
				net_button(
					34,
					{window_w / 2 - 104, 77, 100, 21},
					"Rematch",
					net_player_count >= 2 && (!net_wait || net_last == "state"),
				)
				net_button(39, {window_w / 2 + 4, 77, 100, 21}, "Lobby", !net_wait || net_last == "state")
			}
		} else if net_spectating { center_text("Select a player below", {10, 78, window_w - 20, 18}) }
		net_grid(); base = net_grid_y + b.h * TILE + 8
	} else {
		text("Waiting for players.", 10, 49)
		net_button(35, {10, 67, 100, 20}, "Copy code")
		net_button(
			36,
			{116, 67, 92, 20},
			"Private" if net_room_private else "Public",
			net_str(&net_role) == "host" && (!net_wait || net_last == "state"),
		)
		net_button(
			31,
			{window_w - 106, 46, 96, 20},
			"Start",
			net_str(&net_role) == "host" && net_player_count >= 2 && (!net_wait || net_last == "state"),
		)
		base = 96
	}
	text("Players", 10, base, BLACK, 9)
	for i in 0 ..< net_player_count {
		x := 10 + (i % 2) * (window_w / 2); y := base + 13 + (i / 2) * 12
		r := Rect{x, y - 2, window_w / 2 - 16, 12}; mx, my := mouse()
		hover := (net_spectating || net_str(&net_role) == "watch") && inside(r, mx, my)
		selected := net_spectating && net_str(&net_player_names[i]) == net_str(&net_view)
		if hover || selected { fill(r, NAVY) }
		if hover && net_mouse_press { net_pressed = 100 + i }
		if hover && net_mouse_release && net_pressed == 100 + i { net_action = 100 + i }
		text(
			fit_text(net_str(&net_players[i]), window_w / 2 - 18, 9),
			x,
			y,
			WHITE if hover || selected else BLACK,
			9,
		)
	}
	chat_y := base + 64
	bevel({10, chat_y, window_w - 20, 47}, true, 1); fill({12, chat_y + 2, window_w - 24, 43}, WHITE)
	for i in max(0, net_chat_count - 3) ..< net_chat_count { text(fit_text(net_str(&net_chats[i]), window_w - 30, 9), 15, chat_y + 4 + (i - max(0, net_chat_count - 3)) * 13, BLACK, 9) }
	net_field(
		4,
		{10, chat_y + 51, window_w - 85, 21},
	); net_button(32, {window_w - 69, chat_y + 51, 59, 21}, "Send", !net_wait || net_last == "state")
	if net_board.w == 0 { text("Share the room code to invite a friend.", 10, chat_y + 82, SHADOW, 9) }
}
net_submit :: proc(cmd, kind: string) -> bool {
	sent := net_request(cmd, kind)
	if sent && kind != "move" { net_clear_moves() }
	return sent
}
net_do :: proc(id: int) {
	if id >= 100 &&
	   id <
		   100 +
			   net_player_count { _ = net_submit(fmt.tprintf("watch_player\t%s", net_str(&net_player_names[id - 100])), "watch_player"); return }
	switch id {
	case 1:
		net_close()
	case 2:
		net_login(false)
	case 3:
		net_login(true)
	case 10:
		net_mode = (net_mode + 1) % len(net_modes); net_rank_offset = 0
		if net_page == .Scores { net_do(14) }
	case 11:
		net_diff = (net_diff + 1) % 3; if net_page == .Scores { net_do(14) }
	case 12:
		net_private = !net_private
	case 13:
		_ = net_request(
			fmt.tprintf(
				"create\t%s\t%d\t%d",
				net_modes[net_mode],
				1 if net_mode == 6 else net_diff,
				1 if net_private else 0,
			),
			"create",
		)
	case 14:
		if net_page != .Scores { net_rank_offset = 0 }
		if net_mode == 6 &&
		   net_rank_offset >
			   0 { _ = net_request(fmt.tprintf("scores\tdaily\t1\t%d", net_rank_offset), "scores") } else { _ = net_request(fmt.tprintf("scores\t%s\t%d", net_modes[net_mode], net_diff), "scores") }
	case 15, 16:
		_ = net_request(fmt.tprintf("%s\t%s", "join" if id == 15 else "watch", net_input_str(3)), "join")
	case 17:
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
		_ = net_request("state", "resume")
	case 26:
		_ = net_request("rooms", "rooms")
	case 27:
		_ = net_request(fmt.tprintf("quick\t%s\t%d", net_modes[net_mode], net_diff), "quick")
	case 28:
		net_page = .Account; net_focus = -1; net_set(&net_message, ""); net_layout()
	case 29:
		if len(net_input_str(6)) < 15 ||
		   net_input_str(6) != net_input_str(7) { net_set(&net_message, "Check the new passwords."); return }
		if net_request(
			fmt.tprintf("change_password\t%s\t%s", net_input_str(5), net_input_str(6)),
			"change_password",
		) { net_inputs[5] = {}; net_inputs[6] = {}; net_inputs[7] = {}; net_focus = -1 }
	case 33:
		net_inputs[5] = {}; net_inputs[6] = {}; net_inputs[7] = {}; net_focus = -1; net_page = .Home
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
		net_rank_offset = min(365, net_rank_offset + 1); net_do(14)
	case 38:
		net_rank_offset = max(0, net_rank_offset - 1); net_do(14)
	case 39:
		_ = net_submit("lobby", "lobby")
	case 32:
		if net_inputs[4].n >
		   0 { if net_submit(fmt.tprintf("chat\t%s", net_input_str(4)), "chat") { net_inputs[4] = {} } }
	}
}
online_frame :: proc() {
	net_tick()
	net_action = -1; net_click_cell = -1; net_field_hit = false; net_hover_edit = false
	focused := rl.IsWindowFocused()
	net_mouse_press =
		focused &&
		rl.IsMouseButtonPressed(.LEFT); net_mouse_release = focused && rl.IsMouseButtonReleased(.LEFT)
	if !focused { net_pressed = -1; net_cell_pressed = -1; net_drag = false; dialog_press = {} }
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
	}
	net_status(); rl.EndDrawing()
	if net_mouse_press && !net_field_hit { net_focus = -1; net_drag = false }
	if net_mouse_release { net_pressed = -1; net_drag = false; net_cell_pressed = -1; dialog_press = {} }
	if focused {
		net_edit_key()
		if rl.IsKeyPressed(
			.ESCAPE,
		) { if net_page == .Room { _ = net_submit("leave", "leave") } else { net_close() }; return }
		if rl.IsKeyPressed(.ENTER) &&
		   net_action <
			   0 { if net_page == .Login { net_action = 2 }; if net_page == .Room && net_focus == 4 { net_action = 32 }; if net_page == .Account { net_action = 29 } }
		if net_action >=
		   0 { net_do(net_action) } else if net_click_cell >= 0 { net_move(net_click_cell, net_click_kind) }
	}
	cursor := rl.MouseCursor.IBEAM if net_hover_edit else rl.MouseCursor.ARROW
	if cursor != last_cursor { rl.SetMouseCursor(cursor); last_cursor = cursor }
}
