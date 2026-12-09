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
	new_game()
}
set_mode :: proc(m: field.Mode) {
	mode = m
	if m == .Daily { difficulty = .Intermediate; base_w, base_h, base_mines = field.preset(difficulty) }
	new_game()
}
