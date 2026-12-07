package minesweeper

import rl "vendor:raylib"

check_secrets :: proc() {
    xyzzy := [5]rl.KeyboardKey{.X,.Y,.Z,.Z,.Y}
    konami := [10]rl.KeyboardKey{.UP,.UP,.DOWN,.DOWN,.LEFT,.RIGHT,.LEFT,.RIGHT,.B,.A}
    for {
        k := rl.KeyboardKey(rl.GetKeyPressed())
        if k==.KEY_NULL { break }
        if k==xyzzy[secret_progress] {
            secret_progress+=1
            if secret_progress==len(xyzzy) {
                secret_progress=0; secret_pixel=!secret_pixel
                if secret_pixel { board.assisted=true }
                unlock(7); save(); say("XYZZY toggled.")
            }
        } else { secret_progress=1 if k==xyzzy[0] else 0 }
        if k==konami[konami_progress] {
            konami_progress+=1
            if konami_progress==len(konami) {
                konami_progress=0; secret_theme=!secret_theme
                unlock(7); save(); say("Counter color changed.")
            }
        } else { konami_progress=1 if k==konami[0] else 0 }
    }
}

handle_input :: proc() {
    mx,my := mouse()
    left_pressed := rl.IsMouseButtonPressed(.LEFT)
    left_released := rl.IsMouseButtonReleased(.LEFT)
    left_down := rl.IsMouseButtonDown(.LEFT)
    right_pressed := rl.IsMouseButtonPressed(.RIGHT)
    right_down := rl.IsMouseButtonDown(.RIGHT)
    if rl.IsKeyPressed(.ESCAPE) { menu=.None; menu_selection=-1; close_dialog(); press_cell=-1; chord_pending=false; face_down=false; return }
    if dialog!=.None {
        p := panel()
        if dialog==.Custom {
            if custom_mouse(p,mx,my) { dialog_press={}; custom_keyboard(); return }
            custom_keyboard()
        }
        if rl.IsKeyPressed(.ENTER) || rl.IsKeyPressed(.KP_ENTER) {
            if dialog==.Custom { apply_custom() } else { close_dialog() }
            return
        }
        if left_pressed { dialog_press=dialog_target(p,mx,my) }
        if left_released {
            r := dialog_press; dialog_press={}
            if r.w>0 && inside(r,mx,my) { handle_dialog(mx,my) }
        }
        return
    }
    if rl.IsKeyPressed(.F2) { new_game(false,mode==.Daily); return }
    if rl.IsKeyPressed(.F3) { new_game(true); return }
    if rl.IsKeyPressed(.F4) { open_archive(); return }
    if rl.IsKeyPressed(.P) && menu==.None { toggle_pause(); return }
    if rl.IsKeyPressed(.F10) {
        menu=.Game if menu==.None else .None; menu_selection=0; press_cell=-1; face_down=false; chord_pending=false; return
    }
    if left_pressed && my<20 {
        for i in 0..<4 {
            if inside({MENU_X[i],0,MENU_W[i],20},mx,my) {
                clicked := Menu(i+1)
                menu=.None if menu==clicked else clicked
                menu_selection=-1; press_cell=-1; face_down=false; chord_pending=false
                return
            }
        }
        menu=.None; return
    }
    if menu!=.None {
        if rl.IsKeyPressed(.DOWN) { menu_selection=(menu_selection+1)%len(menu_items(menu)); return }
        if rl.IsKeyPressed(.UP) { menu_selection=(max(menu_selection,0)+len(menu_items(menu))-1)%len(menu_items(menu)); return }
        if rl.IsKeyPressed(.LEFT) { menu=Menu((int(menu)+2)%4+1); menu_selection=0; return }
        if rl.IsKeyPressed(.RIGHT) { menu=Menu(int(menu)%4+1); menu_selection=0; return }
        if rl.IsKeyPressed(.ENTER) && menu_selection>=0 && menu_selection<len(menu_items(menu)) { menu_action(menu,menu_selection); return }
        if my<20 && menu_selection<0 {
            for i in 0..<4 { if inside({MENU_X[i],0,MENU_W[i],20},mx,my) { menu=Menu(i+1) } }
        }
        if left_pressed {
            r := menu_rect(menu)
            if inside({r.x+2,r.y+2,r.w-4,r.h-4},mx,my) {
                idx := (my-r.y-2)/15
                if idx>=0 && idx<len(menu_items(menu)) { menu_action(menu,idx) }
            } else { menu=.None }
        }
        if right_pressed { menu=.None }
        return
    }
    if paused {
        if left_pressed { face_down=inside(face_rect(),mx,my) }
        if left_released {
            if face_down && inside(face_rect(),mx,my) { toggle_pause() }
            face_down=false
        }
        return
    }
    check_secrets()
    if rl.IsKeyPressed(.H) { hint_cell() }
    if rl.IsKeyPressed(.U) { undo() }
    dx,dy := 0,0
    if rl.IsKeyPressed(.LEFT) { dx=-1 }
    if rl.IsKeyPressed(.RIGHT) { dx=1 }
    if rl.IsKeyPressed(.UP) { dy=-1 }
    if rl.IsKeyPressed(.DOWN) { dy=1 }
    if dx!=0 || dy!=0 {
        keyboard_focus=true
        focus=clamp(focus%board.w+dx,0,board.w-1)+clamp(focus/board.w+dy,0,board.h-1)*board.w
    }
    if rl.IsKeyPressed(.SPACE) { keyboard_focus=true; try_reveal(focus) }
    if rl.IsKeyPressed(.F) { keyboard_focus=true; mark_cell(focus) }
    if rl.IsKeyPressed(.C) { keyboard_focus=true; chord_cell(focus) }
    i := cell_at(mx,my)
    if left_pressed {
        keyboard_focus=false; press_cell=i; chord_pending=right_down && i>=0
        face_down=inside(face_rect(),mx,my)
    }
    if right_pressed && i>=0 {
        keyboard_focus=false
        if left_down { chord_pending=true } else { mark_cell(i) }
    }
    if left_down && right_down && i>=0 { chord_pending=true }
    if rl.IsMouseButtonPressed(.MIDDLE) && i>=0 { chord_cell(i) }
    if left_released {
        if face_down && inside(face_rect(),mx,my) { new_game(false,mode==.Daily); return }
        if press_cell>=0 && i>=0 {
            if chord_pending || (player.quick_chord && board.cells[i].open) { chord_cell(i) } else { try_reveal(i) }
        }
        press_cell=-1; chord_pending=false; face_down=false
    }
}
