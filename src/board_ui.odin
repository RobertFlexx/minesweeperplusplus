package minesweeper

import rl "vendor:raylib"
import "field"

cell_at :: proc(x, y: int) -> int {
	if !inside({board_x, BOARD_Y, board.w * TILE, board.h * TILE}, x, y) { return -1 }
	return (y - BOARD_Y) / TILE * board.w + (x - board_x) / TILE
}
cell_rect :: proc(i: int) -> Rect {
	return {board_x + (i % board.w) * TILE, BOARD_Y + (i / board.w) * TILE, TILE, TILE}
}
// Each accepted click gets its own short, expanding pixel outline.
CLICK_DURATION :: 0.16
click_until: [field.CAP]f64

animate_click :: proc(i: int) {
	click_until[i] = rl.GetTime() + CLICK_DURATION
}

draw_click :: proc(r: Rect, i: int, now: f64) {
	if now >= click_until[i] { return }
	left := min(1.0, (click_until[i] - now) / CLICK_DURATION)
	inset := 1 + int(5.0 * left * left)
	side := TILE - 2 * inset
	outline({r.x + inset, r.y + inset, side, side}, rl.Color{255, 255, 255, u8(220 * left)})
}
draw_board :: proc() {
	bevel({board_x - 3, BOARD_Y - 3, board.w * TILE + 6, board.h * TILE + 6}, true, 3)
	mx, my := mouse(); hover := cell_at(mx, my)
	pressing :=
		(board.phase == .Ready || board.phase == .Playing) &&
		press_cell >= 0 &&
		rl.IsMouseButtonDown(.LEFT) &&
		menu == .None &&
		dialog == .None
	held: [field.CAP]bool
	if pressing && hover >= 0 {
		if chord_pending {
			ns := field.neighbors(&board, hover)
			for j in 0 ..< ns.n { held[ns.ids[j]] = true }
		} else {
			held[hover] = true
		}
	}
	now := rl.GetTime()
	for i in 0 ..< board.w * board.h {
		r := cell_rect(i); c := board.cells[i]
		revealed := c.open || (board.phase == .Lost && c.mine && c.mark != .Flag)
		pressed := held[i] && c.mark != .Flag
		if revealed || pressed {
			fill(r, GRAY); rect(r.x, r.y, 16, 1, SHADOW); rect(r.x, r.y, 1, 16, SHADOW)
			if revealed {
				if c.mine {
					if i == board.exploded { fill(r, RED) }
					mine(r.x, r.y)
				} else { clue(int(c.count), r.x, r.y) }
			}
		} else {
			bevel(r, false, 2)
			if c.hit { fill({r.x + 2, r.y + 2, 12, 12}, rl.Color{255, 180, 100, 255}); mine(r.x, r.y) } else if board.phase == .Lost && c.mark == .Flag && !c.mine { wrong_flag(r.x, r.y) } else if c.mark == .Flag { flag(r.x, r.y) } else if c.mark == .Question { question(r.x, r.y) }
		}
		draw_click(r, i, now)
		if !board.placed &&
		   ((board.mode == .Daily && i == (board.h / 2) * board.w + board.w / 2) ||
				   (replaying && replay_first == i)) {
			outline({r.x + 3, r.y + 3, 10, 10}, NAVY)
			rect(r.x + 7, r.y + 5, 2, 6, NAVY); rect(r.x + 5, r.y + 7, 6, 2, NAVY)
		}
		if keyboard_focus && i == focus {
			for k in 2 ..< 14 {
				if k % 2 ==
				   0 { rect(r.x + k, r.y + 2, 1, 1, BLACK); rect(r.x + k, r.y + 13, 1, 1, BLACK); rect(r.x + 2, r.y + k, 1, 1, BLACK); rect(r.x + 13, r.y + k, 1, 1, BLACK) }
			}
		}
	}
}
