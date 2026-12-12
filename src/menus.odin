package minesweeper

import "field"
import "profile"

MENU_LABELS := [4]string{"Game", "Modes", "Options", "Help"}
MENU_X := [4]int{3, 43, 86, 137}
MENU_W := [4]int{40, 43, 51, 39}
GAME_ITEMS := [13]string {
	"New game|F2",
	"Replay board|F3",
	"Beginner",
	"Intermediate",
	"Expert",
	"Custom...",
	"Best times...",
	"Achievements...",
	"Daily archive...|F4",
	"Statistics...",
	"Pause / resume|P",
	"Online...|F6",
	"Exit",
}
MODE_ITEMS := [profile.MODE_COUNT]string {
	"Classic",
	"No Guess",
	"Daily Board",
	"Blitz",
	"Wraparound",
	"Three Lives",
	"Practice",
	"Minefield",
	"No Flags",
	"Old School",
}
OPTION_ITEMS := [9]string {
	"Question marks",
	"1x original size",
	"2x pixel scale",
	"3x pixel scale",
	"Reveal hint|H",
	"Single-click chord",
	"Pause on focus loss",
	"Undo (Practice)|U",
	"Sound effects",
}
HELP_ITEMS := [3]string{"How to play", "Mode guide", "About Minesweeper++"}
menu_items :: proc(m: Menu) -> []string {
	switch m {
	case .Game:
		return GAME_ITEMS[:]
	case .Modes:
		return MODE_ITEMS[:]
	case .Options:
		return OPTION_ITEMS[:]
	case .Help:
		return HELP_ITEMS[:]
	case .None:
		return nil
	}
	return nil
}
menu_rect :: proc(m: Menu) -> Rect {
	if m == .None { return {} }
	items := menu_items(m)
	w := 176
	return {min(MENU_X[int(m) - 1], window_w - w - 3), 20, w, len(items) * 15 + 4}
}
menu_checked :: proc(m: Menu, i: int) -> bool {
	switch m {
	case .Game:
		return i >= 2 && i <= 5 && i - 2 == int(difficulty)
	case .Modes:
		return i == int(mode)
	case .Options:
		return(
			(i == 0 && questions) ||
			(i >= 1 && i <= 3 && i == preferred_scale) ||
			(i == 5 && player.quick_chord) ||
			(i == 6 && player.auto_pause) ||
			(i == 8 && player.sound) \
		)
	case .None, .Help:
		return false
	}
	return false
}
menu_action :: proc(m: Menu, i: int) {
	menu = .None; menu_selection = -1; press_cell = -1; face_down = false; chord_pending = false
	switch m {
	case .Game:
		switch i {
		case 0:
			new_game(false, mode == .Daily)
		case 1:
			new_game(true)
		case 2, 3, 4:
			set_difficulty(field.Difficulty(i - 2))
		case 5:
			open_custom()
		case 6:
			record_mode = mode; dialog = .Records
		case 7:
			dialog = .Achievements
		case 8:
			open_archive()
		case 9:
			dialog = .Statistics
		case 10:
			toggle_pause()
		case 11:
			online_open()
		case 12:
			quit = true
		}
	case .Modes:
		set_mode(field.Mode(i))
	case .Options:
		switch i {
		case 0:
			questions = !questions; board.questions = questions
			if !questions { for j in 0 ..< board.w * board.h { if board.cells[j].mark == .Question { board.cells[j].mark = .None } } }; save()
		case 1, 2, 3:
			preferred_scale = i; resize(); save()
		case 4:
			hint_cell()
		case 5:
			player.quick_chord = !player.quick_chord; save()
		case 6:
			player.auto_pause = !player.auto_pause; save()
		case 7:
			undo()
		case 8:
			player.sound = !player.sound; sound_init(); save()
			if player.sound && !sounds_ready { say("No audio device found.") }
		}
	case .Help:
		if i == 0 { dialog = .Rules; guide = false }
		if i == 1 { dialog = .Rules; guide = true }
		if i == 2 { dialog = .About }
	case .None:
		return
	}
}

draw_menu_bar :: proc() {
	rect(0, 0, window_w, 20, GRAY); rect(0, 19, window_w, 1, SHADOW)
	mx, my := mouse()
	for i in 0 ..< 4 {
		r := Rect{MENU_X[i], 2, MENU_W[i], 16}
		active := int(menu) == i + 1
		if active { fill(r, NAVY) } else if inside(r, mx, my) { bevel(r, false, 1) }
		c := WHITE if active else BLACK
		text(MENU_LABELS[i], r.x + 3, r.y + 3, c)
		rect(r.x + 3, r.y + 13, 5, 1, c)
	}
}
draw_menu :: proc() {
	if menu == .None { return }
	r := menu_rect(menu); mx, my := mouse()
	rect(r.x + 2, r.y + 2, r.w, r.h, DARK); bevel(r, false, 1); outline(r, DARK)
	for label, i in menu_items(menu) {
		rr := Rect{r.x + 2, r.y + 2 + i * 15, r.w - 4, 15}
		hover := i == menu_selection if menu_selection >= 0 else inside(rr, mx, my)
		if hover { fill(rr, NAVY) }
		c := WHITE if hover else BLACK
		if menu_checked(menu, i) {
			for j in 0 ..< 3 { rect(rr.x + 3 + j, rr.y + 7 + j, 1, 1, c) }
			for j in 0 ..< 5 { rect(rr.x + 5 + j, rr.y + 9 - j, 1, 1, c) }
		}
		split := len(label)
		for j in 0 ..< len(label) { if label[j] == '|' { split = j; break } }
		right := rr.x + rr.w - 7
		if split < len(label) {
			key := label[split + 1:]
			right -= text_width(key)
			text(key, right, rr.y + 3, c)
			right -= 8
		}
		if menu == .Modes && i == int(field.Mode.Daily) { right -= 12 }
		text(fit_text(label[:split], right - rr.x - 16), rr.x + 16, rr.y + 3, c)
		if menu == .Modes &&
		   i == int(field.Mode.Daily) &&
		   profile.completed(
			   &player,
			   today_utc(),
		   ) { checkmark(rr.x + rr.w - 14, rr.y + 3, WHITE if hover else GREEN) }
	}
}
