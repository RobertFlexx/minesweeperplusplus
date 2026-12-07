package minesweeper

import rl "vendor:raylib"
import "profile"

load_path :: proc(path: cstring) -> bool {
    if !rl.FileExists(path) { return false }
    n: i32
    p := rl.LoadFileData(path,&n)
    if p==nil { return false }
    defer rl.UnloadFileData(p)
    if n!=profile.V1_SIZE && n!=profile.SAVE_SIZE { return false }
    return profile.decode(&player,p[:int(n)])
}
load :: proc() {
    player=profile.defaults()
    if load_path("minesweeper.sav") || load_path("minesweeper.sav.bak") {
        backup_data=profile.encode(&player); backup_valid=true
    } else if rl.FileExists("minesweeper.sav") || rl.FileExists("minesweeper.sav.bak") {
        save_failed=true
    }
    preferred_scale=player.scale; questions=player.questions
}
save :: proc() {
    player.scale=preferred_scale; player.questions=questions
    data := profile.encode(&player)
    if backup_valid && !rl.SaveFileData("minesweeper.sav.bak",&backup_data[0],i32(len(backup_data))) {
        save_failed=true; return
    }
    if !rl.SaveFileData("minesweeper.sav",&data[0],i32(len(data))) { save_failed=true; return }
    backup_data=data; backup_valid=true; save_failed=false
}
unlock :: proc(bit: int) { player.achievements |= u32(1)<<u32(bit) }
finish :: proc() {
    if recorded || (board.phase!=.Won && board.phase!=.Lost) { return }
    recorded=true
    if board.assisted || secret_pixel || mode==.Practice { return }
    ms := u32(clamp(board.elapsed*1000,1,4294967295))
    // count retries until the first clear
    if mode==.Daily {
        if !profile.finish_daily(&player,daily_day,board.phase==.Won,ms) { return }
    } else if replaying { return }
    r := &player.records[int(mode)*4+int(difficulty)]
    if board.phase==.Won {
        r.wins+=1; player.streak+=1; player.best_streak=max(player.streak,player.best_streak)
        if difficulty!=.Custom && (r.best_ms==0 || ms<r.best_ms) { r.best_ms=ms }
        unlock(0)
        if board.elapsed<30 { unlock(1) }
        if difficulty==.Expert { unlock(2) }
        if mode==.Logic { unlock(3) }
        if mode==.Daily { unlock(4) }
        if mode==.Three_Lives && board.hits==2 { unlock(5) }
        if player.streak>=3 { unlock(6) }
        if mode==.No_Flags { unlock(8) }
        if mode==.Old_School { unlock(9) }
        if profile.daily_streak(&player,today_utc())>=7 { unlock(10) }
    } else { r.losses+=1; player.streak=0 }
    save()
}
