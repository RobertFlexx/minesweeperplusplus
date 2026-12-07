package minesweeper

import rl "vendor:raylib"
import "core:fmt"
import "edit"
import "field"

custom_fields: [3]edit.Number
custom_focus := 0
custom_drag := false
custom_error: string
caret_since: f64
last_click_time: f64 = -1
last_click_field := -1
last_click_x: int

open_custom :: proc() {
    edit.set(&custom_fields[0],base_w)
    edit.set(&custom_fields[1],base_h)
    edit.set(&custom_fields[2],base_mines)
    custom_focus=0; custom_drag=false; custom_error=""
    edit.select_all(&custom_fields[0])
    caret_since=rl.GetTime(); last_click_field=-1
    dialog=.Custom
}

custom_box :: proc(p: Rect, i: int) -> Rect { return {p.x+80,p.y+28+i*30,65,21} }
custom_minus :: proc(p: Rect, i: int) -> Rect { return {p.x+58,p.y+28+i*30,20,21} }
custom_plus :: proc(p: Rect, i: int) -> Rect { return {p.x+147,p.y+28+i*30,20,21} }
custom_cancel :: proc(p: Rect) -> Rect { return {p.x+p.w-82,p.y+p.h-27,68,20} }
custom_ok :: proc(p: Rect) -> Rect { return {p.x+14,p.y+p.h-27,68,20} }

DIGIT_ADVANCE :: 8

number_x :: proc(r: Rect, at: int) -> int {
    return r.x+5+at*DIGIT_ADVANCE
}

number_at :: proc(r: Rect, n: ^edit.Number, x: int) -> int {
    for i in 0..<n.len {
        if x < (number_x(r,i)+number_x(r,i+1))/2 { return i }
    }
    return n.len
}

focus_custom :: proc(i: int) {
    custom_focus=i
    edit.select_all(&custom_fields[i])
    caret_since=rl.GetTime()
}

shift_down :: proc() -> bool { return rl.IsKeyDown(.LEFT_SHIFT) || rl.IsKeyDown(.RIGHT_SHIFT) }
command_down :: proc() -> bool {
    return rl.IsKeyDown(.LEFT_CONTROL) || rl.IsKeyDown(.RIGHT_CONTROL) || rl.IsKeyDown(.LEFT_SUPER) || rl.IsKeyDown(.RIGHT_SUPER)
}
key_repeat :: proc(k: rl.KeyboardKey) -> bool { return rl.IsKeyPressed(k) || rl.IsKeyPressedRepeat(k) }

custom_mouse :: proc(p: Rect,x,y: int) -> bool {
    if rl.IsMouseButtonPressed(.LEFT) {
        for i in 0..<3 {
            r := custom_box(p,i)
            if !inside(r,x,y) { continue }
            n := &custom_fields[i]
            extend := custom_focus==i && shift_down()
            custom_focus=i
            now := rl.GetTime()
            if last_click_field==i && now-last_click_time<0.35 && abs(x-last_click_x)<=4 {
                edit.select_all(n)
                custom_drag=false; last_click_field=-1
            } else {
                edit.move(n,number_at(r,n,x),extend)
                custom_drag=true; last_click_field=i; last_click_time=now; last_click_x=x
            }
            caret_since=now
            return true
        }
        custom_focus=-1; last_click_field=-1
    }
    if custom_drag {
        if custom_focus>=0 {
            n := &custom_fields[custom_focus]
            if rl.IsMouseButtonDown(.LEFT) || rl.IsMouseButtonReleased(.LEFT) {
                edit.move(n,number_at(custom_box(p,custom_focus),n,x),true)
                caret_since=rl.GetTime()
            }
        }
        if !rl.IsMouseButtonDown(.LEFT) { custom_drag=false }
        return true
    }
    return false
}

clipboard_copy :: proc(n: ^edit.Number) {
    lo,hi := edit.selection(n)
    if lo==hi { return }
    buf: [edit.Capacity+1]u8
    for i in lo..<hi { buf[i-lo]=n.data[i] }
    rl.SetClipboardText(cstring(&buf[0]))
}

custom_keyboard :: proc() {
    if rl.IsKeyPressed(.TAB) {
        i := custom_focus
        if i<0 { i=0 if !shift_down() else 2 }
        else { i=(i+(2 if shift_down() else 1))%3 }
        focus_custom(i)
    }
    if custom_focus<0 { return }
    n := &custom_fields[custom_focus]
    shift := shift_down()
    changed := false
    if command_down() {
        if rl.IsKeyPressed(.A) { edit.select_all(n); changed=true }
        if rl.IsKeyPressed(.C) { clipboard_copy(n) }
        if rl.IsKeyPressed(.X) {
            clipboard_copy(n)
            if n.anchor!=n.caret { _=edit.insert(n,""); changed=true }
        }
        if rl.IsKeyPressed(.V) {
            clip := rl.GetClipboardText()
            if clip!=nil {
                s := string(clip)
                lo,hi := 0,len(s)
                for lo<hi && (s[lo]==' ' || s[lo]=='\t' || s[lo]=='\r' || s[lo]=='\n') { lo+=1 }
                for hi>lo && (s[hi-1]==' ' || s[hi-1]=='\t' || s[hi-1]=='\r' || s[hi-1]=='\n') { hi-=1 }
                if lo<hi {
                    if edit.insert(n,s[lo:hi]) { changed=true } else { custom_error="Enter up to four digits." }
                }
            }
        }
    }
    if key_repeat(.LEFT) { edit.step(n,-1,shift); changed=true }
    if key_repeat(.RIGHT) { edit.step(n,1,shift); changed=true }
    if key_repeat(.HOME) { edit.move(n,0,shift); changed=true }
    if key_repeat(.END) { edit.move(n,n.len,shift); changed=true }
    if key_repeat(.BACKSPACE) { edit.erase(n,true); changed=true }
    if key_repeat(.DELETE) { edit.erase(n,false); changed=true }
    for {
        c := rl.GetCharPressed()
        if c==0 { break }
        if !command_down() && c>='0' && c<='9' {
            buf := [1]u8{u8(c)}
            if edit.insert(n,string(buf[:])) { changed=true }
        }
    }
    if changed { caret_since=rl.GetTime(); custom_error="" }
}

custom_values :: proc() -> (w,h,m: int, valid: bool) {
    var_ok: bool
    w,var_ok=edit.value(&custom_fields[0]); if !var_ok || w<9 || w>field.MAX_W { return }
    h,var_ok=edit.value(&custom_fields[1]); if !var_ok || h<9 || h>field.MAX_H { return }
    m,var_ok=edit.value(&custom_fields[2]); valid=var_ok && m>=1 && m<=w*h-9
    return
}

custom_step :: proc(i,delta: int) {
    n := &custom_fields[i]
    v,_ := edit.value(n)
    w,_ := edit.value(&custom_fields[0]); h,_ := edit.value(&custom_fields[1])
    lo,hi := 9,field.MAX_W
    switch i {
    case 1: hi=field.MAX_H
    case 2: lo=1; hi=clamp(w,9,field.MAX_W)*clamp(h,9,field.MAX_H)-9
    }
    edit.set(n,clamp(v+delta,lo,hi))
    focus_custom(i); custom_error=""
}

apply_custom :: proc() {
    w,h,m,valid := custom_values()
    if !valid {
        for i in 0..<3 {
            v,ok := edit.value(&custom_fields[i])
            lo,hi := 9,field.MAX_W
            switch i {
            case 1: hi=field.MAX_H
            case 2: lo=1; hi=max(1,w*h-9)
            }
            if !ok || v<lo || v>hi { focus_custom(i); break }
        }
        custom_error="Check the highlighted value."
        return
    }
    if mode==.Daily { mode=.Classic }
    difficulty=.Custom; base_w,base_h,base_mines=w,h,m
    new_game()
}

draw_custom :: proc(p: Rect) {
    labels := [3]string{"Width","Height","Mines"}
    for i in 0..<3 {
        r := custom_box(p,i)
        n := &custom_fields[i]
        text(labels[i],p.x+9,r.y+5)
        button(custom_minus(p,i),"-"); button(custom_plus(p,i),"+")
        bevel(r,true,1); fill({r.x+2,r.y+2,r.w-4,r.h-4},WHITE)
        lo,hi := edit.selection(n)
        active := custom_focus==i
        if active && lo!=hi {
            a,b := number_x(r,lo),number_x(r,hi)
            rect(a,r.y+3,b-a,15,NAVY)
        }
        for j in 0..<n.len {
            c := WHITE if active && j>=lo && j<hi else BLACK
            text(string(n.data[j:j+1]),number_x(r,j),r.y+5,c)
        }
        if active && lo==hi && rl.IsWindowFocused() && int((rl.GetTime()-caret_since)*2)%2==0 {
            rect(number_x(r,n.caret),r.y+3,1,15,BLACK)
        }
    }
    w,_ := edit.value(&custom_fields[0]); h,_ := edit.value(&custom_fields[1])
    text(fmt.tprintf("Width 9-%d, height 9-%d",field.MAX_W,field.MAX_H),p.x+9,p.y+123,BLACK,9)
    text(fmt.tprintf("Mines 1-%d",clamp(w,9,field.MAX_W)*clamp(h,9,field.MAX_H)-9),p.x+9,p.y+136,BLACK,9)
    text("Shift +/-: step by 10",p.x+9,p.y+149,SHADOW,9)
    if custom_error!="" { text(custom_error,p.x+9,p.y+164,RED,9) }
    button(custom_ok(p),"OK"); button(custom_cancel(p),"Cancel")
}

update_cursor :: proc() {
    cursor := rl.MouseCursor.ARROW
    if dialog==.Custom {
        x,y := mouse()
        p := panel()
        for i in 0..<3 {
            if inside(custom_box(p,i),x,y) { cursor=.IBEAM; break }
        }
        if custom_drag { cursor=.IBEAM }
    }
    if cursor!=last_cursor {
        rl.SetMouseCursor(cursor)
        last_cursor=cursor
    }
}
