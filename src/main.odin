package minesweeper

import rl "vendor:raylib"
import "field"

main :: proc() {
    rl.InitWindow(360,478,"Minesweeper++")
    defer rl.CloseWindow()
    rl.SetExitKey(.KEY_NULL)
    rl.SetTargetFPS(60)
    load(); new_game()
    for !rl.WindowShouldClose() && !quit {
        now := rl.GetTime(); dt := max(0,now-last_frame); last_frame=now
        if !rl.IsWindowFocused() && player.auto_pause && !paused && board.phase==.Playing && mode!=.Daily && mode!=.Blitz { toggle_pause() }
        if !paused { field.advance(&board,dt) }
        if rl.IsWindowFocused() { handle_input() } else { press_cell=-1; chord_pending=false; face_down=false; dialog_press={}; custom_drag=false }
        if secret_pixel { board.assisted=true }
        update_cursor()
        finish()
        draw()
        free_all(context.temp_allocator)
    }
}
