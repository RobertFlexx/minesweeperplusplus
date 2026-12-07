package field

// 0 unknown, 1 safe, 2 mine
solver_open :: proc(g: ^Game, known: ^[CAP]u8, i: int) -> bool {
    if known^[i] != 0 { return false }
    if g.cells[i].mine { return false }
    q: [CAP]int
    head, tail := 0, 1
    q[0] = i
    known^[i] = 1
    for head < tail {
        k := q[head]; head += 1
        if g.cells[k].count != 0 { continue }
        ns := neighbors(g, k)
        for j in 0..<ns.n {
            v := ns.ids[j]
            if known^[v] == 0 && !g.cells[v].mine {
                known^[v] = 1; q[tail] = v; tail += 1
            }
        }
    }
    return true
}

Constraint :: struct { ids: [8]int, n, mines: int }
constraint :: proc(g: ^Game, known: ^[CAP]u8, i: int) -> Constraint {
    c := Constraint{mines=int(g.cells[i].count)}
    ns := neighbors(g, i)
    for j in 0..<ns.n {
        v := ns.ids[j]
        if known^[v] == 2 { c.mines -= 1 }
        if known^[v] == 0 { c.ids[c.n] = v; c.n += 1 }
    }
    return c
}

contains :: proc(c: Constraint, id: int) -> bool {
    for j in 0..<c.n { if c.ids[j] == id { return true } }
    return false
}

solvable :: proc(g: ^Game, first: int) -> bool {
    known: [CAP]u8
    _ = solver_open(g, &known, first)
    total := g.w*g.h
    for {
        progress := false
        for i in 0..<total {
            if known[i] != 1 { continue }
            c := constraint(g, &known, i)
            if c.n == 0 { continue }
            if c.mines == 0 || c.mines == c.n {
                for j in 0..<c.n {
                    v := c.ids[j]
                    if known[v] != 0 { continue }
                    if c.mines == 0 {
                        if solver_open(g, &known, v) { progress = true }
                    } else { known[v] = 2; progress = true }
                }
            }
        }
        if progress { continue }
        // if A is a subset of B, check B - A
        subset_loop: for i in 0..<total {
            if known[i] != 1 { continue }
            a := constraint(g, &known, i)
            if a.n == 0 { continue }
            x, y := i%g.w, i/g.w
            for dy in -2..=2 {
                for dx in -2..=2 {
                    xx, yy := x+dx, y+dy
                    if xx < 0 || yy < 0 || xx >= g.w || yy >= g.h { continue }
                    k := yy*g.w+xx
                    if k == i || known[k] != 1 { continue }
                    b := constraint(g, &known, k)
                    if b.n <= a.n { continue }
                    subset := true
                    for j in 0..<a.n { if !contains(b, a.ids[j]) { subset = false; break } }
                    if !subset { continue }
                    rem := b.mines-a.mines
                    if rem != 0 && rem != b.n-a.n { continue }
                    for j in 0..<b.n {
                        v := b.ids[j]
                        if contains(a, v) || known[v] != 0 { continue }
                        if rem == 0 {
                            if solver_open(g, &known, v) { progress = true }
                        } else { known[v] = 2; progress = true }
                    }
                    if progress { break subset_loop }
                }
            }
        }
        if progress { continue }
        safe_count, mine_count, unknown := 0, 0, 0
        for i in 0..<total {
            switch known[i] {
            case 0: unknown += 1
            case 1: safe_count += 1
            case 2: mine_count += 1
            }
        }
        if safe_count == total-g.mines { return true }
        if mine_count == g.mines && unknown > 0 {
            for i in 0..<total { if known[i] == 0 { _ = solver_open(g, &known, i) } }
            return true
        }
        return false
    }
}

