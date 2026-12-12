package profile
import "core:testing"

@(test)
daily_unique :: proc(t: ^testing.T) {
	p := defaults()
	testing.expect(t, finish_daily(&p, 20000, false, 0))
	testing.expect(t, finish_daily(&p, 20000, true, 42000))
	testing.expect(t, !finish_daily(&p, 20000, true, 1000))
	d := lookup(&p, 20000)
	testing.expect(t, d.complete && d.attempts == 2 && d.best_ms == 42000)
	testing.expect(t, !completed(&p, 20001) && daily_streak(&p, 20001) == 1)
	_ = finish_daily(&p, 20001, true, 12)
	testing.expect(t, daily_streak(&p, 20001) == 2 && daily_streak(&p, 20003) == 0)
	_ = finish_daily(&p, 20000 + HISTORY, false, 0)
	testing.expect(t, !completed(&p, 20000) && completed(&p, 20001))
	testing.expect(t, lookup(&p, 20000 + HISTORY).attempts == 1)
}
@(test)
roundtrip :: proc(t: ^testing.T) {
	p := defaults(); p.records[39] = {3, 4, 500}; p.scale = 3; p.questions = false; p.quick_chord = true
	_ = finish_daily(&p, 20000, true, 1234)
	b := encode(&p); q := defaults()
	testing.expect(t, decode(&q, b[:]))
	testing.expect(t, q.records[39].wins == 3 && q.records[39].best_ms == 500)
	testing.expect(t, q.scale == 3 && !q.questions && q.quick_chord && q.auto_pause)
	testing.expect(t, lookup(&q, 20000).best_ms == 1234)
	testing.expect(t, q.last_mode == -1 && q.custom_mines == 0)
	b[99] ~= 1
	testing.expect(t, !decode(&q, b[:]) && completed(&q, 20000))
	testing.expect(t, !decode(&q, b[:3]))
}
@(test)
last_board :: proc(t: ^testing.T) {
	p := defaults(); p.last_mode = MODE_COUNT - 1; p.last_difficulty = 3
	p.custom_w = 40; p.custom_h = 24; p.custom_mines = 951; p.auto_pause = false; p.sound = true
	b := encode(&p); q := defaults()
	testing.expect(t, decode(&q, b[:]))
	testing.expect(
		t,
		q.last_mode == MODE_COUNT - 1 && q.last_difficulty == 3 && !q.auto_pause && q.scale == 2,
	)
	testing.expect(t, q.custom_w == 40 && q.custom_h == 24 && q.custom_mines == 951 && q.sound)
	// Unknown mode numbers from a newer version fall back to the default.
	flags := get(b[:], 16) | (15 << 5)
	put(b[:], 16, flags); put(b[:], SAVE_SIZE - 4, checksum(b[:SAVE_SIZE - 4]))
	testing.expect(t, decode(&q, b[:]) && q.last_mode == -1)
}
@(test)
migrate :: proc(t: ^testing.T) {
	old: [V1_SIZE]u8
	old[0] = 'M'; old[1] = 'S'; old[2] = 'P'; old[3] = 1
	put(old[:], 4, 5); put(old[:], 388, 16)
	p := defaults()
	testing.expect(t, decode(&p, old[:]) && p.records[0].wins == 5 && p.achievements == 16)
	testing.expect(t, !completed(&p, 20000) && p.records[39].wins == 0)
}
