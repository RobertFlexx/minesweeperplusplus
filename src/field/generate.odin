package field

// keep daily seeds stable
daily_seed :: proc(day: u32) -> u64 { return u64(day) ~ 0x4d494e45532b2b }

next_random :: proc(s: ^u64) -> u64 {
    if s^ == 0 { s^ = 0x9e3779b97f4a7c15 }
    s^ ~= s^ << 13
    s^ ~= s^ >> 7
    s^ ~= s^ << 17
    return s^
}

layout :: proc(g: ^Game, first: int, seed: u64) {
    safe: [CAP]bool
    safe[first] = true
    ns := neighbors(g, first)
    if g.mode != .Old_School { for j in 0..<ns.n { safe[ns.ids[j]] = true } }
    candidates: [CAP]int
    count := 0
    for i in 0..<g.w*g.h {
        g.cells[i].mine = false
        g.cells[i].count = 0
        if !safe[i] { candidates[count] = i; count += 1 }
    }
    rng := seed
    for j in 0..<g.mines {
        k := j + int(next_random(&rng) % u64(count-j))
        candidates[j], candidates[k] = candidates[k], candidates[j]
        g.cells[candidates[j]].mine = true
    }
    for i in 0..<g.w*g.h {
        ns2 := neighbors(g, i)
        for j in 0..<ns2.n { if g.cells[ns2.ids[j]].mine { g.cells[i].count += 1 } }
    }
}

place :: proc(g: ^Game, first: int) -> bool {
    rng := g.seed
    tries := 1
    if g.mode == .Logic { tries = 400 }
    for _ in 0..<tries {
        layout(g, first, next_random(&rng))
        if g.mode != .Logic || solvable(g, first) {
            g.placed = true; g.first = first; g.phase = .Playing
            return true
        }
    }
    g.seed = rng
    // no solvable board found
    for i in 0..<g.w*g.h { g.cells[i].mine = false; g.cells[i].count = 0 }
    return false
}

