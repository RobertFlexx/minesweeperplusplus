package minesweeper
import "core:fmt"
import "profile"
import rl "vendor:raylib"

checkmark :: proc(x, y: int, c: rl.Color) {
	for j in 0 ..< 3 { rect(x + j, y + 4 + j, 2, 2, c) }
	for j in 0 ..< 6 { rect(x + 2 + j, y + 6 - j, 2, 2, c) }
}
archive_row :: proc(p: Rect, i: int) -> Rect { return {p.x + 8, p.y + 49 + i * 18, p.w - 16, 17} }
archive_prev :: proc(p: Rect) -> Rect { return {p.x + 8, p.y + 23, 20, 19} }
archive_next :: proc(p: Rect) -> Rect { return {p.x + p.w - 28, p.y + 23, 20, 19} }
archive_arrow :: proc(r: Rect, s: string, enabled: bool) {
	if enabled { button(r, s); return }
	bevel(r, false, 2); outline(r, DARK); center_text(s, r, SHADOW)
}
draw_archive :: proc(p: Rect) {
	archive_arrow(archive_prev(p), "<", archive_page < (profile.HISTORY - 1) / 7)
	archive_arrow(archive_next(p), ">", archive_page > 0)
	title := "Last 7 days"
	if archive_page >
	   0 { title = fmt.tprintf("%d-%d days ago", archive_page * 7, min(archive_page * 7 + 6, profile.HISTORY - 1)) }
	center_text(title, {p.x + 30, p.y + 23, p.w - 60, 19})
	mx, my := mouse()
	for i in 0 ..< 7 {
		offset := archive_page * 7 + i
		if offset >= profile.HISTORY || u32(offset) > archive_today { break }
		day := archive_today - u32(offset)
		d := profile.lookup(&player, day)
		r := archive_row(p, i)
		hover := inside(r, mx, my)
		fill(r, NAVY if hover else WHITE); outline(r, SHADOW)
		if button_down(r) { outline(r, DARK) }
		c := WHITE if hover else BLACK
		if d.complete { checkmark(r.x + 3, r.y + 3, WHITE if hover else GREEN) }
		text("Today" if offset == 0 else date_label(day), r.x + 16, r.y + 4, c, 9)
		label := "Play"
		if d.complete { label = fmt.tprintf("%.1fs", f64(d.best_ms) / 1000) } else if d.attempts > 0 { label = fmt.tprintf("%d tries", d.attempts) }
		text(label, r.x + r.w - text_width(label, 9) - 5, r.y + 4, c, 9)
	}
	text(
		fmt.tprintf("Daily streak: %d", profile.daily_streak(&player, archive_today)),
		p.x + 8,
		p.y + 179,
		BLACK,
		9,
	)
}
handle_archive :: proc(p: Rect, x, y: int) {
	if inside(
		archive_prev(p),
		x,
		y,
	) { archive_page = min(archive_page + 1, (profile.HISTORY - 1) / 7); return }
	if inside(archive_next(p), x, y) { archive_page = max(archive_page - 1, 0); return }
	for i in 0 ..< 7 {
		offset := archive_page * 7 + i
		if offset >= profile.HISTORY || u32(offset) > archive_today { break }
		if inside(archive_row(p, i), x, y) { open_daily(archive_today - u32(offset)); return }
	}
}
draw_statistics :: proc(p: Rect) {
	wins, losses: u64
	for r in player.records { wins += u64(r.wins); losses += u64(r.losses) }
	rate := 0.0
	if wins + losses > 0 { rate = 100 * f64(wins) / f64(wins + losses) }
	clears := 0
	for d in player.days { if d.complete { clears += 1 } }
	labels := [8]string {
		"Games finished",
		"Wins",
		"Losses",
		"Win rate",
		"Current streak",
		"Best streak",
		"Daily clears saved",
		"Daily streak",
	}
	values := [8]string {
		fmt.tprintf("%d", wins + losses),
		fmt.tprintf("%d", wins),
		fmt.tprintf("%d", losses),
		fmt.tprintf("%.1f%%", rate),
		fmt.tprintf("%d", player.streak),
		fmt.tprintf("%d", player.best_streak),
		fmt.tprintf("%d", clears),
		fmt.tprintf("%d", profile.daily_streak(&player, today_utc())),
	}
	for label, i in labels {
		y := p.y + 26 + i * 19
		text(label, p.x + 9, y)
		text(values[i], p.x + p.w - 9 - text_width(values[i]), y)
		rect(p.x + 8, y + 14, p.w - 16, 1, SHADOW)
	}
}
draw_pause :: proc() {
	r := Rect{board_x - 3, BOARD_Y - 3, board.w * TILE + 6, board.h * TILE + 6}
	bevel(r, true, 3)
	for y in 0 ..< board.h { for x in 0 ..< board.w { bevel({board_x + x * TILE, BOARD_Y + y * TILE, TILE, TILE}, false, 2) } }
	p := Rect{window_w / 2 - 62, BOARD_Y + board.h * TILE / 2 - 19, 124, 38}
	bevel(p, false, 2); outline(p, DARK)
	center_text(
		"Paused",
		{p.x, p.y + 4, p.w, 14},
	); center_text("P or face to resume", {p.x, p.y + 19, p.w, 14})
}
