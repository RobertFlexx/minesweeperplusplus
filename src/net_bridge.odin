package minesweeper

ONLINE :: #config(ONLINE, false)

when ONLINE {
	when ODIN_OS == .Windows {
		foreign import msnet "../build/msnet.lib"
	} else {
		foreign import msnet "../build/libmsnet.a"
	}
	foreign msnet {
		ms_connect :: proc "c" (p: rawptr, n: i32) -> i32 ---
		ms_send :: proc "c" (p: rawptr, n: i32) -> i32 ---
		ms_poll :: proc "c" (p: rawptr, n: i32) -> i32 ---
		ms_reset :: proc "c" () ---
		// 0: remember the server and name, 1: also stay signed in.
		ms_remember :: proc "c" (mode: i32) ---
		// fills p with "server\tname\tsigned\tkeep"; returns its length or 0
		ms_restore :: proc "c" (p: rawptr, n: i32) -> i32 ---
	}
} else {
	ms_connect :: proc(p: rawptr, n: i32) -> i32 { return 0 }
	ms_send :: proc(p: rawptr, n: i32) -> i32 { return 0 }
	ms_poll :: proc(p: rawptr, n: i32) -> i32 { return 0 }
	ms_reset :: proc() {  }
	ms_remember :: proc(mode: i32) {  }
	ms_restore :: proc(p: rawptr, n: i32) -> i32 { return 0 }
}
