package minesweeper

import rl "vendor:raylib"
import "field"
import "core:time"

say :: proc(s: string) { notice = s; notice_until = rl.GetTime() + 4 }
resize :: proc() {
	window_w = max(208, board.w * TILE + 20)
	window_h = BOARD_Y + board.h * TILE + 25
	board_x = (window_w - board.w * TILE) / 2
	monitor := rl.GetCurrentMonitor()
	mw, mh := int(rl.GetMonitorWidth(monitor)), int(rl.GetMonitorHeight(monitor))
	fit := max(1, min((mw - 40) / window_w, (mh - 100) / window_h))
	scale = clamp(preferred_scale, 1, fit)
	rl.SetWindowSize(i32(window_w * scale), i32(window_h * scale))
	keep_on_screen()
}
// keep_on_screen moves the window back onto its monitor when a resize grew it
// past an edge, such as switching to a larger board.
keep_on_screen :: proc() {
	mon := rl.GetCurrentMonitor()
	mp := rl.GetMonitorPosition(mon)
	mx, my := int(mp.x), int(mp.y)
	mw, mh := int(rl.GetMonitorWidth(mon)), int(rl.GetMonitorHeight(mon))
	w, h := window_w * scale, window_h * scale
	p := rl.GetWindowPosition()
	x, y := int(p.x), int(p.y)
	// Leave room for a title bar above and a taskbar below.
	nx := clamp(x, mx, mx + max(0, mw - w))
	ny := clamp(y, my + min(30, max(0, mh - h)), my + max(0, mh - h - 50))
	if nx != x || ny != y { rl.SetWindowPosition(i32(nx), i32(ny)) }
}
new_game :: proc(retry: bool = false, keep_day: bool = false) {
	if mode == .Daily && !retry && !keep_day { daily_day = today_utc() }
	seed_counter += 1
	seed := u64(time.time_to_unix_nano(time.now())) ~ (seed_counter * 0x9e3779b97f4a7c15)
	if mode == .Daily { seed = field.daily_seed(daily_day) }
	if retry {
		seed = last_seed
		if board.placed { last_first = board.first; seed = board.seed }
		replay_first = last_first
	} else { last_first = -1; replay_first = -1 }
	last_seed = seed
	m := base_mines
	if mode == .Minefield { m = max(m, (base_w * base_h * 35 + 99) / 100) }
	field.reset(&board, base_w, base_h, m, mode, difficulty, seed, questions)
	replaying =
		retry; recorded = false; paused = false; undo_count = 0; menu = .None; close_dialog(); notice = ""; press_cell = -1; chord_pending = false; face_down = false
	focus = (board.h / 2) * board.w + board.w / 2; keyboard_focus = false
	last_frame = rl.GetTime()
	resize()
}
set_difficulty :: proc(d: field.Difficulty) {
	if mode == .Daily { mode = .Classic }
	difficulty = d; base_w, base_h, base_mines = field.preset(d)
	new_game(); remember_board()
}
set_mode :: proc(m: field.Mode) {
	mode = m
	if m == .Daily { difficulty = .Intermediate; base_w, base_h, base_mines = field.preset(difficulty) }
	new_game(); remember_board()
}
// remember_board saves the mode and board size to reopen at the next launch.
remember_board :: proc() {
	cw, ch, cm := player.custom_w, player.custom_h, player.custom_mines
	if difficulty == .Custom { cw, ch, cm = base_w, base_h, base_mines }
	if player.last_mode == int(mode) &&
	   player.last_difficulty == int(difficulty) &&
	   player.custom_w == cw &&
	   player.custom_h == ch &&
	   player.custom_mines == cm { return }
	player.last_mode = int(mode); player.last_difficulty = int(difficulty)
	player.custom_w, player.custom_h, player.custom_mines = cw, ch, cm
	save()
}
// restore_board reopens the mode and board size from the last session.
restore_board :: proc() {
	if player.last_mode >= 0 && player.last_mode < len(field.Mode) { mode = field.Mode(player.last_mode) }
	d := field.Difficulty(clamp(player.last_difficulty, 0, 3))
	if d != .Custom {
		difficulty = d; base_w, base_h, base_mines = field.preset(d)
	} else if player.custom_mines > 0 {
		w, h := clamp(player.custom_w, 9, field.MAX_W), clamp(player.custom_h, 9, field.MAX_H)
		difficulty = .Custom; base_w, base_h, base_mines = w, h, clamp(player.custom_mines, 1, w * h - 9)
	}
	if mode == .Daily { difficulty = .Intermediate; base_w, base_h, base_mines = field.preset(difficulty) }
}
