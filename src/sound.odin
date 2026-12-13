package minesweeper

import rl "vendor:raylib"
import "core:math"
import "field"

Sound_Kind :: enum {
	Click,
	Flag,
	Boom,
	Win,
}
sounds: [Sound_Kind]rl.Sound
sounds_ready: bool

RATE :: 22050

synth :: proc(kind: Sound_Kind) -> rl.Sound {
	buf: [RATE / 2]i16
	n := 0
	seed: u32 = 2463534242
	switch kind {
	case .Click:
		n = RATE / 40
		for i in 0 ..< n {
			t := f32(i) / RATE
			v: f32 = 1 if math.sin(2 * math.PI * 1500 * t) > 0 else -1
			buf[i] = i16(v * 6000 * (1 - f32(i) / f32(n)))
		}
	case .Flag:
		n = RATE / 18
		for i in 0 ..< n {
			t := f32(i) / RATE
			f: f32 = 880 if i < n / 2 else 1320
			v: f32 = 1 if math.sin(2 * math.PI * f * t) > 0 else -1
			buf[i] = i16(v * 4500 * (1 - f32(i) / f32(n)))
		}
	case .Boom:
		n = len(buf)
		low: f32
		for i in 0 ..< n {
			seed ~= seed << 13; seed ~= seed >> 17; seed ~= seed << 5
			noise := f32(seed % 2001) / 1000 - 1
			low += (noise - low) * 0.12
			buf[i] = i16(low * 26000 * math.exp(-f32(i) / f32(RATE) * 7))
		}
	case .Win:
		notes := [4]f32{523.25, 659.25, 783.99, 1046.5}
		step := RATE / 12
		n = step * len(notes)
		for i in 0 ..< n {
			t := f32(i) / RATE
			v: f32 = 1 if math.sin(2 * math.PI * notes[i / step] * t) > 0 else -1
			buf[i] = i16(v * 4000 * (1 - f32(i % step) / f32(step) * 0.6))
		}
	}
	return rl.LoadSoundFromWave(
		rl.Wave{frameCount = u32(n), sampleRate = RATE, sampleSize = 16, channels = 1, data = &buf[0]},
	)
}
// sound_init opens the audio device the first time sound is switched on.
sound_init :: proc() {
	if sounds_ready || !player.sound { return }
	rl.InitAudioDevice()
	if !rl.IsAudioDeviceReady() { return }
	for k in Sound_Kind { sounds[k] = synth(k) }
	sounds_ready = true
}
sound_close :: proc() {
	if !sounds_ready { return }
	for k in Sound_Kind { rl.UnloadSound(sounds[k]) }
	rl.CloseAudioDevice()
	sounds_ready = false
}
play :: proc(k: Sound_Kind) { if sounds_ready && player.sound { rl.PlaySound(sounds[k]) } }

// sound_after plays what a move did to the offline board.
sound_after :: proc(phase: field.Phase, opened, hits, flags: int) {
	switch {
	case board.phase == .Lost && phase != .Lost, board.hits > hits:
		play(.Boom)
	case board.phase == .Won && phase != .Won:
		play(.Win)
	case board.opened > opened:
		play(.Click)
	case board.flags != flags:
		play(.Flag)
	}
}

net_sound_open, net_sound_rev: int
net_sound_phase: u8

// net_board_sound plays what changed on the player's own online board.
net_board_sound :: proc(b: ^Net_Board) {
	if !sounds_ready || !player.sound { return }
	open := 0
	for j in 0 ..< b.w * b.h { if c := b.grid[j]; c >= '0' && c <= '8' { open += 1 } }
	phase := net_str(&b.phase)
	p: u8 = 2 if phase == "lost" else (1 if phase == "won" else 0)
	if !net_spectating && net_sound_rev >= 0 && b.revision > net_sound_rev {
		switch {
		case p == 2 && net_sound_phase != 2:
			play(.Boom)
		case p == 1 && net_sound_phase != 1:
			play(.Win)
		case open > net_sound_open:
			play(.Click)
		}
	}
	net_sound_open, net_sound_phase, net_sound_rev = open, p, b.revision
}
