// 32x32 player pictures, one byte per pixel as RRRGGGBB. Sent as hex.
package avatar

SIZE :: 32
PIXELS :: SIZE * SIZE
HEX_LEN :: PIXELS * 2
// silver, like the panels
BACKGROUND :: 182

Pixels :: [PIXELS]u8

// editor swatches: the classic 16 colours
CLASSIC := [16][3]u8 {
	{0, 0, 0},
	{128, 0, 0},
	{0, 128, 0},
	{128, 128, 0},
	{0, 0, 128},
	{128, 0, 128},
	{0, 128, 128},
	{192, 192, 192},
	{128, 128, 128},
	{255, 0, 0},
	{0, 255, 0},
	{255, 255, 0},
	{0, 0, 255},
	{255, 0, 255},
	{0, 255, 255},
	{255, 255, 255},
}

rgb :: proc(v: u8) -> [3]u8 {
	r, g, b := int(v >> 5), int(v >> 2) & 7, int(v) & 3
	return {u8(r * 255 / 7), u8(g * 255 / 7), u8(b * 255 / 3)}
}

pack :: proc(r, g, b: u8) -> u8 {
	return(
		u8((int(r) * 7 + 127) / 255) << 5 |
		u8((int(g) * 7 + 127) / 255) << 2 |
		u8((int(b) * 3 + 127) / 255) \
	)
}

unhex :: proc(c: u8) -> (u8, bool) {
	switch c {
	case '0' ..= '9':
		return c - '0', true
	case 'a' ..= 'f':
		return c - 'a' + 10, true
	}
	return 0, false
}

decode :: proc(s: string, out: ^Pixels) -> bool {
	if len(s) != HEX_LEN { return false }
	tmp: Pixels
	for i in 0 ..< PIXELS {
		hi, ok := unhex(s[i * 2])
		lo, ok2 := unhex(s[i * 2 + 1])
		if !ok || !ok2 { return false }
		tmp[i] = hi << 4 | lo
	}
	out^ = tmp
	return true
}

encode :: proc(p: ^Pixels, buf: ^[HEX_LEN]u8) -> string {
	hex := "0123456789abcdef"
	for v, i in p {
		buf[i * 2] = hex[v >> 4]
		buf[i * 2 + 1] = hex[v & 15]
	}
	return string(buf[:])
}

// colours of the default picture
SILHOUETTE :: 255
BACKDROP :: 146 // rgb 146,146,170

// a plain head and shoulders, the same for everyone
default_picture :: proc() -> (p: Pixels) {
	for y in 0 ..< SIZE {
		for x in 0 ..< SIZE {
			dx, hy, by := f32(x) - 15.5, f32(y) - 12, f32(y) - 32
			head := dx * dx + hy * hy <= 6.5 * 6.5
			neck := dx * dx + hy * hy <= 8 * 8
			body := (dx / 12.5) * (dx / 12.5) + (by / 12) * (by / 12) <= 1
			p[y * SIZE + x] = SILHOUETTE if head || (body && !neck) else BACKDROP
		}
	}
	return
}

// quantize converts RGBA with half-strength Floyd-Steinberg dithering, which keeps
// flat areas clean. Transparent pixels become the background.
quantize :: proc(rgba: []u8) -> (p: Pixels) {
	if len(rgba) < PIXELS * 4 { return }
	err: [PIXELS][3]f32
	for i in 0 ..< PIXELS {
		if rgba[i * 4 + 3] < 128 { p[i] = BACKGROUND; continue }
		want: [3]f32
		for c in 0 ..< 3 { want[c] = clamp(f32(rgba[i * 4 + c]) + err[i][c], 0, 255) }
		p[i] = pack(u8(want[0]), u8(want[1]), u8(want[2]))
		got := rgb(p[i])
		x, y := i % SIZE, i / SIZE
		for c in 0 ..< 3 {
			e := (want[c] - f32(got[c])) / 2
			if x + 1 < SIZE { err[i + 1][c] += e * 7 / 16 }
			if y + 1 < SIZE {
				if x > 0 { err[i + SIZE - 1][c] += e * 3 / 16 }
				err[i + SIZE][c] += e * 5 / 16
				if x + 1 < SIZE { err[i + SIZE + 1][c] += e / 16 }
			}
		}
	}
	return
}
