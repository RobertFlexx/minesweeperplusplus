package minesweeper

import rl "vendor:raylib"
import "field"
import "profile"

VERSION :: "1.2.0"
TILE :: 16
BOARD_Y :: 70
BLACK :: rl.Color{0, 0, 0, 255}
WHITE :: rl.Color{255, 255, 255, 255}
GRAY :: rl.Color{192, 192, 192, 255}
SHADOW :: rl.Color{128, 128, 128, 255}
DARK :: rl.Color{64, 64, 64, 255}
NAVY :: rl.Color{0, 0, 128, 255}
RED :: rl.Color{255, 0, 0, 255}
YELLOW :: rl.Color{255, 255, 0, 255}
GREEN :: rl.Color{0, 128, 0, 255}

Rect :: struct {
	x, y, w, h: int,
}
Menu :: enum {
	None,
	Game,
	Modes,
	Options,
	Help,
}
Dialog :: enum {
	None,
	Custom,
	Records,
	Rules,
	About,
	Achievements,
	Daily_Archive,
	Statistics,
}


board: field.Game
player: profile.Profile
daily_day: u32
archive_today: u32
archive_page: int
paused: bool
undo_stack: [32]field.Game
undo_count: int
backup_valid: bool
backup_data: [profile.SAVE_SIZE]u8
save_failed: bool
scale, preferred_scale := 2, 2
window_w, window_h: int
board_x: int
base_w, base_h, base_mines := 9, 9, 10
difficulty := field.Difficulty.Beginner
mode := field.Mode.Classic
questions := true
menu := Menu.None
menu_selection := -1
dialog := Dialog.None
dialog_press: Rect
last_cursor := rl.MouseCursor.DEFAULT
record_mode := field.Mode.Classic
seed_counter: u64
last_seed: u64
last_first := -1
replay_first := -1
replaying: bool
recorded: bool
quit: bool
press_cell := -1
chord_pending: bool
face_down: bool
keyboard_focus: bool
focus: int
secret_progress, konami_progress: int
secret_pixel, secret_theme: bool
notice: string
notice_until: f64
last_frame: f64
// 3BV of the last win
last_bbbv: int
