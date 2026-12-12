package profile

// mode ids are stored in saves
MODE_COUNT :: 10
RECORD_COUNT :: MODE_COUNT * 4
HISTORY :: 366
V1_SIZE :: 400
SAVE_SIZE :: 20 + RECORD_COUNT * 12 + HISTORY * 16 + 4
Record :: struct {
	wins, losses, best_ms: u32,
}
Daily :: struct {
	day, attempts, best_ms: u32,
	complete:               bool,
}
Profile :: struct {
	records:                            [RECORD_COUNT]Record,
	days:                               [HISTORY]Daily,
	achievements, streak, best_streak:  u32,
	scale:                              int,
	questions, quick_chord, auto_pause: bool,
	sound:                              bool,
	// board to reopen at launch; last_mode -1 and custom_mines 0 mean none
	last_mode, last_difficulty:         int,
	custom_w, custom_h, custom_mines:   int,
}

defaults :: proc() -> Profile {
	return Profile{scale = 2, questions = true, quick_chord = false, auto_pause = true, last_mode = -1}
}
lookup :: proc(p: ^Profile, day: u32) -> Daily {
	d := p.days[int(day % HISTORY)]
	if d.day == day { return d }
	return Daily{day = day}
}
completed :: proc(p: ^Profile, day: u32) -> bool { return lookup(p, day).complete }
// keep the first clear time
finish_daily :: proc(p: ^Profile, day: u32, won: bool, ms: u32) -> bool {
	d := lookup(p, day)
	if d.complete { return false }
	d.attempts += 1
	if won { d.complete = true; d.best_ms = max(ms, 1) }
	p.days[int(day % HISTORY)] = d
	return true
}
daily_streak :: proc(p: ^Profile, today: u32) -> int {
	day := today
	if !completed(p, day) && day > 0 { day -= 1 }
	count := 0
	for count < HISTORY && completed(p, day) {
		count += 1
		if day == 0 { break }
		day -= 1
	}
	return count
}
put :: proc(b: []u8, off: int, v: u32) {
	for i in 0 ..< 4 { b[off + i] = u8((v >> u32(i * 8)) & 255) }
}
get :: proc(b: []u8, off: int) -> u32 {
	v: u32
	for i in 0 ..< 4 { v |= u32(b[off + i]) << u32(i * 8) }
	return v
}
checksum :: proc(b: []u8) -> u32 {
	h: u32 = 2166136261
	for v in b { h = (h ~ u32(v)) * 16777619 }
	return h
}
encode :: proc(p: ^Profile) -> [SAVE_SIZE]u8 {
	b: [SAVE_SIZE]u8
	b[0] = 'M'; b[1] = 'S'; b[2] = 'P'; b[3] = 2
	put(b[:], 4, p.achievements); put(b[:], 8, p.streak); put(b[:], 12, p.best_streak)
	flags := u32(clamp(p.scale, 1, 3))
	if p.questions { flags |= 4 }
	if p.quick_chord { flags |= 8 }
	if p.auto_pause { flags |= 16 }
	if p.sound { flags |= 1 << 30 }
	// bits 5-29: last board, ignored by older versions
	if p.last_mode >= 0 && p.last_mode < MODE_COUNT { flags |= u32(p.last_mode + 1) << 5 }
	flags |= u32(clamp(p.last_difficulty, 0, 3)) << 9
	if p.custom_mines > 0 {
		flags |= u32(clamp(p.custom_w - 9, 0, 31)) << 11
		flags |= u32(clamp(p.custom_h - 9, 0, 15)) << 16
		flags |= u32(clamp(p.custom_mines, 1, 1023)) << 20
	}
	put(b[:], 16, flags)
	for r, i in p.records {
		off := 20 + i * 12
		put(b[:], off, r.wins); put(b[:], off + 4, r.losses); put(b[:], off + 8, r.best_ms)
	}
	for d, i in p.days {
		off := 20 + RECORD_COUNT * 12 + i * 16
		put(b[:], off, d.day); put(b[:], off + 4, d.attempts); put(b[:], off + 8, d.best_ms)
		if d.complete { put(b[:], off + 12, 1) }
	}
	put(b[:], SAVE_SIZE - 4, checksum(b[:SAVE_SIZE - 4]))
	return b
}
decode :: proc(p: ^Profile, b: []u8) -> bool {
	if len(b) < 4 || b[0] != 'M' || b[1] != 'S' || b[2] != 'P' { return false }
	tmp := defaults()
	if b[3] == 1 && len(b) == V1_SIZE {
		for i in 0 ..< 32 { tmp.records[i] = {get(b, 4 + i * 12), get(b, 8 + i * 12), get(b, 12 + i * 12)} }
		tmp.achievements = get(b, 388); tmp.streak = get(b, 392); tmp.best_streak = get(b, 396)
	} else if b[3] == 2 && len(b) == SAVE_SIZE {
		if get(b, SAVE_SIZE - 4) != checksum(b[:SAVE_SIZE - 4]) { return false }
		tmp.achievements = get(b, 4); tmp.streak = get(b, 8); tmp.best_streak = get(b, 12)
		flags := get(b, 16)
		tmp.scale = clamp(int(flags & 3), 1, 3); tmp.questions = flags & 4 != 0
		tmp.quick_chord =
			flags & 8 != 0; tmp.auto_pause = flags & 16 != 0; tmp.sound = flags & (1 << 30) != 0
		last := int((flags >> 5) & 15) - 1
		tmp.last_mode = last if last < MODE_COUNT else -1
		tmp.last_difficulty = int((flags >> 9) & 3)
		if mines := int((flags >> 20) & 1023); mines > 0 {
			tmp.custom_w =
				9 +
				int((flags >> 11) & 31); tmp.custom_h = 9 + int((flags >> 16) & 15); tmp.custom_mines = mines
		}
		for i in 0 ..< RECORD_COUNT {
			off := 20 + i * 12
			tmp.records[i] = {get(b, off), get(b, off + 4), get(b, off + 8)}
		}
		for i in 0 ..< HISTORY {
			off := 20 + RECORD_COUNT * 12 + i * 16
			day, attempts, ms, done := get(b, off), get(b, off + 4), get(b, off + 8), get(b, off + 12)
			if done > 1 ||
			   (attempts > 0 && int(day % HISTORY) != i) ||
			   (done == 1 && (ms == 0 || attempts == 0)) { return false }
			tmp.days[i] = {day, attempts, ms, done == 1}
		}
	} else { return false }
	p^ = tmp
	return true
}
