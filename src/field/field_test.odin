package field

import "core:testing"

@(test)
first_click_and_counts :: proc(t: ^testing.T) {
	for d in ([3]Difficulty{.Beginner, .Intermediate, .Expert}) {
		w, h, m := preset(d)
		for seed in 1 ..= 32 {
			g: Game
			reset(&g, w, h, m, .Classic, d, u64(seed), true)
			first := seed % (w * h)
			testing.expect(t, reveal(&g, first))
			testing.expect(t, g.cells[first].open && g.cells[first].count == 0)
			ns := neighbors(&g, first)
			for j in 0 ..< ns.n { testing.expect(t, !g.cells[ns.ids[j]].mine) }
			mines, opened := 0, 0
			for i in 0 ..< w * h {
				if g.cells[i].mine { mines += 1 }
				if g.cells[i].open { opened += 1 }
				nn := neighbors(&g, i); count := 0
				for j in 0 ..< nn.n { if g.cells[nn.ids[j]].mine { count += 1 } }
				testing.expect(t, count == int(g.cells[i].count))
			}
			testing.expect(t, mines == m && opened == g.opened)
		}
	}
}

@(test)
wraparound :: proc(t: ^testing.T) {
	g: Game
	reset(&g, 9, 9, 10, .Wrap, .Beginner, 2, true)
	ns := neighbors(&g, 0)
	testing.expect(t, ns.n == 8)
	corner, far_edge := false, false
	for j in 0 ..< ns.n {
		if ns.ids[j] == 80 { corner = true }
		if ns.ids[j] == 8 { far_edge = true }
	}
	testing.expect(t, corner && far_edge)
	testing.expect(t, reveal(&g, 0))
	testing.expect(t, g.cells[0].count == 0)
	testing.expect(t, !g.cells[80].mine)
}

@(test)
flags_questions :: proc(t: ^testing.T) {
	g: Game
	reset(&g, 9, 9, 10, .Classic, .Beginner, 3, true)
	mark(&g, 0)
	testing.expect(t, g.flags == 1 && g.cells[0].mark == .Flag)
	testing.expect(t, !reveal(&g, 0) && !g.placed)
	mark(&g, 0)
	testing.expect(t, g.flags == 0 && g.cells[0].mark == .Question)
	mark(&g, 0)
	testing.expect(t, g.cells[0].mark == .None)
	g.questions = false
	mark(&g, 0); mark(&g, 0)
	testing.expect(t, g.cells[0].mark == .None && g.flags == 0)
}

@(test)
determinism_and_daily :: proc(t: ^testing.T) {
	seed := daily_seed(20000)
	testing.expect(t, seed == (u64(20000) ~ 0x4d494e45532b2b))
	a, b: Game
	reset(&a, 16, 16, 40, .Daily, .Intermediate, seed, true)
	reset(&b, 16, 16, 40, .Daily, .Intermediate, seed, true)
	testing.expect(t, !reveal(&a, 0) && !a.placed)
	first := (a.h / 2) * a.w + a.w / 2
	testing.expect(t, reveal(&a, first) && reveal(&b, first))
	for i in 0 ..< a.w * a.h { testing.expect(t, a.cells[i].mine == b.cells[i].mine && a.cells[i].count == b.cells[i].count) }
}

@(test)
winning_and_losing :: proc(t: ^testing.T) {
	g: Game
	reset(&g, 9, 9, 10, .Classic, .Beginner, 77, true)
	testing.expect(t, reveal(&g, 40))
	for i in 0 ..< 81 { if !g.cells[i].mine { _ = reveal(&g, i) } }
	testing.expect(t, g.phase == .Won && g.flags == 10 && g.opened == 71)
	reset(&g, 9, 9, 10, .Classic, .Beginner, 77, true)
	_ = reveal(&g, 40)
	for i in 0 ..< 81 { if g.cells[i].mine { _ = reveal(&g, i); testing.expect(t, g.exploded == i); break } }
	testing.expect(t, g.phase == .Lost)
}

@(test)
three_lives_and_blitz :: proc(t: ^testing.T) {
	g: Game
	reset(&g, 9, 9, 10, .Three_Lives, .Beginner, 7, true)
	_ = reveal(&g, 40)
	for i in 0 ..< 81 {
		if g.cells[i].mine {
			_ = reveal(&g, i)
			if g.hits <
			   3 { testing.expect(t, g.phase == .Playing && g.cells[i].hit && g.cells[i].mark == .Flag) }
			if g.hits == 3 { break }
		}
	}
	testing.expect(t, g.phase == .Lost && g.hits == 3)
	reset(&g, 9, 9, 10, .Blitz, .Beginner, 8, true)
	_ = reveal(&g, 40)
	advance(&g, 29)
	testing.expect(t, g.phase == .Playing)
	advance(&g, 1)
	testing.expect(t, g.phase == .Lost && g.elapsed == 30)
}

@(test)
logic_and_practice :: proc(t: ^testing.T) {
	g: Game
	for seed in 1 ..= 10 {
		reset(&g, 9, 9, 10, .Logic, .Beginner, u64(seed), true)
		ok := reveal(&g, 40)
		testing.expect(t, ok)
		if ok { testing.expect(t, solvable(&g, 40)) }
	}
	reset(&g, 9, 9, 10, .Practice, .Beginner, 9, true)
	testing.expect(t, hint(&g) && g.assisted)
	for _ in 0 ..< 81 { _ = hint(&g) }
	testing.expect(t, g.phase == .Won)
}

@(test)
chord_correct_and_incorrect :: proc(t: ^testing.T) {
	g: Game
	reset(&g, 9, 9, 1, .Classic, .Beginner, 1, true)
	g.placed = true; g.phase = .Playing; g.cells[0].mine = true
	for i in ([3]int{1, 9, 10}) { g.cells[i].count = 1 }
	g.cells[10].open = true; g.opened = 1
	mark(&g, 0); chord(&g, 10)
	testing.expect(t, g.phase == .Won && g.opened == 80)
	reset(&g, 9, 9, 1, .Classic, .Beginner, 1, true)
	g.placed = true; g.phase = .Playing; g.cells[0].mine = true
	for i in ([3]int{1, 9, 10}) { g.cells[i].count = 1 }
	g.cells[10].open = true; g.opened = 1
	mark(&g, 1); chord(&g, 10)
	testing.expect(t, g.phase == .Lost && g.exploded == 0)
}

@(test)
max_board_and_dense_layout :: proc(t: ^testing.T) {
	g: Game
	reset(&g, 40, 24, 951, .Classic, .Custom, 3, true)
	testing.expect(t, reveal(&g, 20 + 12 * 40))
	count := 0
	for i in 0 ..< 960 { if g.cells[i].mine { count += 1 } }
	testing.expect(t, count == 951 && g.phase == .Won && g.opened == 9)
}

@(test)
extra_modes :: proc(t: ^testing.T) {
	g: Game
	reset(&g, 9, 9, 10, .No_Flags, .Beginner, 44, true)
	mark(&g, 0)
	testing.expect(t, g.flags == 0 && g.cells[0].mark == .None)
	_ = reveal(&g, 40)
	for i in 0 ..< 81 { if !g.cells[i].mine { _ = reveal(&g, i) } }
	testing.expect(t, g.phase == .Won)
	has_clue := false
	for seed in 1 ..= 32 {
		reset(&g, 9, 9, 10, .Old_School, .Beginner, u64(seed), true)
		testing.expect(t, reveal(&g, 40) && !g.cells[40].mine)
		if g.cells[40].count > 0 { has_clue = true }
	}
	testing.expect(t, has_clue)
}

@(test)
three_bv :: proc(t: ^testing.T) {
	g: Game
	reset(&g, 9, 9, 2, .Classic, .Beginner, 1, true)
	set :: proc(g: ^Game, mines: []int) {
		for i in 0 ..< g.w * g.h { g.cells[i] = {} }
		for m in mines { g.cells[m].mine = true }
		for i in 0 ..< g.w * g.h {
			ns := neighbors(g, i)
			for j in 0 ..< ns.n { if g.cells[ns.ids[j]].mine { g.cells[i].count += 1 } }
		}
	}
	// one mine in a corner: a single opening clears everything
	set(&g, {0})
	testing.expect(t, bbbv(&g) == 1)
	// the cell between two corner-row mines touches no opening
	set(&g, {0, 2})
	testing.expect(t, bbbv(&g) == 2)
}
