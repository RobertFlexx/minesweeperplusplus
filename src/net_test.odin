package minesweeper

import "core:testing"

// These exercise the same client state, so run them in sequence.
@(test)
client_responses :: proc(t: ^testing.T) {
	profile_history_switch(t)
	compact_room_updates(t)
}

profile_history_switch :: proc(t: ^testing.T) {
	net_page = .Profile
	net_last = "profile"
	header ::
		"profile\talice\t1210\t1230\t4\t2026-12-01\tOffline\n" +
		"record\tranked\t3\t1\nrecord\tcasual\t5\t4\n"
	ranked :: header + "match\t2026-12-02\tduel\t0\t1\t2\tWon\t10000\t+10\nhistory\tranked\t0\t1\n"
	casual :: header + "match\t2026-12-01\tcoop\t0\t2\t2\tLost\t20000\t-\nhistory\tcasual\t1\t9\n"

	net_parse(ranked, 0)
	testing.expect(t, net_prof.category == 0 && net_prof.match_n == 1)
	net_parse(casual, 0)
	testing.expect(t, net_prof.category == 1 && net_prof.page == 1 && net_prof.total == 9)
	testing.expect(t, net_str(&net_prof.matches[0].result) == "Lost")
	testing.expect(t, net_prof.record[0][0] == 3 && net_prof.record[1][0] == 5)
	net_parse(ranked, 0)
	testing.expect(t, net_prof.category == 0 && net_prof.page == 0 && net_prof.total == 1)
	testing.expect(t, net_str(&net_prof.matches[0].result) == "Won")

	// A failed request or incomplete reply should preserve the entire previous page.
	invalid := [4]string {
		"error\tPlayer not found\n",
		header,
		header + "history\tcasual\t0\t2\n",
		header + "history\tbad\t0\t0\n",
	}
	for bad in invalid {
		net_parse(bad, 0)
		testing.expect(t, net_prof.category == 0 && net_prof.match_n == 1 && net_prof.total == 1)
	}
	net_parse(header + "history\tcasual\t0\t0\n", 0)
	testing.expect(t, net_prof.category == 1 && net_prof.match_n == 0 && net_prof.total == 0)
	net_parse(ranked, 0)
	testing.expect(t, net_prof.category == 0 && net_prof.match_n == 1)
}

compact_room_updates :: proc(t: ^testing.T) {
	net_page = .Room
	net_last = "wait"
	// Start with an existing room and window size for this headless test.
	net_set(&net_room, "ABC12345")
	net_board = Net_Board {
		w = 9,
		h = 9,
	}
	header :: "room\tABC12345\trace\tplaying\t0\thost\t-\t\nview\talice\t0\ncountdown\t0\n"
	grid :: "F................................................................................"
	net_parse(
		header +
		"board\t9\t9\t10\t1\t1\tplaying\t400\t" +
		grid +
		"\nboardid\tABC12345:alice:1\nplayer\tbobby\t10%\tplaying\n",
		10,
	)
	testing.expect(t, net_str(&net_board.id) == "ABC12345:alice:1" && net_board.grid[0] == 'F')
	net_parse(header + "elapsed\t600\nplayer\tbobby\t30%\tplaying\n", 10.2)
	testing.expect(t, net_board.revision == 1 && net_board.grid[0] == 'F' && net_board.ms == 600)
	testing.expect(t, net_players[0].progress == 30 && net_progress(&net_players[0], 10.2) == 10)
	// A server that doesn't recognize the optional board ID gets a normal wait next.
	net_parse("error\tBad command\n", 10.3)
	testing.expect(t, net_board.id.n == 0 && net_board.grid[0] == 'F')
}

@(test)
predict_and_reconcile :: proc(t: ^testing.T) {
	b := Net_Board {
		w = 9,
		h = 9,
	}
	for i in 0 ..< b.w * b.h { b.grid[i] = '.' }
	b.grid[0] = '1'
	view, flags := b.grid, b.flags
	chord := Net_Intent{0, "chord", '1'}
	flag := Net_Intent{1, "flag", '.'}
	// A chord at a corner should only preview its hidden neighbors and
	// only when enough flags are present.
	testing.expect(t, !net_predict(&b, &view, &flags, chord))
	testing.expect(t, view == b.grid)
	testing.expect(t, net_predict(&b, &view, &flags, flag))
	testing.expect(t, flags == 1 && view[1] == 'F')
	testing.expect(t, net_predict(&b, &view, &flags, chord))
	testing.expect(t, view[9] == 'p' && view[10] == 'p' && view[8] == '.')
	testing.expect(t, !net_predict(&b, &view, &flags, chord))
	testing.expect(t, b.grid[1] == '.' && b.grid[9] == '.' && b.flags == 0)

	b.grid[15] = '2'
	queue := [4]Net_Intent{{15, "open", '.'}, flag, chord, {10, "open", '.'}}
	testing.expect(t, net_reconcile(&b, queue[:]) == 2)
	testing.expect(t, queue[0] == flag && queue[1] == chord)
	b.grid[1] = 'F'; b.flags = 1
	testing.expect(t, net_reconcile(&b, queue[:2]) == 1 && queue[0] == chord)
}

@(test)
progress_interpolation :: proc(t: ^testing.T) {
	prev := Net_Player {
		progress = 20,
		from     = 20,
	}
	pl := Net_Player {
		progress = 60,
	}
	net_progress_update(&pl, &prev, 10)
	testing.expect(t, net_progress(&pl, 10) == 20)
	testing.expect(t, net_progress(&pl, 10.06) == 55)
	next := Net_Player {
		progress = 80,
	}
	net_progress_update(&next, &pl, 10.06)
	testing.expect(t, net_progress(&next, 10.06) == 55)
	repeated := Net_Player {
		progress = 80,
	}
	net_progress_update(&repeated, &next, 10.10)
	testing.expect(t, net_progress(&repeated, 10.18) == 80)
}

@(test)
online_clock_jitter :: proc(t: ^testing.T) {
	clock: Net_Clock
	net_sync_clock(&clock, 10, 0.05, 0, false)
	testing.expect(t, net_clock_ms(&clock, 13) == 0)
	net_sync_clock(&clock, 13, 0.05, 0, true)
	testing.expect(t, net_clock_ms(&clock, 14) == 1050)
	// The next snapshot came back 100 ms late. The running timer should
	// slow down for a second instead of jumping back to the previous second.
	net_sync_clock(&clock, 14, 0.05, 900, true)
	testing.expect(t, net_clock_ms(&clock, 14) == 1050)
	testing.expect(t, net_clock_ms(&clock, 14.5) == 1500)
	testing.expect(t, net_clock_ms(&clock, 15) == 1950)
	// The result is always the exact final server time.
	net_sync_clock(&clock, 15, 0.05, 1903, false)
	testing.expect(t, net_clock_ms(&clock, 20) == 1903)
}
