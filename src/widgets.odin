package minesweeper

import rl "vendor:raylib"
import "core:fmt"

rect :: proc(x, y, w, h: int, color: rl.Color) {
	if w <= 0 || h <= 0 { return }
	rl.DrawRectangle(i32(x * scale), i32(y * scale), i32(w * scale), i32(h * scale), color)
}
fill :: proc(r: Rect, color: rl.Color) { rect(r.x, r.y, r.w, r.h, color) }
inside :: proc(r: Rect, x, y: int) -> bool { return x >= r.x && y >= r.y && x < r.x + r.w && y < r.y + r.h }
mouse :: proc() -> (x, y: int) { return int(rl.GetMouseX()) / scale, int(rl.GetMouseY()) / scale }
outline :: proc(r: Rect, c: rl.Color) {
	rect(r.x, r.y, r.w, 1, c); rect(r.x, r.y + r.h - 1, r.w, 1, c)
	rect(r.x, r.y, 1, r.h, c); rect(r.x + r.w - 1, r.y, 1, r.h, c)
}
bevel :: proc(r: Rect, sunken: bool, depth: int = 2) {
	fill(r, GRAY)
	top, bottom := WHITE, SHADOW
	if sunken { top, bottom = SHADOW, WHITE }
	for i in 0 ..< depth {
		rect(r.x + i, r.y + i, r.w - i * 2, 1, top)
		rect(r.x + i, r.y + i, 1, r.h - i * 2, top)
		rect(r.x + i, r.y + r.h - 1 - i, r.w - i * 2, 1, bottom)
		rect(r.x + r.w - 1 - i, r.y + i, 1, r.h - i * 2, bottom)
	}
}
text :: proc(s: string, x, y: int, c: rl.Color = BLACK, size: int = 10) {
	buf: [256]u8
	n := min(len(s), len(buf) - 1)
	for i in 0 ..< n { buf[i] = s[i] }
	rl.DrawText(cstring(&buf[0]), i32(x * scale), i32(y * scale), i32(size * scale), c)
}
text_width :: proc(s: string, size: int = 10) -> int {
	buf: [256]u8
	n := min(len(s), len(buf) - 1)
	for i in 0 ..< n { buf[i] = s[i] }
	return (int(rl.MeasureText(cstring(&buf[0]), i32(size * scale))) + scale - 1) / scale
}
center_text :: proc(s: string, r: Rect, c: rl.Color = BLACK) {
	text(s, r.x + (r.w - text_width(s)) / 2, r.y + (r.h - 10) / 2, c)
}
button_down :: proc(r: Rect) -> bool {
	x, y := mouse()
	return rl.IsMouseButtonDown(.LEFT) && inside(r, x, y) && dialog_press == r
}
button :: proc(r: Rect, s: string) {
	down := button_down(r)
	bevel(r, down, 2); outline(r, DARK)
	label := r
	if down { label.x += 1; label.y += 1 }
	center_text(s, label)
}

fit_text :: proc(s: string, width: int, size: int = 10) -> string {
	if text_width(s, size) <= width { return s }
	dots := text_width("...", size)
	if dots > width { return "" }
	// Width grows with length, so binary search for the longest prefix that
	// fits beside the dots. Labels are redrawn every frame.
	lo, hi := 0, len(s)
	for hi - lo > 1 {
		mid := (lo + hi) / 2
		if text_width(s[:mid], size) + dots + 1 <= width { lo = mid } else { hi = mid }
	}
	if lo == 0 { return "..." }
	return fmt.tprintf("%s...", s[:lo])
}
