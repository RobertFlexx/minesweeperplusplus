package minesweeper

import rl "vendor:raylib"
import "field"

remember :: proc() {
	if mode != .Practice || (board.phase != .Ready && board.phase != .Playing) { return }
	if undo_count == len(undo_stack) {
		for i in 1 ..< len(undo_stack) { undo_stack[i - 1] = undo_stack[i] }
		undo_count -= 1
	}
	undo_stack[undo_count] = board; undo_count += 1
}
undo :: proc() {
	if paused { return }
	if mode != .Practice || undo_count == 0 { say("Nothing to undo in Practice."); return }
	undo_count -= 1; board = undo_stack[undo_count]; board.assisted = true; recorded = false
	click_until = {}
	board.questions = questions
	if !questions { for i in 0 ..< board.w * board.h { if board.cells[i].mark == .Question { board.cells[i].mark = .None } } }
	last_first = board.first; last_seed = board.seed; last_frame = rl.GetTime()
	say("Previous move restored.")
}
mark_cell :: proc(i: int) {
	if i < 0 ||
	   i >= board.w * board.h ||
	   board.cells[i].open ||
	   board.cells[i].hit ||
	   board.phase == .Won ||
	   board.phase == .Lost { return }
	if mode == .No_Flags { say("No Flags: flags disabled."); return }
	before := board.flags
	remember(); field.mark(&board, i)
	animate_click(i)
	if board.flags != before { play(.Flag) }
}
chord_cell :: proc(i: int) {
	if i < 0 || i >= board.w * board.h || !board.cells[i].open || board.phase != .Playing { return }
	if board.cells[i].count == 0 { return }
	ns := field.neighbors(&board, i); flagged, closed := 0, 0
	for j in 0 ..< ns.n {
		c := board.cells[ns.ids[j]]
		if c.mark == .Flag { flagged += 1 } else if !c.open { closed += 1 }
	}
	if flagged != int(board.cells[i].count) || closed == 0 { return }
	phase, opened, hits, flags := board.phase, board.opened, board.hits, board.flags
	remember(); field.chord(&board, i)
	animate_click(i)
	sound_after(phase, opened, hits, flags)
}
hint_cell :: proc() {
	if paused { return }
	if mode != .Practice { say("Hints are for Practice mode."); return }
	if board.phase == .Won || board.phase == .Lost { say("No hint available."); return }
	was_ready := !board.placed
	remember(); if !field.hint(&board) { say("No hint available.") }
	if was_ready &&
	   board.placed { last_first = board.first; last_seed = board.seed; last_frame = rl.GetTime() }
}
toggle_pause :: proc() {
	if board.phase != .Playing { return }
	if mode == .Daily || mode == .Blitz { say("This mode cannot be paused."); return }
	paused = !paused; press_cell = -1; chord_pending = false; face_down = false; menu = .None
	last_frame = rl.GetTime()
}

try_reveal :: proc(i: int) {
	if i < 0 || i >= board.w * board.h { return }
	if mode == .Daily &&
	   !board.placed &&
	   i != (board.h / 2) * board.w + board.w / 2 { say("Start at the marked square."); return }
	if replaying &&
	   !board.placed &&
	   replay_first >= 0 &&
	   i != replay_first { say("Start at the marked square."); return }
	if board.cells[i].open ||
	   board.cells[i].mark == .Flag ||
	   board.phase == .Won ||
	   board.phase == .Lost { return }
	remember()
	was_ready := !board.placed
	phase, opened, hits, flags := board.phase, board.opened, board.hits, board.flags
	defer sound_after(phase, opened, hits, flags)
	if field.reveal(&board, i) {
		animate_click(i)
	} else if mode == .Logic && !board.placed {
		say("No valid layout. Click again.")
	}
	if was_ready &&
	   board.placed { last_frame = rl.GetTime(); last_first = board.first; last_seed = board.seed }
}
