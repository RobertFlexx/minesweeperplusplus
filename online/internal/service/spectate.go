package service

import "time"

func boolInt(v bool) int {
	if v {
		return 1
	}
	return 0
}

func canWatch(r *Room, name string) bool {
	if r.Mode == "daily" || r.Mode == "ranked" {
		return false
	}
	if contains(r.Watchers, name) {
		return true
	}
	if !contains(r.Players, name) {
		return false
	}
	b := r.Boards[name]
	return b != nil && (b.Phase != "playing" || r.Phase == "ended")
}

func viewTarget(r *Room, name string) (string, bool) {
	if !canWatch(r, name) {
		return name, false
	}
	if target := r.WatchTargets[name]; contains(r.Players, target) {
		return target, true
	}
	if r.Phase == "playing" {
		for _, p := range r.Players {
			if b := r.Boards[p]; b != nil && b.Phase == "playing" {
				return p, true
			}
		}
	}
	if contains(r.Players, name) {
		return name, true
	}
	if len(r.Players) > 0 {
		return r.Players[0], true
	}
	return name, true
}

// Keep the revision high-water mark when discarding a finished board.
func resetRound(r *Room) bool {
	for _, b := range r.Boards {
		if b.Revision >= r.RevisionBase {
			r.RevisionBase = b.Revision + 1
		}
	}
	if r.RevisionBase > 1<<30 {
		return false
	}
	r.Boards, r.Stages, r.WatchTargets = nil, nil, nil
	r.Turn, r.Winner = 0, ""
	r.Started, r.Ended, r.NextSave = time.Time{}, time.Time{}, time.Time{}
	r.countdown = false
	r.Saved, r.Scores = false, nil
	r.Roster, r.Left, r.Match = nil, nil, nil
	return true
}
