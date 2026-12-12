package service

import (
	"fmt"
	"math"
	"sort"
	"time"
)

const (
	startElo = 1200
	minElo   = 100
	// history kept; records and ratings live on Player
	maxMatches = 10000
	// rated games per pair per UTC day, against farming with a second account
	maxPairGames = 5
)

func ratedMode(m string) bool { return m == "race" || m == "duel" || m == "survival" }

func (p Player) rating() int {
	if p.Elo == 0 {
		return startElo
	}
	return p.Elo
}

func (r *Room) unsaved() bool { return !r.Saved && (len(r.Scores) > 0 || r.Match != nil) }

// progress is 0-100; survival counts its three stages.
func (r *Room) progress(n string) int {
	if v, ok := r.Left[n]; ok {
		return v
	}
	b := r.Boards[n]
	if b == nil {
		return 0
	}
	v := b.Opened * 100 / (len(b.Cells) - b.Mines)
	if r.Mode == "survival" {
		level := len(r.Stages[n])
		if level >= 3 {
			return 100
		}
		v = (level*100 + v) / 3
	}
	return v
}

func (s *Service) end(r *Room, winner string) {
	r.Phase, r.Winner, r.Ended = "ended", winner, s.now()
	s.recordMatch(r)
}

// recordMatch builds the result; persistScores saves it with the scores.
func (s *Service) recordMatch(r *Room) {
	if len(r.Roster) == 0 || r.Match != nil {
		return
	}
	team := r.Mode == "coop" || r.Mode == "relay"
	solo := r.Mode == "ranked" || r.Mode == "daily"
	m := Match{Time: s.now().Unix(), Mode: r.Mode, Difficulty: r.Difficulty, MS: max(0, r.Ended.Sub(r.Started).Milliseconds())}
	m.Rated = r.Rated && ratedMode(r.Mode) && len(r.Roster) >= 2
	m.Ranked = m.Rated || solo
	for _, n := range r.Roster {
		e := MatchPlayer{Name: n, Progress: r.progress(n)}
		_, e.Left = r.Left[n]
		e.Won = !e.Left && (r.Winner == n || (team && r.Winner == "Team"))
		e.Void = team && r.Winner == "Abandoned" && !e.Left
		m.Players = append(m.Players, e)
	}
	// Winners first, then by progress; players who left come last.
	rank := func(e MatchPlayer) (int, int) {
		switch {
		case e.Won:
			return 0, -e.Progress
		case e.Left:
			return 2, -e.Progress
		}
		return 1, -e.Progress
	}
	sort.SliceStable(m.Players, func(i, j int) bool {
		ai, aj := rank(m.Players[i])
		bi, bj := rank(m.Players[j])
		return ai < bi || (ai == bi && aj < bj)
	})
	for i := range m.Players {
		m.Players[i].Place = i + 1
		if i > 0 {
			a1, a2 := rank(m.Players[i-1])
			b1, b2 := rank(m.Players[i])
			if a1 == b1 && a2 == b2 {
				m.Players[i].Place = m.Players[i-1].Place
			}
		}
	}
	if m.Rated {
		s.rate(&m)
	}
	r.Match = &m
}

func pairKey(a, b string) string {
	if a > b {
		a, b = b, a
	}
	return a + "|" + b
}

// rate scores a multiplayer game as a result against every other player, by place.
func (s *Service) rate(m *Match) {
	day := time.Unix(m.Time, 0).UTC().Truncate(24 * time.Hour).Unix()
	pairs := map[string]int{}
	for i := len(s.data.Matches) - 1; i >= 0 && s.data.Matches[i].Time >= day; i-- {
		if past := s.data.Matches[i]; past.Rated {
			for a := range past.Players {
				for b := a + 1; b < len(past.Players); b++ {
					pairs[pairKey(past.Players[a].Name, past.Players[b].Name)]++
				}
			}
		}
	}
	n := len(m.Players)
	k := make([]float64, n)
	for i := range m.Players {
		p := s.data.Players[m.Players[i].Name]
		m.Players[i].Elo = p.rating()
		// provisional players move faster
		k[i] = 24
		if p.Rated < 20 {
			k[i] = 40
		}
	}
	for i := 0; i < n; i++ {
		sum := 0.0
		for j := 0; j < n; j++ {
			if i == j || pairs[pairKey(m.Players[i].Name, m.Players[j].Name)] >= maxPairGames {
				continue
			}
			expect := 1 / (1 + math.Pow(10, float64(m.Players[j].Elo-m.Players[i].Elo)/400))
			actual := 0.5
			if m.Players[i].Place < m.Players[j].Place {
				actual = 1
			} else if m.Players[i].Place > m.Players[j].Place {
				actual = 0
			}
			sum += actual - expect
		}
		m.Players[i].Delta = int(math.Round(k[i] / float64(n-1) * sum))
	}
}

// persistScores saves scores, match and records together, retrying on failure.
func (s *Service) persistScores(r *Room) {
	if !r.unsaved() || s.now().Before(r.NextSave) {
		return
	}
	tx := transaction{Accounts: map[string]Account{}, Scores: r.Scores, Day: s.now().UTC().Format("2006-01-02")}
	for _, v := range r.Scores {
		if v.Mode == "daily" {
			a := s.data.Accounts[v.Name]
			if a.DailyComplete < v.Day {
				a.DailyComplete = v.Day
				tx.Accounts[v.Name] = a
			}
		}
	}
	if m := r.Match; m != nil {
		tx.Matches = []Match{*m}
		tx.Players = map[string]Player{}
		for _, e := range m.Players {
			if e.Void {
				continue
			}
			p := s.data.Players[e.Name]
			switch {
			case m.Ranked && e.Won:
				p.RankedWins++
			case m.Ranked:
				p.RankedLosses++
			case e.Won:
				p.CasualWins++
			default:
				p.CasualLosses++
			}
			if m.Rated {
				p.Elo = max(minElo, p.rating()+e.Delta)
				p.Peak = max(p.Peak, p.Elo)
				p.Rated++
			}
			tx.Players[e.Name] = p
		}
	}
	if s.commit(tx) != nil {
		r.NextSave = s.now().Add(5 * time.Second)
		return
	}
	r.Saved = true
}

func signed(v int) string { return fmt.Sprintf("%+d", v) }
