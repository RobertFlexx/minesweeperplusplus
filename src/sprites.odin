package minesweeper

import rl "vendor:raylib"

DIGITS := [10][7]u8 {
	{14, 17, 19, 21, 25, 17, 14},
	{4, 12, 4, 4, 4, 4, 14},
	{14, 17, 1, 2, 4, 8, 31},
	{30, 1, 1, 14, 1, 1, 30},
	{2, 6, 10, 18, 31, 2, 2},
	{31, 16, 16, 30, 1, 1, 30},
	{14, 16, 16, 30, 17, 17, 14},
	{31, 1, 2, 4, 8, 8, 8},
	{14, 17, 17, 14, 17, 17, 14},
	{14, 17, 17, 15, 1, 1, 14},
}
CLUE_COLORS := [9]rl.Color {
	BLACK,
	{0, 0, 255, 255},
	{0, 128, 0, 255},
	RED,
	NAVY,
	{128, 0, 0, 255},
	{0, 128, 128, 255},
	BLACK,
	SHADOW,
}
clue :: proc(n: int, x, y: int) {
	if n < 1 || n > 8 { return }
	c := CLUE_COLORS[n]
	for row in 0 ..< 7 {
		for col in 0 ..< 5 {
			if DIGITS[n][row] & (u8(1) << u8(4 - col)) != 0 {
				rect(x + 3 + col * 2, y + 1 + row * 2, 2, 2, c)
			}
		}
	}
}
flag :: proc(x, y: int) {
	rect(x + 7, y + 3, 1, 9, BLACK)
	rect(x + 5, y + 11, 5, 1, BLACK); rect(x + 3, y + 12, 9, 1, BLACK)
	rect(x + 6, y + 3, 2, 1, RED); rect(x + 4, y + 4, 4, 1, RED)
	rect(x + 2, y + 5, 6, 2, RED); rect(x + 4, y + 7, 4, 1, RED); rect(x + 6, y + 8, 2, 1, RED)
}
question :: proc(x, y: int) {
	rows := [7]u8{14, 17, 1, 6, 4, 0, 4}
	for row in 0 ..< 7 {for col in 0 ..< 5 {
			if rows[row] & (u8(1) << u8(4 - col)) != 0 { rect(x + 5 + col, y + 3 + row, 1, 1, BLACK) }
		}}
}
mine :: proc(x, y: int) {
	rect(x + 7, y + 2, 2, 12, BLACK); rect(x + 2, y + 7, 12, 2, BLACK)
	rect(x + 4, y + 4, 2, 2, BLACK); rect(x + 10, y + 4, 2, 2, BLACK)
	rect(x + 4, y + 10, 2, 2, BLACK); rect(x + 10, y + 10, 2, 2, BLACK)
	rect(x + 5, y + 4, 6, 8, BLACK); rect(x + 4, y + 5, 8, 6, BLACK)
	rect(x + 6, y + 5, 2, 2, WHITE)
}
wrong_flag :: proc(x, y: int) {
	mine(x, y)
	for i in 0 ..< 12 { rect(x + 2 + i, y + 2 + i, 1, 1, RED); rect(x + 13 - i, y + 2 + i, 1, 1, RED) }
}

SEGMENTS := [10]u8{0x3f, 0x06, 0x5b, 0x4f, 0x66, 0x6d, 0x7d, 0x07, 0x7f, 0x6f}
segment :: proc(x, y, which: int, c: rl.Color) {
	switch which {
	case 0:
		rect(x + 2, y, 7, 1, c); rect(x + 1, y + 1, 9, 1, c); rect(x + 2, y + 2, 7, 1, c)
	case 1:
		rect(x + 9, y + 3, 2, 7, c); rect(x + 8, y + 4, 1, 5, c)
	case 2:
		rect(x + 9, y + 12, 2, 7, c); rect(x + 8, y + 13, 1, 5, c)
	case 3:
		rect(x + 2, y + 20, 7, 1, c); rect(x + 1, y + 21, 9, 1, c); rect(x + 2, y + 22, 7, 1, c)
	case 4:
		rect(x, y + 12, 2, 7, c); rect(x + 2, y + 13, 1, 5, c)
	case 5:
		rect(x, y + 3, 2, 7, c); rect(x + 2, y + 4, 1, 5, c)
	case 6:
		rect(x + 2, y + 10, 7, 1, c); rect(x + 1, y + 11, 9, 1, c)
	}
}
led_digit :: proc(x, y: int, n: int) {
	mask: u8 = 0x40
	if n >= 0 { mask = SEGMENTS[n] }
	for i in 0 ..< 7 {
		c := rl.Color{64, 0, 0, 255}
		if mask & (u8(1) << u8(i)) != 0 { c = RED }
		if secret_theme && mask & (u8(1) << u8(i)) != 0 { c = rl.Color{0, 255, 80, 255} }
		segment(x, y, i, c)
	}
}
led :: proc(x, y, value: int) {
	bevel({x, y, 43, 29}, true, 1)
	rect(x + 2, y + 2, 39, 25, BLACK)
	v := clamp(value, -99, 999)
	if v < 0 { led_digit(x + 3, y + 3, -1); v = -v } else { led_digit(x + 3, y + 3, v / 100) }
	led_digit(x + 16, y + 3, (v / 10) % 10); led_digit(x + 29, y + 3, v % 10)
}
face_rect :: proc() -> Rect { return {window_w / 2 - 14, 29, 28, 28} }
face :: proc(surprised: bool) {
	r := face_rect()
	mx, my := mouse()
	down := face_down && inside(r, mx, my) && rl.IsMouseButtonDown(.LEFT)
	bevel(r, down, 2); outline(r, DARK)
	x, y := r.x + 4, r.y + 4
	if down { x += 1; y += 1 }
	spans := [20]int{8, 12, 14, 16, 16, 18, 18, 20, 20, 20, 20, 20, 20, 18, 18, 16, 16, 14, 12, 8}
	for row in 0 ..< 20 {
		w := spans[row]; start := (20 - w) / 2
		rect(x + start, y + row, w, 1, BLACK)
		if row > 0 && row < 19 {
			inner := min(w - 2, min(spans[row - 1], spans[row + 1]))
			rect(x + (20 - inner) / 2, y + row, inner, 1, YELLOW)
		}
	}
	switch board.phase {
	case .Lost:
		for i in 0 ..< 4 {
			rect(x + 4 + i, y + 5 + i, 1, 1, BLACK); rect(x + 7 - i, y + 5 + i, 1, 1, BLACK)
			rect(x + 12 + i, y + 5 + i, 1, 1, BLACK); rect(x + 15 - i, y + 5 + i, 1, 1, BLACK)
		}
		rect(x + 7, y + 12, 6, 1, BLACK); rect(x + 6, y + 13, 1, 2, BLACK); rect(x + 13, y + 13, 1, 2, BLACK)
	case .Won:
		rect(x + 3, y + 5, 6, 4, BLACK); rect(x + 11, y + 5, 6, 4, BLACK); rect(x + 8, y + 5, 4, 1, BLACK)
		rect(x + 4, y + 5, 2, 1, WHITE); rect(x + 12, y + 5, 2, 1, WHITE)
		rect(x + 6, y + 13, 8, 1, BLACK); rect(x + 5, y + 11, 1, 2, BLACK); rect(x + 14, y + 11, 1, 2, BLACK)
	case .Ready, .Playing:
		rect(x + 6, y + 5, 2, 3, BLACK); rect(x + 12, y + 5, 2, 3, BLACK)
		if surprised {
			rect(x + 8, y + 11, 4, 5, BLACK); rect(x + 9, y + 12, 2, 3, YELLOW)
		} else {
			rect(x + 5, y + 11, 1, 2, BLACK); rect(x + 6, y + 13, 2, 1, BLACK)
			rect(
				x + 8,
				y + 14,
				4,
				1,
				BLACK,
			); rect(x + 12, y + 13, 2, 1, BLACK); rect(x + 14, y + 11, 1, 2, BLACK)
		}
	}
}
