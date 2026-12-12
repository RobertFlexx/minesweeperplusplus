package field

MAX_W :: 40
MAX_H :: 24
CAP :: MAX_W * MAX_H
Mode :: enum {
	Classic,
	Logic,
	Daily,
	Blitz,
	Wrap,
	Three_Lives,
	Practice,
	Minefield,
	No_Flags,
	Old_School,
}
Difficulty :: enum {
	Beginner,
	Intermediate,
	Expert,
	Custom,
}
Phase :: enum {
	Ready,
	Playing,
	Won,
	Lost,
}
Mark :: enum {
	None,
	Flag,
	Question,
}
Cell :: struct {
	mine, open, hit: bool,
	count:           u8,
	mark:            Mark,
}
Game :: struct {
	cells:                            [CAP]Cell,
	w, h, mines, opened, flags, hits: int,
	mode:                             Mode,
	difficulty:                       Difficulty,
	phase:                            Phase,
	placed:                           bool,
	seed:                             u64,
	first, exploded:                  int,
	elapsed:                          f64,
	questions, assisted:              bool,
}
Neighbors :: struct {
	ids: [8]int,
	n:   int,
}

preset :: proc(d: Difficulty) -> (w, h, mines: int) {
	switch d {
	case .Beginner:
		return 9, 9, 10
	case .Intermediate:
		return 16, 16, 40
	case .Expert:
		return 30, 16, 99
	case .Custom:
		return 16, 16, 40
	}
	return 9, 9, 10
}

reset :: proc(g: ^Game, w, h, mines: int, mode: Mode, d: Difficulty, seed: u64, questions: bool) {
	ww := clamp(w, 9, MAX_W)
	hh := clamp(h, 9, MAX_H)
	mm := clamp(mines, 1, ww * hh - 9)
	g^ = Game {
		w          = ww,
		h          = hh,
		mines      = mm,
		mode       = mode,
		difficulty = d,
		seed       = seed,
		first      = -1,
		exploded   = -1,
		questions  = questions,
	}
}

neighbors :: proc(g: ^Game, i: int) -> Neighbors {
	ns: Neighbors
	x, y := i % g.w, i / g.w
	for dy in -1 ..= 1 {
		for dx in -1 ..= 1 {
			if dx == 0 && dy == 0 { continue }
			xx, yy := x + dx, y + dy
			if g.mode == .Wrap {
				xx = (xx + g.w) % g.w
				yy = (yy + g.h) % g.h
			}
			if xx < 0 || yy < 0 || xx >= g.w || yy >= g.h { continue }
			ns.ids[ns.n] = yy * g.w + xx
			ns.n += 1
		}
	}
	return ns
}

check_win :: proc(g: ^Game) {
	if g.phase != .Playing || g.opened != g.w * g.h - g.mines { return }
	g.phase = .Won
	for i in 0 ..< g.w * g.h { if g.cells[i].mine { g.cells[i].mark = .Flag } }
	g.flags = g.mines
}

reveal :: proc(g: ^Game, i: int) -> bool {
	if i < 0 || i >= g.w * g.h || g.phase == .Won || g.phase == .Lost { return false }
	if g.cells[i].open || g.cells[i].mark == .Flag { return false }
	if !g.placed {
		if g.mode == .Daily && i != (g.h / 2) * g.w + g.w / 2 { return false }
		if !place(g, i) { return false }
	}
	if g.cells[i].mine {
		g.cells[i].hit = true
		g.hits += 1
		if g.mode == .Three_Lives && g.hits < 3 {
			g.cells[i].mark = .Flag; g.flags += 1
		} else {
			g.exploded = i; g.phase = .Lost
		}
		return true
	}
	q: [CAP]int
	head, tail := 0, 1
	q[0] = i
	g.cells[i].open = true; g.cells[i].mark = .None; g.opened += 1
	for head < tail {
		k := q[head]; head += 1
		if g.cells[k].count != 0 { continue }
		ns := neighbors(g, k)
		for j in 0 ..< ns.n {
			v := ns.ids[j]
			c := &g.cells[v]
			if c.open || c.mine || c.mark == .Flag { continue }
			c.open = true; c.mark = .None; g.opened += 1
			q[tail] = v; tail += 1
		}
	}
	check_win(g)
	return true
}

mark :: proc(g: ^Game, i: int) {
	if g.mode == .No_Flags { return }
	if i < 0 || i >= g.w * g.h || g.phase == .Won || g.phase == .Lost { return }
	c := &g.cells[i]
	if c.open || c.hit { return }
	switch c.mark {
	case .None:
		c.mark = .Flag; g.flags += 1
	case .Flag:
		g.flags -= 1
		c.mark = .Question if g.questions else .None
	case .Question:
		c.mark = .None
	}
}

chord :: proc(g: ^Game, i: int) {
	if i < 0 || i >= g.w * g.h || g.phase != .Playing || !g.cells[i].open || g.cells[i].count == 0 { return }
	ns := neighbors(g, i)
	flags := 0
	for j in 0 ..< ns.n { if g.cells[ns.ids[j]].mark == .Flag { flags += 1 } }
	if flags != int(g.cells[i].count) { return }
	// check mines before opening safe cells
	for j in 0 ..< ns.n {
		v := ns.ids[j]
		if g.cells[v].mine && g.cells[v].mark != .Flag { _ = reveal(g, v) }
		if g.phase == .Lost { return }
	}
	for j in 0 ..< ns.n { _ = reveal(g, ns.ids[j]) }
}

hint :: proc(g: ^Game) -> bool {
	if g.mode != .Practice || g.phase == .Won || g.phase == .Lost { return false }
	if !g.placed {
		g.assisted = true
		i := (g.h / 2) * g.w + g.w / 2
		if g.cells[i].mark == .Flag { g.cells[i].mark = .None; g.flags -= 1 }
		return reveal(g, i)
	}
	for i in 0 ..< g.w * g.h {
		c := &g.cells[i]
		if !c.mine && !c.open {
			if c.mark == .Flag { c.mark = .None; g.flags -= 1 }
			g.assisted = true
			return reveal(g, i)
		}
	}
	return false
}

blitz_limit :: proc(g: ^Game) -> int { return max(30, g.mines * 3) }
advance :: proc(g: ^Game, dt: f64) {
	if g.phase != .Playing { return }
	g.elapsed += max(dt, 0)
	if g.mode == .Blitz && g.elapsed >= f64(blitz_limit(g)) {
		g.elapsed = f64(blitz_limit(g)); g.phase = .Lost
	}
}

// 3BV: openings plus the numbers not next to one
bbbv :: proc(g: ^Game) -> int {
	seen: [CAP]bool
	q: [CAP]int
	n := 0
	for i in 0 ..< g.w * g.h {
		if g.cells[i].mine || g.cells[i].count != 0 || seen[i] { continue }
		n += 1
		head, tail := 0, 1
		q[0] = i; seen[i] = true
		for head < tail {
			k := q[head]; head += 1
			if g.cells[k].count != 0 { continue }
			ns := neighbors(g, k)
			for j in 0 ..< ns.n {
				v := ns.ids[j]
				if !seen[v] && !g.cells[v].mine { seen[v] = true; q[tail] = v; tail += 1 }
			}
		}
	}
	for i in 0 ..< g.w * g.h { if !g.cells[i].mine && !seen[i] { n += 1 } }
	return n
}
