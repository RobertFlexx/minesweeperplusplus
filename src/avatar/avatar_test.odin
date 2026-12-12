package avatar

import "core:testing"

@(test)
round_trip :: proc(t: ^testing.T) {
	p: Pixels
	for i in 0 ..< PIXELS { p[i] = u8(i * 7) }
	buf: [HEX_LEN]u8
	s := encode(&p, &buf)
	q: Pixels
	testing.expect(t, decode(s, &q) && q == p)
	testing.expect(t, !decode(s[:HEX_LEN - 2], &q))
	bad := buf
	bad[3] = 'G'
	testing.expect(t, !decode(string(bad[:]), &q) && q == p)
	bad[3] = 'A'
	testing.expect(t, !decode(string(bad[:]), &q))
}

@(test)
colors :: proc(t: ^testing.T) {
	for v in 0 ..< 256 {
		c := rgb(u8(v))
		testing.expect(t, pack(c[0], c[1], c[2]) == u8(v))
	}
	testing.expect(
		t,
		pack(255, 255, 255) == SILHOUETTE && pack(146, 146, 170) == BACKDROP && pack(0, 0, 0) == 0,
	)
	testing.expect(t, pack(192, 192, 192) == BACKGROUND)
}

@(test)
default_look :: proc(t: ^testing.T) {
	p := default_picture()
	testing.expect(t, p == default_picture())
	person := 0
	for y in 0 ..< SIZE {
		for x in 0 ..< SIZE {
			testing.expect(t, p[y * SIZE + x] == p[y * SIZE + SIZE - 1 - x])
			if p[y * SIZE + x] == SILHOUETTE { person += 1 }
		}
	}
	// head at the top centre, shoulders across the bottom, corners empty
	testing.expect(t, p[12 * SIZE + 16] == SILHOUETTE && p[31 * SIZE + 16] == SILHOUETTE)
	testing.expect(t, p[0] == BACKDROP && p[31 * SIZE] == BACKDROP && p[2 * SIZE + 16] == BACKDROP)
	testing.expect(t, person > PIXELS / 5 && person < PIXELS / 2)
}

@(test)
dithering :: proc(t: ^testing.T) {
	rgba: [PIXELS * 4]u8
	for i in 0 ..< PIXELS { rgba[i * 4], rgba[i * 4 + 1], rgba[i * 4 + 2], rgba[i * 4 + 3] = 255, 0, 0, 255 }
	p := quantize(rgba[:])
	for v in p { testing.expect(t, v == pack(255, 0, 0)) }
	// a colour between two levels averages out close to it
	for i in 0 ..< PIXELS { rgba[i * 4], rgba[i * 4 + 1], rgba[i * 4 + 2] = 128, 128, 128 }
	p = quantize(rgba[:])
	sum := 0
	for v in p { sum += int(rgb(v)[0]) }
	testing.expect(t, abs(sum / PIXELS - 128) <= 4)
	rgba[3] = 0
	testing.expect(t, quantize(rgba[:])[0] == BACKGROUND)
}
