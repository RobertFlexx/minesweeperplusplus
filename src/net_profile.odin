package minesweeper

import rl "vendor:raylib"
import "core:fmt"
import "core:strings"
import "avatar"

Net_Match :: struct {
	label, result, delta: Net_Text,
}
Net_Profile :: struct {
	name, joined, status:                Net_Text,
	elo, peak, rated:                    int,
	// record[0] is ranked, record[1] casual; each is wins, losses.
	record:                              [2][2]int,
	where_room, where_mode, where_phase: Net_Text,
	best:                                [3]int,
	matches:                             [8]Net_Match,
	match_n, total, page, category:      int,
}
net_prof: Net_Profile
// page to return to
net_prof_back := Net_Page.Home
// Avatar editor state.
net_edit_pixels, net_edit_sent: avatar.Pixels
net_edit_color: u8 = 0
net_edit_mirror, net_edit_default: bool
net_edit_undo: [16]avatar.Pixels
net_edit_undo_n: int

PROFILE_CATEGORIES := [2]string{"ranked", "casual"}

net_open_profile :: proc(name: string, category := 0, page := 0) {
	clean := strings.to_lower(strings.trim_space(name), context.temp_allocator)
	if len(clean) < 3 || len(clean) > 20 { net_set(&net_message, "Enter a player name."); return }
	if !net_profiles { net_set(&net_message, "This server has no player profiles yet."); return }
	if net_page != .Profile && net_page != .Avatar { net_prof_back = net_page }
	_ = net_request(fmt.tprintf("profile\t%s\t%s\t%d", clean, PROFILE_CATEGORIES[category], page), "profile")
}
net_profile_close :: proc() {
	back := net_prof_back
	if back == .Room && !net_in_room() { back = .Home }
	if back == .Profile || back == .Avatar || back == .Login { back = .Home }
	net_page = back; net_focus = -1; net_layout()
	if back == .Home { _ = net_request("rooms", "rooms") }
}
ordinal :: proc(n: int) -> string {
	switch n {
	case 1:
		return "1st"
	case 2:
		return "2nd"
	case 3:
		return "3rd"
	}
	return fmt.tprintf("%dth", n)
}
// Build a complete page before replacing the visible one. The history line
// identifies the returned category, including when it contains no matches.
net_parse_profile :: proc(s: string) -> bool {
	pr: Net_Profile
	pr.category = -1
	picture: string
	lines := s
	for line in strings.split_lines_iterator(&lines) {
		parts: [10]string
		n := net_parts(line, parts[:])
		if n == 0 { return false }
		p := parts[:n]
		switch p[0] {
		case "profile":
			if n != 7 || pr.name.n != 0 { return false }
			net_set(&pr.name, p[1]); net_set(&pr.joined, p[5]); net_set(&pr.status, p[6])
			pr.elo, _ = net_int(p[2]); pr.peak, _ = net_int(p[3]); pr.rated, _ = net_int(p[4])
		case "record":
			if n != 4 { return false }
			i := 0 if p[1] == "ranked" else 1
			pr.record[i][0], _ = net_int(p[2]); pr.record[i][1], _ = net_int(p[3])
		case "where":
			if n != 4 { return false }
			net_set(&pr.where_room, p[1]); net_set(&pr.where_mode, p[2]); net_set(&pr.where_phase, p[3])
		case "best":
			if n != 3 { return false }
			d, ok := net_int(p[1]); ms, ok2 := net_int(p[2])
			if ok && ok2 && d < len(pr.best) { pr.best[d] = ms }
		case "avatar":
			if n == 3 && p[1] == net_str(&pr.name) { picture = p[2] }
		case "match":
			if n != 9 || pr.match_n == len(pr.matches) { return false }
			d, _ := net_int(
				p[3],
			); place, _ := net_int(p[4]); count, _ := net_int(p[5]); ms, _ := net_int(p[7])
			m := &pr.matches[pr.match_n]; pr.match_n += 1
			date := p[1][5:] if len(p[1]) == 10 else p[1]
			placed := fmt.tprintf("%s of %d", ordinal(place), count) if count > 1 else "solo"
			net_set(
				&m.label,
				fmt.tprintf(
					"%s  %s %c  %s  %d.%ds",
					date,
					net_mode_label(p[2]),
					net_diffs[clamp(d, 0, 2)][0],
					placed,
					ms / 1000,
					(ms % 1000) / 100,
				),
			)
			net_set(&m.result, p[6]); net_set(&m.delta, p[8] if p[8] != "-" else "")
		case "history":
			if n != 4 || pr.category != -1 { return false }
			for category, i in PROFILE_CATEGORIES {
				if p[1] == category { pr.category = i }
			}
			page, ok := net_int(p[2]); total, ok2 := net_int(p[3])
			if !ok || !ok2 || page > max(0, total - 1) / len(pr.matches) { return false }
			pr.page, pr.total = page, total
		}
	}
	expected := min(len(pr.matches), pr.total - pr.page * len(pr.matches))
	if pr.name.n == 0 || pr.category < 0 || pr.match_n != expected { return false }
	net_prof = pr
	if len(picture) > 0 { net_avatar_set(net_str(&pr.name), picture) }
	if net_page != .Profile { net_page = .Profile; net_focus = -1; net_layout() }
	net_set(&net_message, "")
	return true
}
win_rate :: proc(w, l: int) -> string {
	if w + l == 0 { return "no games" }
	return fmt.tprintf("%d-%d, %d%% won", w, l, w * 100 / (w + l))
}
net_profile_ui :: proc() {
	pr := &net_prof
	name := net_str(&pr.name)
	own := name == net_str(&net_name)
	net_title(fmt.tprintf("Profile - %s", name))
	idle := net_idle()
	bevel({10, 26, 52, 52}, true, 2); draw_avatar(name, 12, 28, 48)
	text(fit_text(name, 170), 70, 28)
	status := net_str(&pr.status)
	text(fit_text(status, 170, 9), 70, 43, GREEN if status != "Offline" else SHADOW, 9)
	joined := net_str(&pr.joined)
	text(fmt.tprintf("Joined %s", joined) if joined != "-" else "Joined before profiles", 70, 56, SHADOW, 9)
	elo := fmt.tprintf("%d", pr.elo)
	text("Elo", 350 - text_width("Elo", 9), 26, SHADOW, 9)
	text(elo, 350 - text_width(elo, 20), 37, NAVY, 20)
	peak := fmt.tprintf("Peak %d", pr.peak) if pr.rated > 0 else "Unrated"
	text(peak, 350 - text_width(peak, 9), 61, SHADOW, 9)
	text(fmt.tprintf("Ranked: %s", win_rate(pr.record[0][0], pr.record[0][1])), 10, 84, BLACK, 9)
	text(fmt.tprintf("Casual: %s", win_rate(pr.record[1][0], pr.record[1][1])), 190, 84, BLACK, 9)
	bests := "Ranked solo best: none yet"
	if pr.best != {} {
		sb := strings.builder_make(context.temp_allocator)
		strings.write_string(&sb, "Ranked solo best:")
		for ms, d in pr.best { if ms > 0 { fmt.sbprintf(&sb, "  %c %d.%02ds", net_diffs[d][0], ms / 1000, (ms % 1000) / 10) } }
		bests = strings.to_string(sb)
	}
	text(fit_text(bests, 340, 9), 10, 97, SHADOW, 9)
	for i in 0 ..< len(PROFILE_CATEGORIES) {
		r := Rect{10 + i * 74, 111, 70, 19}
		label := "Ranked" if i == 0 else "Casual"
		if pr.category == i {
			bevel(r, true, 2); outline(r, DARK); center_text(label, r)
		} else {
			net_button(51 + i, r, label, idle)
		}
	}
	pages := max(1, (pr.total + len(pr.matches) - 1) / len(pr.matches))
	net_button(53, {232, 111, 22, 19}, "<", idle && pr.page > 0)
	center_text(fmt.tprintf("%d/%d", pr.page + 1, pages), {256, 111, 66, 19})
	net_button(54, {326, 111, 24, 19}, ">", idle && pr.page + 1 < pages)
	bevel({10, 134, 340, 124}, true, 1); fill({12, 136, 336, 120}, WHITE)
	for i in 0 ..< pr.match_n {
		m := &pr.matches[i]
		y := 139 + i * 15
		result := net_str(&m.result)
		color := GREEN if result == "Won" else (RED if result == "Lost" else SHADOW)
		text(fit_text(net_str(&m.label), 230, 9), 16, y, BLACK, 9)
		text(result, 252, y, color, 9)
		delta := net_str(&m.delta)
		if len(delta) >
		   0 { text(delta, 344 - text_width(delta, 9), y, GREEN if delta[0] == '+' else RED, 9) }
	}
	if pr.match_n ==
	   0 { text(fmt.tprintf("No %s matches yet.", PROFILE_CATEGORIES[pr.category]), 16, 139, SHADOW, 9) }
	if own {
		net_button(55, {10, 264, 110, 22}, "Edit avatar", idle)
		net_button(56, {126, 264, 110, 22}, "Account", idle)
	} else {
		room := net_str(&pr.where_room)
		if len(room) > 0 && !net_in_room() {
			net_button(
				57,
				{10, 264, 110, 22},
				"Join" if net_str(&pr.where_phase) == "lobby" else "Watch",
				idle,
			)
		}
		if net_in_room() &&
		   net_str(&net_role) == "host" &&
		   net_str(&net_phase) == "lobby" &&
		   net_player(name) != nil {
			net_button(58, {126, 264, 110, 22}, "Remove", idle)
		}
	}
	net_button(50, {250, 264, 100, 22}, "Back", idle)
	text("Find", 10, 298)
	net_field(8, {40, 292, 220, 22})
	net_button(59, {266, 292, 84, 22}, "View", idle)
}

EDIT_X :: 12
EDIT_Y :: 28
EDIT_CELL :: 6

net_open_editor :: proc() {
	e := avatar_entry(net_str(&net_name))
	net_edit_pixels = e.pixels; net_edit_undo_n = 0
	net_page = .Avatar; net_focus = -1; net_layout()
	net_set(&net_message, "Draw, or import a picture of your own.")
}
// edit_checkpoint saves the picture before a change, for Undo.
edit_checkpoint :: proc() {
	if net_edit_undo_n == len(net_edit_undo) {
		for i in 1 ..< len(net_edit_undo) { net_edit_undo[i - 1] = net_edit_undo[i] }
		net_edit_undo_n -= 1
	}
	net_edit_undo[net_edit_undo_n] = net_edit_pixels; net_edit_undo_n += 1
}
edit_undo :: proc() {
	if net_edit_undo_n == 0 { return }
	net_edit_undo_n -= 1; net_edit_pixels = net_edit_undo[net_edit_undo_n]
}
edit_fill :: proc(p: ^avatar.Pixels, at: int, color: u8) {
	from := p[at]
	if from == color { return }
	stack: [avatar.PIXELS]int
	stack[0] = at; n := 1; p[at] = color
	for n > 0 {
		n -= 1; i := stack[n]
		x, y := i % avatar.SIZE, i / avatar.SIZE
		for d in ([4][2]int{{1, 0}, {-1, 0}, {0, 1}, {0, -1}}) {
			xx, yy := x + d[0], y + d[1]
			if xx < 0 || yy < 0 || xx >= avatar.SIZE || yy >= avatar.SIZE { continue }
			j := yy * avatar.SIZE + xx
			if p[j] == from { p[j] = color; stack[n] = j; n += 1 }
		}
	}
}
net_editor_paint :: proc() {
	mx, my := mouse()
	if !inside({EDIT_X, EDIT_Y, avatar.SIZE * EDIT_CELL, avatar.SIZE * EDIT_CELL}, mx, my) { return }
	left, right := rl.IsMouseButtonDown(.LEFT), rl.IsMouseButtonDown(.RIGHT)
	if !left && !right { return }
	at := (my - EDIT_Y) / EDIT_CELL * avatar.SIZE + (mx - EDIT_X) / EDIT_CELL
	if command_down() {
		net_edit_color = net_edit_pixels[at]
		return
	}
	color := net_edit_color if left else u8(avatar.BACKGROUND)
	if rl.IsMouseButtonPressed(.LEFT) || rl.IsMouseButtonPressed(.RIGHT) { edit_checkpoint() }
	if shift_down() {
		if rl.IsMouseButtonPressed(.LEFT) ||
		   rl.IsMouseButtonPressed(.RIGHT) { edit_fill(&net_edit_pixels, at, color) }
		return
	}
	net_edit_pixels[at] = color
	if net_edit_mirror { net_edit_pixels[at - at % avatar.SIZE + avatar.SIZE - 1 - at % avatar.SIZE] = color }
}
// from a typed path or a dropped file
net_editor_import :: proc(path: string) {
	if len(path) == 0 { net_set(&net_message, "Enter the path of an image file."); return }
	cpath := strings.clone_to_cstring(path, context.temp_allocator)
	if !rl.FileExists(cpath) { net_set(&net_message, "File not found."); return }
	img := rl.LoadImage(cpath)
	if !rl.IsImageValid(img) { net_set(&net_message, "Could not read that image. Try a PNG."); return }
	defer rl.UnloadImage(img)
	// crop to a centred square first, so faces are not squashed
	side := min(img.width, img.height)
	rl.ImageCrop(&img, {f32((img.width - side) / 2), f32((img.height - side) / 2), f32(side), f32(side)})
	rl.ImageResize(&img, avatar.SIZE, avatar.SIZE)
	colors := rl.LoadImageColors(img)
	if colors == nil { return }
	defer rl.UnloadImageColors(colors)
	edit_checkpoint()
	net_edit_pixels = avatar.quantize((cast([^]u8)colors)[:avatar.PIXELS * 4])
	net_set(&net_message, "Imported. Touch it up if you like, then save.")
}
swatch :: proc(v: u8) -> rl.Color {
	c := avatar.rgb(v)
	return {c[0], c[1], c[2], 255}
}
net_avatar_editor_ui :: proc() {
	net_title("Edit avatar")
	idle := net_idle()
	if net_focus != 9 { net_editor_paint() }
	size := avatar.SIZE * EDIT_CELL
	bevel({EDIT_X - 2, EDIT_Y - 2, size + 4, size + 4}, true, 2)
	for v, i in net_edit_pixels {
		rect(
			EDIT_X + i % avatar.SIZE * EDIT_CELL,
			EDIT_Y + i / avatar.SIZE * EDIT_CELL,
			EDIT_CELL,
			EDIT_CELL,
			swatch(v),
		)
	}
	mx, my := mouse()
	for c, i in avatar.CLASSIC {
		v := avatar.pack(c[0], c[1], c[2])
		r := Rect{214 + i % 4 * 21, 28 + i / 4 * 21, 19, 19}
		bevel(r, true, 1); fill({r.x + 2, r.y + 2, r.w - 4, r.h - 4}, swatch(v))
		if v == net_edit_color { outline({r.x - 1, r.y - 1, r.w + 2, r.h + 2}, BLACK); outline(r, WHITE) }
		if net_mouse_press && inside(r, mx, my) { net_edit_color = v }
	}
	text("Colour", 214, 116, BLACK, 9)
	bevel({254, 112, 42, 16}, true, 1); fill({256, 114, 38, 12}, swatch(net_edit_color))
	bevel({306, 26, 36, 36}, true, 2)
	for v, i in net_edit_pixels { rect(308 + i % avatar.SIZE, 28 + i / avatar.SIZE, 1, 1, swatch(v)) }
	text("Actual", 308, 66, SHADOW, 9)
	text("size", 308, 76, SHADOW, 9)
	net_button(60, {214, 136, 136, 20}, "Undo", net_edit_undo_n > 0)
	net_button(61, {214, 160, 136, 20}, "Clear")
	net_button(62, {214, 184, 136, 20}, "Mirror: on" if net_edit_mirror else "Mirror: off")
	net_field(9, {12, 228, 262, 21})
	if net_inputs[9].n == 0 &&
	   net_focus != 9 { text("Path to a picture, or drop one here", 17, 234, SHADOW, 9) }
	net_button(66, {280, 228, 70, 21}, "Import")
	text("Left paint, right erase, Shift fill, Ctrl pick colour, Ctrl+Z undo", 12, 254, SHADOW, 9)
	net_button(63, {12, 270, 106, 24}, "Save", idle)
	net_button(64, {124, 270, 110, 24}, "Use default", idle)
	net_button(65, {240, 270, 110, 24}, "Cancel", idle)
}
net_avatar_send :: proc(use_default: bool) {
	buf: [avatar.HEX_LEN]u8
	hex := "-" if use_default else avatar.encode(&net_edit_pixels, &buf)
	net_edit_default = use_default
	net_edit_sent = net_edit_pixels
	_ = net_request(fmt.tprintf("avatar_set\t%s", hex), "avatar_set")
}
net_avatar_saved :: proc() {
	me := net_str(&net_name)
	e := avatar_entry(me)
	p := avatar.default_picture() if net_edit_default else net_edit_sent
	avatar_update(e, &p)
	e.fetched = true
	net_open_profile(me, net_prof.category)
}
