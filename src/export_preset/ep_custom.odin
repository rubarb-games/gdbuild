package export_preset

import "core:fmt"
import "core:os"
import "core:strings"
import "base:runtime"
import lua "vendor:lua/5.4"

import m "../models"
import l "../logger"
import u "../utils"

custom_api :: proc(L: ^lua.State) {
    lua.register(L, "custom", lua_set_custom)
}

lua_set_custom :: proc "c" (L: ^lua.State) -> i32 {
    context = runtime.default_context()

    if custom, ok := u.get_string(L, 1); ok {
        append(&ep.options.custom, custom)
    }
    
    return 0
}
