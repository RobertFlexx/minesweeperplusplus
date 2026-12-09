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
	b[99] ~= 1
	testing.expect(t, !decode(&q, b[:]) && completed(&q, 20000))
	testing.expect(t, !decode(&q, b[:3]))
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
