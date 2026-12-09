package minesweeper

import "core:fmt"
import "field"
import "profile"

guide: bool
panel :: proc() -> Rect { return {(window_w - 196) / 2, (window_h - 218) / 2, 196, 218} }
dialog_title :: proc() -> string {
	switch dialog {
	case .Custom:
		return "Custom minefield"
	case .Records:
		return "Best times"
	case .Rules:
		return "Mode guide" if guide else "How to play"
	case .About:
		return "About Minesweeper++"
	case .Achievements:
		return "Achievements"
	case .Daily_Archive:
		return "Daily archive (UTC)"
	case .Statistics:
		return "Statistics"
	case .None:
		return ""
	}
	return ""
}
close_button :: proc(p: Rect) -> Rect { return {p.x + p.w - 16, p.y + 4, 12, 12} }
ok_button :: proc(p: Rect) -> Rect { return {p.x + (p.w - 68) / 2, p.y + p.h - 27, 68, 20} }
ACH_NAMES := [11]string {
	"First clear",
	"Under 30 seconds",
	"Expert cleared",
	"Pure logic",
	"Daily cleared",
	"Last life victory",
	"Three-win streak",
	"Found a secret",
	"No flags victory",
	"Old school victory",
	"Seven daily clears",
}
DIFF_NAMES := [4]string{"Beginner", "Intermediate", "Expert", "Custom"}
record_left :: proc(p: Rect) -> Rect { return {p.x + 8, p.y + 24, 19, 17} }
record_right :: proc(p: Rect) -> Rect { return {p.x + p.w - 27, p.y + 24, 19, 17} }

draw_dialog :: proc() {
	if dialog == .None { return }
	p := panel()
	rect(p.x + 3, p.y + 3, p.w, p.h, DARK); bevel(p, false, 2); outline(p, BLACK)
	rect(p.x + 3, p.y + 3, p.w - 6, 14, NAVY)
	text(dialog_title(), p.x + 6, p.y + 5, WHITE)
	button(close_button(p), "x")
	switch dialog {
	case .Custom:
		draw_custom(p)
	case .Records:
		button(record_left(p), "<"); button(record_right(p), ">")
		center_text(MODE_ITEMS[int(record_mode)], {p.x + 28, p.y + 24, p.w - 56, 17})
		for i in 0 ..< 4 {
			r := player.records[int(record_mode) * 4 + i]
			y := p.y + 47 + i * 23
			text(DIFF_NAMES[i], p.x + 8, y)
			if r.best_ms >
			   0 { text(fmt.tprintf("%.2fs", f64(r.best_ms) / 1000), p.x + 100, y) } else { text("--", p.x + 100, y) }
			text(fmt.tprintf("%d wins / %d losses", r.wins, r.losses), p.x + 8, y + 10, SHADOW, 9)
		}
		text(fmt.tprintf("Best streak: %d", player.best_streak), p.x + 8, p.y + 145)
	case .Rules:
		if guide {
			lines := [12]string {
				"Classic: standard rules.",
				"No Guess: logic-only boards.",
				"Daily: UTC date, fixed start.",
				"Blitz: beat the countdown.",
				"Wrap: opposite edges join.",
				"Three Lives: survive 2 hits.",
				"Practice: hints and undo.",
				"Minefield: at least 35% mines.",
				"No Flags: open every safe tile.",
				"Old School: first tile safe only.",
				"F4: daily archive.",
				"Practice is not ranked.",
			}
			for line, i in lines { text(line, p.x + 8, p.y + 26 + i * 12, BLACK, 9) }
		} else {
			lines := [10]string {
				"Left click: open square.",
				"Right click: flag / question.",
				"Middle or both: chord.",
				"A chord opens unflagged",
				"neighbors if flags match.",
				"Arrows: move selection.",
				"Space / F / C: open/flag/chord.",
				"F2: new game. F3: replay.",
				"H / U: Practice hint / undo.",
				"P: pause (except Daily/Blitz).",
			}
			for line, i in lines { text(line, p.x + 8, p.y + 26 + i * 12, BLACK, 9) }
		}
	case .Achievements:
		for name, i in ACH_NAMES {
			y := p.y + 23 + i * 14
			unlocked := player.achievements & (u32(1) << u32(i)) != 0
			bevel({p.x + 8, y, 12, 12}, true, 1)
			if unlocked { checkmark(p.x + 9, y + 1, GREEN) }
			text(name, p.x + 25, y + 1, BLACK if unlocked else SHADOW)
		}
		if save_failed { text("Save failed: check permissions.", p.x + 8, p.y + 178, RED, 9) }
	case .Daily_Archive:
		draw_archive(p)
	case .Statistics:
		draw_statistics(p)
	case .About:
		mine(p.x + p.w / 2 - 8, p.y + 28)
		center_text("Minesweeper++", {p.x + 4, p.y + 49, p.w - 8, 15})
		center_text(fmt.tprintf("Version %s", VERSION), {p.x + 4, p.y + 64, p.w - 8, 15})
		center_text("Minesweeper with extra modes.", {p.x + 4, p.y + 86, p.w - 8, 14})
		center_text("Written in Odin with raylib.", {p.x + 4, p.y + 102, p.w - 8, 14})
	case .None:
		return
	}
	if dialog != .Custom { button(ok_button(p), "OK") }
}

dialog_target :: proc(p: Rect, x, y: int) -> Rect {
	r := close_button(p)
	if inside(r, x, y) { return r }
	if dialog == .Custom {
		r = custom_ok(p); if inside(r, x, y) { return r }
		r = custom_cancel(p); if inside(r, x, y) { return r }
		for i in 0 ..< 3 {
			r = custom_minus(p, i); if inside(r, x, y) { return r }
			r = custom_plus(p, i); if inside(r, x, y) { return r }
		}
	} else {
		r = ok_button(p); if inside(r, x, y) { return r }
	}
	if dialog == .Records {
		r = record_left(p); if inside(r, x, y) { return r }
		r = record_right(p); if inside(r, x, y) { return r }
	}
	if dialog == .Daily_Archive {
		r = archive_prev(p); if archive_page < (profile.HISTORY - 1) / 7 && inside(r, x, y) { return r }
		r = archive_next(p); if archive_page > 0 && inside(r, x, y) { return r }
		for i in 0 ..< 7 {
			r = archive_row(p, i); if inside(r, x, y) { return r }
		}
	}
	return {}
}

handle_dialog :: proc(x, y: int) {
	p := panel()
	if inside(close_button(p), x, y) { close_dialog(); return }
	if dialog == .Custom {
		if inside(custom_ok(p), x, y) { apply_custom(); return }
		if inside(custom_cancel(p), x, y) { close_dialog(); return }
		delta := 10 if shift_down() else 1
		for i in 0 ..< 3 {
			if inside(custom_minus(p, i), x, y) { custom_step(i, -delta); return }
			if inside(custom_plus(p, i), x, y) { custom_step(i, delta); return }
		}
		return
	}
	if inside(ok_button(p), x, y) { close_dialog(); return }
	if dialog == .Records {
		if inside(
			record_left(p),
			x,
			y,
		) { record_mode = field.Mode((int(record_mode) + profile.MODE_COUNT - 1) % profile.MODE_COUNT) }
		if inside(
			record_right(p),
			x,
			y,
		) { record_mode = field.Mode((int(record_mode) + 1) % profile.MODE_COUNT) }
	}
	if dialog == .Daily_Archive { handle_archive(p, x, y) }
}

close_dialog :: proc() {
	dialog = .None; guide = false; custom_drag = false; dialog_press = {}
}
