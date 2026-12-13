package minesweeper

// Estimate the return trip from short requests only. A held wait includes time
// spent waiting for another player and is not a latency measurement.
net_sent_at, net_one_way: f64

net_sample_latency :: proc(round_trip: f64) {
	if round_trip <= 0 || round_trip > 1 { return }
	sample := round_trip / 2
	if net_one_way == 0 {
		net_one_way = sample
	} else {
		net_one_way += (sample - net_one_way) * 0.2
	}
}

Net_Clock :: struct {
	at:             f64, // local seconds
	ms, correction: f64,
	running:        bool,
}

// Correct jitter at up to 10% of clock speed so a late snapshot cannot make
// the displayed timer tick backwards.
net_clock_ms :: proc(clock: ^Net_Clock, now: f64) -> f64 {
	if !clock.running { return clock.ms }
	dt := max(0.0, now - clock.at) * 1000
	return clock.ms + dt + clamp(clock.correction, -dt * 0.1, dt * 0.1)
}

net_sync_clock :: proc(clock: ^Net_Clock, now, delay: f64, ms: int, running: bool) {
	if !running {
		clock^ = Net_Clock {
			at = now,
			ms = f64(ms),
		}
		return
	}
	target := f64(ms) + delay * 1000
	current := net_clock_ms(clock, now)
	if !clock.running || target - current > 500 { current = target }
	clock^ = Net_Clock{now, current, target - current, true}
}

// Interpolate from the value visible at the last change. Repeated snapshots
// of the same target must not restart the transition.
net_progress :: proc(pl: ^Net_Player, now: f64) -> f32 {
	target := f32(pl.progress)
	left := f32(clamp(1.0 - (now - pl.changed_at) / 0.12, 0.0, 1.0))
	return target + (pl.from - target) * left * left * left
}

net_progress_update :: proc(pl, previous: ^Net_Player, now: f64) {
	if pl.progress == previous.progress {
		pl.from, pl.changed_at = previous.from, previous.changed_at
	} else if pl.progress > previous.progress {
		pl.from, pl.changed_at = net_progress(previous, now), now
	}
}
