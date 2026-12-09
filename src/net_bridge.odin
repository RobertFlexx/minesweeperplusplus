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
	}
} else {
	ms_connect :: proc(p: rawptr, n: i32) -> i32 { return 0 }
	ms_send :: proc(p: rawptr, n: i32) -> i32 { return 0 }
	ms_poll :: proc(p: rawptr, n: i32) -> i32 { return 0 }
	ms_reset :: proc() {  }
}
