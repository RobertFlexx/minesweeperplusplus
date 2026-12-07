package edit

import "core:testing"

@(test)
replace_selection :: proc(t: ^testing.T) {
    n: Number
    set(&n, 1234)
    move(&n, 1)
    move(&n, 3, true)
    testing.expect(t, insert(&n,"9"))
    v, ok := value(&n)
    testing.expect(t, ok && v==194 && n.caret==2 && n.anchor==2)
    testing.expect(t, !insert(&n,"abc"))
    testing.expect(t, !insert(&n,"999"))
    testing.expect(t, n.len==3 && n.caret==2)
    select_all(&n)
    testing.expect(t,insert(&n,"0099"))
    v, ok = value(&n)
    testing.expect(t,ok && v==99)
    move(&n,4)
    move(&n,0,true)
    testing.expect(t,insert(&n,"10"))
    v, ok = value(&n)
    testing.expect(t,ok && v==10)
}

@(test)
erase_and_move :: proc(t: ^testing.T) {
    n: Number
    set(&n, 123)
    move(&n, 1)
    erase(&n,false)
    v, ok := value(&n)
    testing.expect(t, ok && v==13)
    erase(&n,true)
    v, ok = value(&n)
    testing.expect(t, ok && v==3)
    select_all(&n)
    step(&n,-1,false)
    testing.expect(t,n.caret==0 && n.anchor==0)
    erase(&n,true)
    testing.expect(t,n.len==1)
    select_all(&n)
    erase(&n,true)
    _, ok = value(&n)
    testing.expect(t,!ok && n.caret==0)
}
