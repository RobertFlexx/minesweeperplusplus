package minesweeper

import "core:fmt"
import "core:time"
import "field"

today_utc :: proc() -> u32 { return u32(max(0, time.time_to_unix(time.now()) / 86400)) }
date_label :: proc(day: u32) -> string {
	y, m, d := time.date(time.unix(i64(day) * 86400, 0))
	return fmt.tprintf("%04d-%02d-%02d", y, int(m), d)
}
open_daily :: proc(day: u32) {
	mode = .Daily; difficulty = .Intermediate
	base_w, base_h, base_mines = field.preset(difficulty)
	daily_day = day
	new_game(false, true); remember_board()
}
open_archive :: proc() {archive_today = today_utc(); archive_page = 0; dialog = .Daily_Archive; menu = .None
	press_cell = -1
	face_down = false
	chord_pending = false}
