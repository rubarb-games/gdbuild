package export_preset

import "core:fmt"
import "core:os"
import "core:strings"
import "base:runtime"
import lua "vendor:lua/5.4"

import m "../models"
import l "../logger"
import u "../utils"

INTERPOLATE_NEAREST   :: 0
INTERPOLATE_BILINEAR  :: 1
INTERPOLATE_CUBIC     :: 2
INTERPOLATE_TRILINEAR :: 3
INTERPOLATE_LANCZOS   :: 4

windows_api :: proc(L: ^lua.State) {
    lua.register(L, "win_icon", lua_set_win_icon)
    lua.register(L, "win_console_wrapper_icon", lua_set_win_console_wrapper_icon)
    lua.register(L, "win_icon_interpolation", lua_set_win_icon_interpolation)
    lua.register(L, "win_file_version", lua_set_win_file_version)
    lua.register(L, "win_product_version", lua_set_win_product_version)
    lua.register(L, "win_company_name", lua_set_win_company_name)
    lua.register(L, "win_product_name", lua_set_win_product_name)
    lua.register(L, "win_file_description", lua_set_win_file_description)
    lua.register(L, "win_copyright", lua_set_win_copyright)
    lua.register(L, "win_trademarks", lua_set_win_trademarks)
    
    lua.register(L, "win_export_angle", lua_set_win_export_angle)
    lua.register(L, "win_export_d3d12", lua_set_win_export_d3d12)
    lua.register(L, "win_d3d12_agility_sdk_multiarch", lua_set_win_d3d12_agility)
}

lua_set_win_icon :: proc "c" (L: ^lua.State) -> i32 {
    context = runtime.default_context()

    icon_path, ok := u.get_string(L, 1)
    if !ok {
        l.error(.EXPORT_PRESET, "Called win_icon without specifying a path to an icon.")
        return 1
    }

    if !strings.has_prefix(icon_path, "res://") {
        l.error(.EXPORT_PRESET, "The icon path passed to win_icon is invalid.")
        return 1
    }

    ep.options.application_modify_resources = true
    ep.options.application_icon = icon_path
    return 0
}

lua_set_win_console_wrapper_icon :: proc "c" (L: ^lua.State) -> i32 {
    context = runtime.default_context()

    icon_path, ok := u.get_string(L, 1)
    if !ok {
        l.error(.EXPORT_PRESET, "Called win_console_wrapper_icon without specifying a path to an icon.")
        return 1
    }

    if !strings.has_prefix(icon_path, "res://") {
        l.error(.EXPORT_PRESET, "The icon path passed to win_console_wrapper_icon is invalid.")
        return 1
    }

    ep.options.application_modify_resources = true
    ep.options.application_console_wrapper_icon = icon_path
    return 0
}

lua_set_win_icon_interpolation :: proc "c" (L: ^lua.State) -> i32 {
    context = runtime.default_context()

    interpolation := INTERPOLATE_LANCZOS
    interp_str, ok := u.get_string(L, 1)
    
    if !ok {
        l.error(.EXPORT_PRESET, "Called win_icon_interpolation without specifying an interpolation type. Defaults to Lanczos. Valid options are: nearest, bilinear, cubic, trilinear, lanczos")
        interp_str = "lanczos"
    }

    switch interp_str {
        case "nearest":   interpolation = INTERPOLATE_NEAREST
        case "bilinear":  interpolation = INTERPOLATE_BILINEAR
        case "cubic":     interpolation = INTERPOLATE_CUBIC
        case "trilinear": interpolation = INTERPOLATE_TRILINEAR
        case "lanczos":   interpolation = INTERPOLATE_LANCZOS
        case:
            l.warning(.EXPORT_PRESET, fmt.tprintf("%q is an invalid option for win_icon_interpolation. Valid options are: nearest, bilinear, cubic, trilinear, lanczos. Defaults to lanczos.", interp_str))
            interpolation = INTERPOLATE_LANCZOS
    }

    ep.options.application_modify_resources = true
    ep.options.application_icon_interpolation = interpolation
    return 0
}

lua_set_win_file_version :: proc "c" (L: ^lua.State) -> i32 {
    context = runtime.default_context()
    if s, ok := u.get_string(L, 1); ok {
        ep.options.application_modify_resources = true
        ep.options.application_file_version = s
    }
    return 0
}

lua_set_win_product_version :: proc "c" (L: ^lua.State) -> i32 {
    context = runtime.default_context()
    if s, ok := u.get_string(L, 1); ok {
        ep.options.application_modify_resources = true
        ep.options.application_product_version = s
    }
    return 0
}

lua_set_win_company_name :: proc "c" (L: ^lua.State) -> i32 {
    context = runtime.default_context()
    if s, ok := u.get_string(L, 1); ok {
        ep.options.application_modify_resources = true
        ep.options.application_company_name = s
    }
    return 0
}

lua_set_win_product_name :: proc "c" (L: ^lua.State) -> i32 {
    context = runtime.default_context()
    if s, ok := u.get_string(L, 1); ok {
        ep.options.application_modify_resources = true
        ep.options.application_product_name = s
    }
    return 0
}

lua_set_win_file_description :: proc "c" (L: ^lua.State) -> i32 {
    context = runtime.default_context()
    if s, ok := u.get_string(L, 1); ok {
        ep.options.application_modify_resources = true
        ep.options.application_file_description = s
    }
    return 0
}

lua_set_win_copyright :: proc "c" (L: ^lua.State) -> i32 {
    context = runtime.default_context()
    if s, ok := u.get_string(L, 1); ok {
        ep.options.application_modify_resources = true
        ep.options.application_copyright = s
    }
    return 0
}

lua_set_win_trademarks :: proc "c" (L: ^lua.State) -> i32 {
    context = runtime.default_context()
    if s, ok := u.get_string(L, 1); ok {
        ep.options.application_modify_resources = true
        ep.options.application_trademarks = s
    }
    return 0
}

lua_set_win_export_angle :: proc "c" (L: ^lua.State) -> i32 {
    context = runtime.default_context()
    if export, ok := u.get_bool(L, 1); ok {
        ep.options.application_export_angle = export ? 1 : 0
    }
    return 0
}
lua_set_win_export_d3d12 :: proc "c" (L: ^lua.State) -> i32 {
    context = runtime.default_context()
    if export, ok := u.get_bool(L, 1); ok {
        ep.options.application_export_d3d12 = export ? 1 : 0
    }
    return 0
}

lua_set_win_d3d12_agility :: proc "c" (L: ^lua.State) -> i32 {
    context = runtime.default_context()
    if b, ok := u.get_bool(L, 1); ok {
        ep.options.application_d3d12_agility_sdk_multiarch = b
    }
    return 0
}
