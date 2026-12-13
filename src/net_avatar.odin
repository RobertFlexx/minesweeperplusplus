package minesweeper

import rl "vendor:raylib"
import "core:strings"
import "avatar"

Avatar_Entry :: struct {
	tex:     rl.Texture2D,
	pixels:  avatar.Pixels,
	// fetched: answered by the server; asked: lookup queued or in flight
	fetched: bool,
	asked:   bool,
}
// pictures by player name; the default shows until the server answers
net_avatar_cache: map[string]Avatar_Entry
AVATAR_CACHE_MAX :: 96
net_avatar_wanted, net_avatar_flight: [8]Net_Text
net_avatar_wanted_n, net_avatar_flight_n: int
net_avatar_after: f64

avatar_texture :: proc(p: ^avatar.Pixels) -> rl.Texture2D {
	img := rl.GenImageColor(avatar.SIZE, avatar.SIZE, rl.BLANK)
	for v, i in p {
		c := avatar.rgb(v)
		rl.ImageDrawPixel(&img, i32(i % avatar.SIZE), i32(i / avatar.SIZE), rl.Color{c[0], c[1], c[2], 255})
	}
	tex := rl.LoadTextureFromImage(img)
	rl.UnloadImage(img)
	return tex
}
avatar_entry :: proc(name: string) -> ^Avatar_Entry {
	if e, ok := &net_avatar_cache[name]; ok { return e }
	if len(net_avatar_cache) >= AVATAR_CACHE_MAX { net_avatar_reset() }
	e := Avatar_Entry {
		pixels = avatar.default_picture(),
	}
	e.tex = avatar_texture(&e.pixels)
	key := strings.clone(name)
	net_avatar_cache[key] = e
	return &net_avatar_cache[key]
}
avatar_update :: proc(e: ^Avatar_Entry, p: ^avatar.Pixels) {
	e.pixels = p^
	rl.UnloadTexture(e.tex)
	e.tex = avatar_texture(&e.pixels)
}
net_avatar_reset :: proc() {
	for k, e in net_avatar_cache { rl.UnloadTexture(e.tex); delete(k) }
	clear(&net_avatar_cache)
	net_avatar_wanted_n = 0; net_avatar_flight_n = 0
	net_avatar_after = 0
}
net_avatar_want :: proc(name: string) {
	if !net_profiles || !net_signed || len(name) == 0 { return }
	e := avatar_entry(name)
	if e.fetched || e.asked || net_avatar_wanted_n == len(net_avatar_wanted) { return }
	e.asked = true
	net_set(&net_avatar_wanted[net_avatar_wanted_n], name); net_avatar_wanted_n += 1
}
net_avatar_pending :: proc() -> bool { return net_avatar_wanted_n > 0 && net_avatar_flight_n == 0 }
net_avatar_fetch :: proc() {
	sb := strings.builder_make(context.temp_allocator)
	strings.write_string(&sb, "avatars\t")
	for i in 0 ..< net_avatar_wanted_n {
		if i > 0 { strings.write_byte(&sb, ',') }
		strings.write_string(&sb, net_str(&net_avatar_wanted[i]))
	}
	if !net_request(strings.to_string(sb), "avatars") { return }
	net_avatar_flight = net_avatar_wanted; net_avatar_flight_n = net_avatar_wanted_n; net_avatar_wanted_n = 0
}
// lookups interrupted by an action are asked again
net_avatar_requeue :: proc() {
	for i in 0 ..< net_avatar_flight_n {
		if net_avatar_wanted_n < len(net_avatar_wanted) {
			net_avatar_wanted[net_avatar_wanted_n] = net_avatar_flight[i]; net_avatar_wanted_n += 1
		} else if e, ok := &net_avatar_cache[net_str(&net_avatar_flight[i])]; ok {
			e.asked = false
		}
	}
	net_avatar_flight_n = 0
}
// names the server didn't answer keep the default
net_avatar_done :: proc() {
	for i in 0 ..< net_avatar_flight_n {
		if e, ok := &net_avatar_cache[net_str(&net_avatar_flight[i])];
		   ok { e.fetched = true; e.asked = false }
	}
	net_avatar_flight_n = 0
}
net_avatar_set :: proc(name, hex: string) {
	if len(name) == 0 || len(name) > 20 { return }
	e := avatar_entry(name)
	p: avatar.Pixels
	if hex == "-" || !avatar.decode(hex, &p) { p = avatar.default_picture() }
	if p != e.pixels { avatar_update(e, &p) }
	e.fetched = true; e.asked = false
}
// size in game pixels
draw_avatar :: proc(name: string, x, y, size: int) {
	e := avatar_entry(name)
	src := rl.Rectangle{0, 0, avatar.SIZE, avatar.SIZE}
	dst := rl.Rectangle{f32(x * scale), f32(y * scale), f32(size * scale), f32(size * scale)}
	rl.DrawTexturePro(e.tex, src, dst, {0, 0}, 0, WHITE)
}
