package minesweeper

import rl "vendor:raylib"
import "core:fmt"
import "field"
import "profile"

status_line :: proc() -> string {
	if save_failed { return "Profile read/write failed." }
	if rl.GetTime() < notice_until && len(notice) > 0 { return notice }
	if paused { return "Paused | P or face to resume" }
	if mode == .Daily {
		if profile.completed(
			&player,
			daily_day,
		) { return fmt.tprintf("Daily completed | %s", date_label(daily_day)) }
		if board.phase == .Won { return "Daily clear (unranked)" }
		if board.phase == .Lost { return "Daily failed | face to retry" }
		if !board.placed { return "Daily: start at the marked square." }
		return fmt.tprintf("Daily | %s", date_label(daily_day))
	}
	if board.phase == .Won {
		if last_bbbv > 0 && board.elapsed > 0 && mode != .Practice {
			return fmt.tprintf(
				"Cleared in %.2fs | 3BV %d | %.2f 3BV/s",
				board.elapsed,
				last_bbbv,
				f64(last_bbbv) / board.elapsed,
			)
		}
		return "Board cleared."
	}
	if board.phase ==
	   .Lost { return "Time expired!" if mode == .Blitz && board.exploded < 0 else "Game over." }
	if mode == .Three_Lives { return fmt.tprintf("Three Lives  |  %d remaining", 3 - board.hits) }
	if mode == .Practice { return "Practice | H: hint, U: undo" }
	if replaying { return "Replay: open marked square." if !board.placed && replay_first >= 0 else "Replay  |  unranked" }
	if mode == .Blitz { return "Blitz  |  beat the clock" }
	return MODE_ITEMS[int(mode)]
}
draw :: proc() {
	rl.BeginDrawing(); defer rl.EndDrawing()
	rl.ClearBackground(GRAY)
	bevel({0, 20, window_w, window_h - 20}, false, 2)
	bevel({board_x - 3, 25, board.w * TILE + 6, 36}, true, 2)
	led(board_x + 4, 29, board.mines - board.flags)
	t := int(board.elapsed)
	if mode == .Blitz { t = max(0, field.blitz_limit(&board) - t) }
	if mode == .Practice { t = 0 }
	led(board_x + board.w * TILE - 47, 29, t)
	face(press_cell >= 0 && rl.IsMouseButtonDown(.LEFT))
	if paused { draw_pause() } else { draw_board() }
	r := Rect{3, window_h - 19, window_w - 6, 16}; bevel(r, true, 1)
	done := profile.completed(&player, today_utc())
	if mode == .Daily { done = profile.completed(&player, daily_day) }
	avail := r.w - 8
	if done { avail -= 13; if mode != .Daily { avail -= text_width("Daily", 9) + 5 } }
	status := fit_text(status_line(), avail, 9)
	text(status, r.x + 4, r.y + 3, BLACK, 9)
	if done {
		if mode != .Daily { text("Daily", r.x + r.w - 17 - text_width("Daily", 9), r.y + 3, GREEN, 9) }
		checkmark(r.x + r.w - 13, r.y + 3, GREEN)
	}
	draw_menu_bar(); draw_menu(); draw_dialog()
	if secret_pixel && board.placed && !paused && menu == .None && dialog == .None {
		x, y := mouse(); i := cell_at(x, y)
		if i >= 0 && !board.cells[i].open { rect(0, 0, 1, 1, BLACK if board.cells[i].mine else WHITE) }
	}
}
