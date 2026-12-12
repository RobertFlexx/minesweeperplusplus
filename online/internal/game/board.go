package game

import (
	"crypto/sha256"
	"encoding/binary"
	"fmt"
	"sync"
)

// Generator identifies the board generation algorithm used by this build.
const Generator = 2

// MaxMoves caps the number of moves stored for a single game.
const MaxMoves = 2048

type adjacency struct {
	cells [8]int
	n     int
}

type Cell struct {
	Mine, Open, Flag bool
	Count            int
}
type Move struct {
	Cell   int
	Kind   string
	Player string
	MS     int64
}
type Board struct {
	W, H, Mines, Opened, Flags, Revision int
	Cells                                []Cell
	Phase                                string
	Exploded                             int
	Moves                                []Move
	adjacent                             []adjacency
	// move count when each cell last changed, and the stamp being written
	changed []int32
	stamp   int32
}

func next(s *uint64) uint64 {
	if *s == 0 {
		*s = 0x9e3779b97f4a7c15
	}
	*s ^= *s << 13
	*s ^= *s >> 7
	*s ^= *s << 17
	return *s
}
func New(d int, seed uint64) *Board { return newBoard(d, seed, Generator) }

func newBoard(d int, seed uint64, version int) *Board {
	w, h, m := 9, 9, 10
	if d == 1 {
		w, h, m = 16, 16, 40
	}
	if d == 2 {
		w, h, m = 30, 16, 99
	}
	b := &Board{W: w, H: h, Mines: m, Cells: make([]Cell, w*h), Phase: "playing", Exploded: -1, changed: make([]int32, w*h)}
	b.adjacent = adjacencyFor(w, h)
	first := h/2*w + w/2
	var safe [480]bool
	safe[first] = true
	for _, i := range b.neighbors(first) {
		safe[i] = true
	}
	var storage [480]int
	candidates := storage[:0]
	for i := range b.Cells {
		if !safe[i] {
			candidates = append(candidates, i)
		}
	}
	var stream [16]byte
	binary.LittleEndian.PutUint64(stream[:8], seed)
	var counter uint64
	rng := seed
	if version < Generator {
		rng = next(&rng)
	}
	draw := func(n uint64) uint64 {
		if version < Generator {
			return next(&rng) % n
		}
		for {
			binary.LittleEndian.PutUint64(stream[8:], counter)
			counter++
			hash := sha256.Sum256(stream[:])
			v := binary.LittleEndian.Uint64(hash[:8])
			if v >= -n%n {
				return v % n
			}
		}
	}
	for j := 0; j < m; j++ {
		k := j + int(draw(uint64(len(candidates)-j)))
		candidates[j], candidates[k] = candidates[k], candidates[j]
		b.Cells[candidates[j]].Mine = true
	}
	for i := range b.Cells {
		for _, n := range b.neighbors(i) {
			if b.Cells[n].Mine {
				b.Cells[i].Count++
			}
		}
	}
	b.reveal(first)
	return b
}

var adjacencyCache [3]struct {
	once  sync.Once
	table []adjacency
}

func adjacencyFor(w, h int) []adjacency {
	d := 0
	if w == 16 {
		d = 1
	}
	if w == 30 {
		d = 2
	}
	c := &adjacencyCache[d]
	c.once.Do(func() {
		table := make([]adjacency, w*h)
		for i := range table {
			a := &table[i]
			x, y := i%w, i/w
			for dy := -1; dy <= 1; dy++ {
				for dx := -1; dx <= 1; dx++ {
					if dx == 0 && dy == 0 {
						continue
					}
					xx, yy := x+dx, y+dy
					if xx >= 0 && xx < w && yy >= 0 && yy < h {
						a.cells[a.n] = yy*w + xx
						a.n++
					}
				}
			}
		}
		c.table = table
	})
	return c.table
}

func (b *Board) neighbors(i int) []int {
	a := &b.adjacent[i]
	return a.cells[:a.n]
}
func (b *Board) reveal(i int) bool {
	c := &b.Cells[i]
	if c.Open || c.Flag || b.Phase != "playing" {
		return false
	}
	if c.Mine {
		b.Phase = "lost"
		b.Exploded = i
		b.changed[i] = b.stamp
		return true
	}
	c.Open = true
	b.Opened++
	b.changed[i] = b.stamp
	var queue [480]int
	queue[0] = i
	head, tail := 0, 1
	for head < tail {
		j := queue[head]
		head++
		if b.Cells[j].Count != 0 {
			continue
		}
		for _, n := range b.neighbors(j) {
			v := &b.Cells[n]
			if !v.Open && !v.Mine && !v.Flag {
				v.Open = true
				b.Opened++
				b.changed[n] = b.stamp
				queue[tail] = n
				tail++
			}
		}
	}
	return true
}
func (b *Board) Apply(m Move) error {
	if b.Phase != "playing" || m.Cell < 0 || m.Cell >= len(b.Cells) {
		return fmt.Errorf("Move unavailable")
	}
	if len(b.Moves) >= MaxMoves {
		return fmt.Errorf("Move limit reached")
	}
	c := &b.Cells[m.Cell]
	changed := false
	b.stamp = int32(len(b.Moves) + 1)
	switch m.Kind {
	case "open":
		changed = b.reveal(m.Cell)
	case "flag":
		if !c.Open {
			c.Flag = !c.Flag
			b.changed[m.Cell] = b.stamp
			if c.Flag {
				b.Flags++
			} else {
				b.Flags--
			}
			changed = true
		}
	case "chord":
		if c.Open && c.Count > 0 {
			ns := b.neighbors(m.Cell)
			f := 0
			for _, n := range ns {
				if b.Cells[n].Flag {
					f++
				}
			}
			if f == c.Count {
				for _, n := range ns {
					if b.Cells[n].Mine && !b.Cells[n].Flag {
						changed = b.reveal(n)
						break
					}
				}
				if b.Phase == "playing" {
					for _, n := range ns {
						if b.reveal(n) {
							changed = true
						}
					}
				}
			}
		}
	default:
		return fmt.Errorf("Unknown move")
	}
	if !changed {
		return fmt.Errorf("No change")
	}
	if b.Phase == "playing" && b.Opened == len(b.Cells)-b.Mines {
		b.Phase = "won"
		b.Flags = b.Mines
		for i := range b.Cells {
			if b.Cells[i].Mine && !b.Cells[i].Flag {
				b.Cells[i].Flag = true
				b.changed[i] = b.stamp
			}
		}
	}
	b.Revision++
	b.Moves = append(b.Moves, m)
	return nil
}

// Unchanged reports whether nothing a move reads has changed since revision rev,
// so clicks on a shared board at the same time can both land.
func (b *Board) Unchanged(rev, cell int, kind string) bool {
	return b.UnchangedSince(rev, cell, kind, len(b.Moves))
}

// UnchangedSince is Unchanged for a batch: changes after the first own moves are
// the client's own clicks.
func (b *Board) UnchangedSince(rev, cell int, kind string, own int) bool {
	seen := rev - (b.Revision - len(b.Moves))
	if b.changed == nil || seen < 0 || seen > len(b.Moves) || cell < 0 || cell >= len(b.Cells) {
		return false
	}
	known := func(c int) bool {
		v := int(b.changed[c])
		return v <= seen || v > own
	}
	if !known(cell) {
		return false
	}
	if kind == "chord" {
		for _, n := range b.neighbors(cell) {
			if !known(n) {
				return false
			}
		}
	}
	return true
}
func (b *Board) Visible() string {
	out := make([]byte, len(b.Cells))
	for i, c := range b.Cells {
		switch {
		case i == b.Exploded:
			out[i] = 'X'
		case c.Open:
			out[i] = byte('0' + c.Count)
		case c.Flag:
			out[i] = 'F'
		default:
			out[i] = '.'
		}
	}
	return string(out)
}
func Verify(d int, seed uint64, moves []Move) bool {
	return VerifyVersion(d, seed, moves, Generator)
}

func VerifyVersion(d int, seed uint64, moves []Move, version int) bool {
	if d < 0 || d > 2 || (version != 0 && version != 1 && version != Generator) || len(moves) > MaxMoves {
		return false
	}
	b := newBoard(d, seed, version)
	var last int64
	for _, m := range moves {
		if m.MS < last || b.Apply(m) != nil {
			return false
		}
		last = m.MS
	}
	return b.Phase == "won"
}
