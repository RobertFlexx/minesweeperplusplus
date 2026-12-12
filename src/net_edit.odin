package minesweeper

import rl "vendor:raylib"

Net_Input :: struct {
	data:                     [256]u8,
	n, caret, anchor, scroll: int,
}
// 0-2 sign-in, 3 room code, 4 chat, 5-7 passwords, 8 find player, 9 image path
net_inputs: [10]Net_Input
net_secret :: proc(i: int) -> bool { return (i == 2 && !net_show_password) || (i >= 5 && i <= 7) }
net_focus := -1
net_drag: bool
net_caret_at: f64
net_input_str :: proc(i: int) -> string { return string(net_inputs[i].data[:net_inputs[i].n]) }
net_input_set :: proc(i: int, s: string) {
	e := &net_inputs[i]; e^ = {}; e.n = min(len(s), len(e.data))
	for j in 0 ..< e.n { e.data[j] = s[j] }; e.caret = e.n; e.anchor = e.n
}
net_edit_move :: proc(e: ^Net_Input, pos: int, extend: bool) {
	e.caret = clamp(pos, 0, e.n); if !extend { e.anchor = e.caret }
	net_caret_at = rl.GetTime()
}
net_edit_insert :: proc(e: ^Net_Input, s: string) -> bool {
	lo, hi := min(e.caret, e.anchor), max(e.caret, e.anchor)
	if e.n - hi + lo + len(s) > len(e.data) { return false }
	for c in s { if c < 32 || c > 126 { return false } }
	data: [256]u8
	for i in 0 ..< lo { data[i] = e.data[i] }
	for i in 0 ..< len(s) { data[lo + i] = s[i] }
	for i in hi ..< e.n { data[lo + len(s) + i - hi] = e.data[i] }
	e.data = data; e.n += len(s) - (hi - lo); net_edit_move(e, lo + len(s), false); return true
}
net_edit_copy :: proc(e: ^Net_Input) {
	lo, hi := min(e.caret, e.anchor), max(e.caret, e.anchor); if lo == hi { return }
	buf: [257]u8
	for i in lo ..< hi { buf[i - lo] = e.data[i] }; rl.SetClipboardText(cstring(&buf[0]))
}
net_edit_key :: proc() {
	if rl.IsKeyPressed(.TAB) {
		if net_page ==
		   .Login { net_focus = (net_focus + 3 + (-1 if shift_down() else 1)) % 3; if net_focus < 0 { net_focus = 0 } } else if net_page == .Account { if net_focus < 5 || net_focus > 7 { net_focus = 7 if shift_down() else 5 } else { net_focus = 5 + (net_focus - 5 + 3 + (-1 if shift_down() else 1)) % 3 } } else if net_page == .Home { net_focus = 3 } else if net_page == .Room { net_focus = 4 } else if net_page == .Profile { net_focus = 8 } else if net_page == .Avatar { net_focus = 9 }
		if net_focus >= 0 { e := &net_inputs[net_focus]; e.anchor = 0; e.caret = e.n }
	}
	if net_focus < 0 {for rl.GetCharPressed() != 0 {  }
		return
	}
	e := &net_inputs[net_focus]; shift := shift_down()
	if command_down() {
		if rl.IsKeyPressed(.A) { e.anchor = 0; e.caret = e.n }
		if rl.IsKeyPressed(.C) && !net_secret(net_focus) { net_edit_copy(e) }
		if rl.IsKeyPressed(.X) && !net_secret(net_focus) { net_edit_copy(e); _ = net_edit_insert(e, "") }
		if rl.IsKeyPressed(
			.V,
		) { c := rl.GetClipboardText(); if c != nil { _ = net_edit_insert(e, string(c)) } }
	}
	if key_repeat(
		.LEFT,
	) { net_edit_move(e, min(e.caret, e.anchor) if !shift && e.caret != e.anchor else e.caret - 1, shift) }
	if key_repeat(
		.RIGHT,
	) { net_edit_move(e, max(e.caret, e.anchor) if !shift && e.caret != e.anchor else e.caret + 1, shift) }
	if key_repeat(.HOME) { net_edit_move(e, 0, shift) }
	if key_repeat(.END) { net_edit_move(e, e.n, shift) }
	if key_repeat(
		.BACKSPACE,
	) { if e.caret == e.anchor { e.anchor = max(0, e.caret - 1) }; _ = net_edit_insert(e, "") }
	if key_repeat(
		.DELETE,
	) { if e.caret == e.anchor { e.anchor = min(e.n, e.caret + 1) }; _ = net_edit_insert(e, "") }
	for {
		c := rl.GetCharPressed(); if c == 0 { break }
		if !command_down() && c >= 32 && c <= 126 { b := [1]u8{u8(c)}; _ = net_edit_insert(e, string(b[:])) }
	}
}
net_field :: proc(i: int, r: Rect) {
	e := &net_inputs[i]; mx, my := mouse(); active := net_focus == i
	slots := max(1, (r.w - 10) / 7)
	if net_mouse_press && inside(r, mx, my) {
		net_focus = i; active = true; net_drag = true; net_field_hit = true
		net_edit_move(e, e.scroll + max(0, (mx - r.x - 4 + 3) / 7), shift_down())
	}
	if active && net_drag && rl.IsMouseButtonDown(.LEFT) {
		net_edit_move(e, e.scroll + (mx - r.x - 4 + 3) / 7, true)
	}
	if active { e.scroll = clamp(e.scroll, e.caret - slots, e.caret) }
	e.scroll = clamp(e.scroll, 0, max(0, e.n - slots))
	bevel(r, true, 1); fill({r.x + 2, r.y + 2, r.w - 4, r.h - 4}, WHITE)
	lo, hi := min(e.caret, e.anchor), max(e.caret, e.anchor)
	for j in e.scroll ..< min(e.n, e.scroll + slots) {
		x := r.x + 4 + (j - e.scroll) * 7; chosen := active && j >= lo && j < hi
		if chosen { rect(x, r.y + 3, 7, r.h - 6, NAVY) }
		masked := net_secret(i)
		text("*" if masked else string(e.data[j:j + 1]), x, r.y + 5, WHITE if chosen else BLACK)
	}
	if active &&
	   lo == hi &&
	   int((rl.GetTime() - net_caret_at) * 2) % 2 ==
		   0 { rect(r.x + 4 + (e.caret - e.scroll) * 7, r.y + 3, 1, r.h - 6, BLACK) }
	if inside(r, mx, my) || (active && net_drag) { net_hover_edit = true }
}
