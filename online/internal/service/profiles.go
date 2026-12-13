package service

import (
	"fmt"
	"sort"
	"strconv"
	"strings"
	"time"
)

const (
	// 32x32 pixels, two hex digits (RRRGGGBB) each
	avatarSize = 32 * 32 * 2
	matchPage  = 8
	// keeps a lookup reply well under the 32 KiB message limit
	maxLookups = 8
	onlineFor  = 2 * time.Minute
)

func validAvatar(s string) bool {
	if len(s) != avatarSize {
		return false
	}
	for _, c := range s {
		if !(c >= '0' && c <= '9' || c >= 'a' && c <= 'f') {
			return false
		}
	}
	return true
}

func (s *Service) visible(name string) bool {
	a, ok := s.data.Accounts[name]
	return ok && !a.Disabled
}

// status describes what a player is doing, and their room if it is public.
func (s *Service) status(name string) (string, *Room) {
	if r := s.rooms[s.membership[name]]; r != nil {
		label := "In a lobby"
		switch {
		case contains(r.Watchers, name):
			label = "Watching a game"
		case r.Phase == "playing":
			label = "Playing " + r.Mode
		case r.Phase == "ended":
			label = "Just finished a game"
		}
		if r.Private {
			return label, nil
		}
		return label, r
	}
	if seen, ok := s.active[name]; ok && s.now().Sub(seen) < onlineFor {
		return "Online", nil
	}
	return "Offline", nil
}

// profile answers "profile <name> [ranked|casual] [page]".
func (s *Service) profile(p []string) string {
	if len(p) < 2 || len(p) > 4 {
		return fail("Bad command")
	}
	name := strings.ToLower(p[1])
	if !validName(name) || !s.visible(name) {
		return fail("Player not found")
	}
	category, page := "ranked", 0
	if len(p) >= 3 {
		category = p[2]
	}
	if len(p) == 4 {
		v, err := strconv.Atoi(p[3])
		if err != nil || v < 0 || v > (maxMatches-1)/matchPage {
			return fail("Bad page")
		}
		page = v
	}
	if category != "ranked" && category != "casual" {
		return fail("Bad category")
	}
	pl := s.data.Players[name]
	joined := pl.Joined
	if joined == "" {
		joined = "-"
	}
	label, room := s.status(name)
	var out strings.Builder
	fmt.Fprintf(&out, "profile\t%s\t%d\t%d\t%d\t%s\t%s\n", name, pl.rating(), max(pl.Peak, pl.rating()), pl.Rated, joined, label)
	fmt.Fprintf(&out, "record\tranked\t%d\t%d\n", pl.RankedWins, pl.RankedLosses)
	fmt.Fprintf(&out, "record\tcasual\t%d\t%d\n", pl.CasualWins, pl.CasualLosses)
	out.WriteString(avatarLine(name, pl.Avatar))
	if room != nil && room.Phase != "ended" {
		fmt.Fprintf(&out, "where\t%s\t%s\t%s\n", room.ID, room.Mode, room.Phase)
	}
	// Best ranked solo time per difficulty.
	best := [3]int64{}
	for _, v := range s.data.Scores {
		if v.Name == name && v.Mode == "ranked" && v.Difficulty >= 0 && v.Difficulty < 3 && (best[v.Difficulty] == 0 || v.MS < best[v.Difficulty]) {
			best[v.Difficulty] = v.MS
		}
	}
	for d, ms := range best {
		if ms > 0 {
			fmt.Fprintf(&out, "best\t%d\t%d\n", d, ms)
		}
	}
	// Newest first, one page at a time.
	total, shown := 0, 0
	for i := len(s.data.Matches) - 1; i >= 0; i-- {
		m := &s.data.Matches[i]
		if m.Ranked != (category == "ranked") {
			continue
		}
		e := m.find(name)
		if e == nil {
			continue
		}
		if total >= page*matchPage && shown < matchPage {
			result := "Lost"
			switch {
			case e.Void:
				result = "-"
			case e.Left:
				result = "Left"
			case e.Won:
				result = "Won"
			}
			delta := "-"
			if m.Rated {
				delta = signed(e.Delta)
			}
			fmt.Fprintf(&out, "match\t%s\t%s\t%d\t%d\t%d\t%s\t%d\t%s\n", time.Unix(m.Time, 0).UTC().Format("2006-01-02"), m.Mode, m.Difficulty, e.Place, len(m.Players), result, m.MS, delta)
			shown++
		}
		total++
	}
	fmt.Fprintf(&out, "history\t%s\t%d\t%d\n", category, page, total)
	return out.String()
}

func (m *Match) find(name string) *MatchPlayer {
	for i := range m.Players {
		if m.Players[i].Name == name {
			return &m.Players[i]
		}
	}
	return nil
}

// "-" means the client draws the default picture
func avatarLine(name, avatar string) string {
	if avatar == "" {
		avatar = "-"
	}
	return "avatar\t" + name + "\t" + avatar + "\n"
}

// avatars answers "avatars <name,name,...>" for up to maxLookups players.
func (s *Service) avatars(p []string) string {
	if len(p) != 2 {
		return fail("Bad command")
	}
	names := strings.Split(p[1], ",")
	if len(names) > maxLookups {
		return fail("Too many players")
	}
	var out strings.Builder
	out.WriteString("avatars\n")
	for _, n := range names {
		if validName(n) && s.visible(n) {
			out.WriteString(avatarLine(n, s.data.Players[n].Avatar))
		}
	}
	return out.String()
}

func (s *Service) setAvatar(name string, p []string) string {
	if len(p) != 2 || (p[1] != "-" && !validAvatar(p[1])) {
		return fail("Invalid avatar")
	}
	avatar := p[1]
	if avatar == "-" {
		avatar = ""
	}
	pl := s.data.Players[name]
	if pl.Avatar == avatar {
		return ok("Avatar saved")
	}
	if s.limited("avatar:"+name, 6, time.Minute) {
		return fail("Avatar changes are limited; try again in a minute")
	}
	pl.Avatar = avatar
	if s.commit(transaction{Players: map[string]Player{name: pl}}) != nil {
		return fail("Could not save avatar")
	}
	return ok("Avatar saved")
}

// ratings is the Elo leaderboard, in the same shape as the time boards.
func (s *Service) ratings(n string) string {
	type entry struct {
		name string
		elo  int
	}
	list := make([]entry, 0, len(s.data.Players))
	for name, p := range s.data.Players {
		if p.Rated > 0 && s.visible(name) {
			list = append(list, entry{name, p.rating()})
		}
	}
	sort.Slice(list, func(i, j int) bool {
		if list[i].elo != list[j].elo {
			return list[i].elo > list[j].elo
		}
		return list[i].name < list[j].name
	})
	today := s.now().UTC().Format("2006-01-02")
	var b strings.Builder
	b.WriteString("scores\trating\t0\n")
	fmt.Fprintf(&b, "rankdate\t%s\t%s\n", today, today)
	for i, v := range list {
		if i < 50 {
			fmt.Fprintf(&b, "score\t%d\t%s\t%d Elo\n", i+1, v.name, v.elo)
		}
		if v.name == n {
			fmt.Fprintf(&b, "personal\t%d\t%d Elo\n", i+1, v.elo)
		}
	}
	fmt.Fprintf(&b, "ranktotal\t%d\n", len(list))
	return b.String()
}

// online counts players active in the last two minutes and open rooms.
func (s *Service) online() string {
	players := 0
	for _, t := range s.active {
		if s.now().Sub(t) < onlineFor {
			players++
		}
	}
	return fmt.Sprintf("online\t%d\t%d\n", players, len(s.rooms))
}
