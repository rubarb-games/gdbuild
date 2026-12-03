package utils

import "base:runtime"
import lua "vendor:lua/5.4"

// Creates a Lua state whose callbacks run with the given context, so they
// allocate with the same allocator as the code that called into Lua.
//
// The state must not outlive `ctx`. Close it in the same procedure that
// created it:
//
//     ctx := context
//     L := u.new_lua_state(&ctx)
//     defer lua.close(L)
new_lua_state :: proc(ctx: ^runtime.Context) -> ^lua.State {
    L := lua.L_newstate()
    lua.L_openlibs(L) // add standard libs to lua script

    // Lua reserves one pointer of free space in front of every state
    // for the host program. We keep a pointer to the context there.
    (^rawptr)(lua.getextraspace(L))^ = ctx
    return L
}

// Returns the context stored by new_lua_state. Call it first in every
// Lua callback:
//
//     context = u.lua_callback_context(L)
lua_callback_context :: proc "contextless" (L: ^lua.State) -> runtime.Context {
    ctx := (^^runtime.Context)(lua.getextraspace(L))^
    return ctx^
}

// Raises a Lua error prefixed with the script location ("main.lua:42: ...").
// Never returns. Call it only as the last step of a callback, when no
// defers are pending.
raise_lua_error :: proc(L: ^lua.State, msg: string) -> i32 {
    lua.L_where(L, 1) // pushes filename and line number
    lua.pushlstring(L, cstring(raw_data(msg)), len(msg))
    lua.concat(L, 2)
    lua.error(L)
    return 0 // never reached
}

