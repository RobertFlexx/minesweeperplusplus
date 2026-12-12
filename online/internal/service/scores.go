package service

import (
	"fmt"
	"minesweeperplusplus/online/internal/game"
	"sort"
	"strings"
)

func (s *Service) scoresForDay(mode string, d int, n, day string) string {
	best := map[string]Score{}
	for _, v := range s.data.Scores {
		if s.data.Accounts[v.Name].Disabled || v.Mode != mode || v.Difficulty != d || (mode == "daily" && (v.Day != day || v.Generator != game.Generator)) {
			continue
		}
		if x, ok := best[v.Name]; !ok || x.MS > v.MS {
			best[v.Name] = v
		}
	}
	a := make([]Score, 0, len(best))
	for _, v := range best {
		a = append(a, v)
	}
	sort.Slice(a, func(i, j int) bool {
		if a[i].MS == a[j].MS {
			return a[i].Name < a[j].Name
		}
		return a[i].MS < a[j].MS
	})
	var b strings.Builder
	fmt.Fprintf(&b, "scores\t%s\t%d\n", mode, d)
	fmt.Fprintf(&b, "rankdate\t%s\t%s\n", day, s.now().UTC().Format("2006-01-02"))
	if mode == "daily" {
		if _, ok := best[n]; ok || s.data.Accounts[n].DailyComplete == day {
			b.WriteString("notice\tDaily completed\n")
		}
	}
	for i, v := range a {
		if i < 50 {
			fmt.Fprintf(&b, "score\t%d\t%s\t%d.%03ds\n", i+1, v.Name, v.MS/1000, v.MS%1000)
		}
		if v.Name == n {
			fmt.Fprintf(&b, "personal\t%d\t%d.%03ds\n", i+1, v.MS/1000, v.MS%1000)
		}
	}
	fmt.Fprintf(&b, "ranktotal\t%d\n", len(a))
	return b.String()
}
func (s *Service) dailyStatus(n string) string {
	day := s.now().UTC().Format("2006-01-02")
	switch a := s.data.Accounts[n]; {
	case a.DailyComplete == day:
		return "daily\tcompleted\n"
	case a.Daily == day:
		return "daily\tused\n"
	}
	return "daily\tready\n"
}
