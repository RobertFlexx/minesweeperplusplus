package service

import "sort"

type category struct {
	mode, day             string
	difficulty, generator int
}
type rankedScore struct {
	score   Score
	rank    int
	current bool
}

// Retain the leading scores in each category before spending space on history.
func retainScores(scores []Score, today string) []Score {
	groups := make(map[category][]Score)
	for _, s := range scores {
		k := category{mode: s.Mode, difficulty: s.Difficulty}
		if s.Mode == "daily" {
			k.day = s.Day
			k.generator = s.Generator
		}
		groups[k] = append(groups[k], s)
	}
	ordered := make([]rankedScore, 0, len(scores))
	for k, g := range groups {
		sort.Slice(g, func(i, j int) bool {
			if g[i].MS != g[j].MS {
				return g[i].MS < g[j].MS
			}
			return g[i].Name < g[j].Name
		})
		for i, s := range g {
			ordered = append(ordered, rankedScore{s, i, k.day == "" || k.day == today})
		}
	}
	sort.Slice(ordered, func(i, j int) bool {
		a, b := ordered[i], ordered[j]
		if a.current != b.current {
			return a.current
		}
		if a.rank != b.rank {
			return a.rank < b.rank
		}
		if a.score.Day != b.score.Day {
			return a.score.Day > b.score.Day
		}
		if a.score.Mode != b.score.Mode {
			return a.score.Mode < b.score.Mode
		}
		if a.score.Difficulty != b.score.Difficulty {
			return a.score.Difficulty < b.score.Difficulty
		}
		if a.score.Generator != b.score.Generator {
			return a.score.Generator > b.score.Generator
		}
		return a.score.Name < b.score.Name
	})
	result := make([]Score, 0, min(maxScores, len(ordered)))
	used := 0
	for _, r := range ordered[:min(maxScores, len(ordered))] {
		s := r.score
		n := len(s.Moves)
		for _, st := range s.Stages {
			n += len(st.Moves)
		}
		if used+n > maxReplayMoves {
			s.Moves = nil
			s.Stages = nil
		} else {
			used += n
		}
		result = append(result, s)
	}
	return result
}
