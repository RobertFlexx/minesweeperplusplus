package edit

Capacity :: 4

Number :: struct {
    data: [Capacity]u8,
    len, caret, anchor: int,
}

value :: proc(n: ^Number) -> (int, bool) {
    if n.len == 0 { return 0, false }
    v := 0
    for c in n.data[:n.len] { v = v*10 + int(c-'0') }
    return v, true
}

set :: proc(n: ^Number, v: int) {
    n^ = Number{}
    number := clamp(v, 0, 9999)
    rev: [Capacity]u8
    for {
        rev[n.len] = u8(number%10) + '0'
        n.len += 1
        number /= 10
        if number == 0 { break }
    }
    for i in 0..<n.len { n.data[i] = rev[n.len-1-i] }
    n.caret, n.anchor = n.len, n.len
}

selection :: proc(n: ^Number) -> (int, int) {
    return min(n.anchor,n.caret), max(n.anchor,n.caret)
}

move :: proc(n: ^Number, pos: int, extend: bool = false) {
    n.caret = clamp(pos,0,n.len)
    if !extend { n.anchor = n.caret }
}

select_all :: proc(n: ^Number) { n.anchor, n.caret = 0, n.len }

// reject partial inserts
insert :: proc(n: ^Number, s: string) -> bool {
    lo, hi := selection(n)
    if n.len-(hi-lo)+len(s) > Capacity { return false }
    for c in s { if c < '0' || c > '9' { return false } }
    next: [Capacity]u8
    for i in 0..<lo { next[i] = n.data[i] }
    for i in 0..<len(s) { next[lo+i] = s[i] }
    for i in hi..<n.len { next[lo+len(s)+i-hi] = n.data[i] }
    n.data = next
    n.len += len(s)-(hi-lo)
    move(n,lo+len(s))
    return true
}

erase :: proc(n: ^Number, backward: bool) {
    if n.caret == n.anchor {
        n.anchor = clamp(n.caret+(-1 if backward else 1),0,n.len)
    }
    _ = insert(n, "")
}

step :: proc(n: ^Number, delta: int, extend: bool) {
    lo, hi := selection(n)
    if !extend && lo != hi {
        move(n,lo if delta<0 else hi)
    } else {
        move(n,n.caret+delta,extend)
    }
}
