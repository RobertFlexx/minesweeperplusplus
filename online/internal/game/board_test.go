package game

import "testing"

func TestLayout(t *testing.T) {
	for d := 0; d < 3; d++ {
		for seed := uint64(1); seed <= 50; seed++ {
			a, b := New(d, seed), New(d, seed)
			n := 0
			for i, c := range a.Cells {
				if c.Mine {
					n++
				}
				if c != b.Cells[i] {
					t.Fatal("nondeterministic board")
				}
				if c.Open && c.Mine {
					t.Fatal("unsafe start")
				}
				count := 0
				for _, j := range a.neighbors(i) {
					if a.Cells[j].Mine {
						count++
					}
				}
				if count != c.Count {
					t.Fatal("bad clue")
				}
				if c.Mine && !c.Flag && a.Visible()[i] != '.' {
					t.Fatal("mine leaked")
				}
			}
			if n != a.Mines {
				t.Fatal("mine count")
			}
			if a.Cells[a.H/2*a.W+a.W/2].Count != 0 {
				t.Fatal("start not clear")
			}
		}
	}
}
func TestReplayAndInvalidMoves(t *testing.T) {
	b := New(0, 123)
	if b.Apply(Move{Cell: -1, Kind: "open"}) == nil {
		t.Fatal("bad index accepted")
	}
	if b.Apply(Move{Cell: 0, Kind: "bad"}) == nil {
		t.Fatal("bad move accepted")
	}
	for i, c := range b.Cells {
		if !c.Mine && !c.Open && b.Phase == "playing" {
			if e := b.Apply(Move{Cell: i, Kind: "open", MS: int64(i)}); e != nil {
				t.Fatal(e)
			}
		}
	}
	if b.Phase != "won" || !Verify(0, 123, b.Moves) {
		t.Fatal("valid replay rejected")
	}
	if Verify(0, 123, b.Moves[:len(b.Moves)-1]) {
		t.Fatal("incomplete replay accepted")
	}
	if b.Apply(Move{Cell: 0, Kind: "flag"}) == nil {
		t.Fatal("finished board mutable")
	}
}
func TestChord(t *testing.T) {
	b := New(1, 456)
	for i, c := range b.Cells {
		if c.Open && c.Count > 0 {
			for _, j := range b.neighbors(i) {
				if b.Cells[j].Mine {
					if e := b.Apply(Move{Cell: j, Kind: "flag"}); e != nil {
						t.Fatal(e)
					}
				}
			}
			before := b.Opened
			_ = b.Apply(Move{Cell: i, Kind: "chord"})
			if b.Phase == "lost" || b.Opened < before {
				t.Fatal("valid chord damaged board")
			}
			return
		}
	}
	t.Fatal("no edge clue")
}

func TestLegacyReplay(t *testing.T) {
	b := newBoard(0, 123, 0)
	for i, c := range b.Cells {
		if !c.Mine && !c.Open && b.Phase == "playing" {
			if e := b.Apply(Move{Cell: i, Kind: "open", MS: int64(i)}); e != nil {
				t.Fatal(e)
			}
		}
	}
	if !VerifyVersion(0, 123, b.Moves, 0) {
		t.Fatal("legacy replay rejected")
	}
	if VerifyVersion(0, 123, b.Moves, 99) {
		t.Fatal("unknown generator accepted")
	}
}

func BenchmarkExpertBoard(b *testing.B) {
	for i := 0; i < b.N; i++ {
		_ = New(2, uint64(i+1))
	}
}

func TestUnchangedAcceptsOnlyUnaffectedMoves(t *testing.T) {
	b := New(1, 789)
	b.Revision = 10
	start := b.Revision
	closed := []int{}
	for i, c := range b.Cells {
		if !c.Open && !c.Mine {
			closed = append(closed, i)
		}
	}
	a, other := closed[0], closed[len(closed)-1]
	if !b.Unchanged(start, a, "open") || b.Unchanged(start-1, a, "open") || b.Unchanged(start+1, a, "open") {
		t.Fatal("revision window")
	}
	if e := b.Apply(Move{Cell: a, Kind: "flag"}); e != nil {
		t.Fatal(e)
	}
	if b.Unchanged(start, a, "flag") {
		t.Fatal("stale toggle of a changed cell accepted")
	}
	if !b.Unchanged(start, other, "flag") {
		t.Fatal("independent cell rejected")
	}
	for i, c := range b.Cells {
		if c.Open && c.Count > 0 {
			for _, n := range b.neighbors(i) {
				if n == a && !b.Unchanged(start, i, "chord") {
					continue
				}
				if n == a {
					t.Fatal("chord next to a changed flag accepted")
				}
			}
		}
	}
}
