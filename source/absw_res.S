/* absw_res.S -- files built into the program: the controller script that
 * runs inside the game's Lua (absw_lua.c) and the hand cursor's pictures
 * (absw_cursor.c). Paths are relative to the project root, where make runs.
 * MIT. */
	.section .rodata.absw_res, "a"
	.balign 4
	.global absw_ctl_lua
absw_ctl_lua:
	.incbin "source/absw_ctl.lua"
absw_ctl_lua_end:
	.byte 0
	.balign 4
	.global absw_ctl_lua_size
absw_ctl_lua_size:
	.word absw_ctl_lua_end - absw_ctl_lua

	.macro absw_file name, path
	.balign 4
	.global \name
\name:
	.incbin "\path"
\name\()_end:
	.balign 4
	.global \name\()_size
\name\()_size:
	.word \name\()_end - \name
	.endm

	absw_file absw_hand_point_png, source/cursor/hand_point.png
	absw_file absw_hand_click_png, source/cursor/hand_click.png
	absw_file absw_hand_hover_png, source/cursor/hand_hover.png
	absw_file absw_hand_grab_png, source/cursor/hand_grab.png
