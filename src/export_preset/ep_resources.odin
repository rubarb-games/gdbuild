package export_preset

import "core:fmt"
import "core:os"
import "core:strings"
import "base:runtime"
import lua "vendor:lua/5.4"

import m "../models"
import l "../logger"
import u "../utils"

SCRIPT_EXPORT_MODE_TEXT                     :: 0
SCRIPT_EXPORT_MODE_BINARY_TOKENS            :: 1
SCRIPT_EXPORT_MODE_COMPRESSED_BINARY_TOKENS :: 2

BINARY_ARCHITECTURE_X86_64 :: "x86_64"
BINARY_ARCHITECTURE_X86_32 :: "x86_32"
BINARY_ARCHITECTURE_ARM64  :: "arm64"

resources_api :: proc(L: ^lua.State) {
    lua.register(L, "script_export_mode", lua_set_script_export_mode)
    lua.register(L, "embed_pck", lua_set_embed_pck)
    lua.register(L, "architecture", lua_set_architecture)
    lua.register(L, "texture_formats", lua_set_texture_formats)
    lua.register(L, "shader_baker", lua_set_shader_baker)
}

lua_set_script_export_mode :: proc "c" (L: ^lua.State) -> i32 {
    context = u.lua_callback_context(L)

    export_mode := SCRIPT_EXPORT_MODE_TEXT
    mode, ok_mode := u.get_string(L, 1, context.temp_allocator)

    if !ok_mode {
        l.warning(.EXPORT_PRESET, "Called script_export_mode without specifying an export mode. Defaults to 'text'.")
    }

    switch mode {
        case "text":
            export_mode = SCRIPT_EXPORT_MODE_TEXT
        case "binary_token":
            export_mode = SCRIPT_EXPORT_MODE_BINARY_TOKENS
        case "compressed_binary_token":
            export_mode = SCRIPT_EXPORT_MODE_COMPRESSED_BINARY_TOKENS
    }

    ep.script_export_mode = export_mode
    return 0
}

lua_set_embed_pck :: proc "c" (L: ^lua.State) -> i32 {
    context = u.lua_callback_context(L)
    
    embed_pck, ok := u.get_bool(L, 1)
    if !ok {
        l.warning(.EXPORT_PRESET, "Called embed_pck without an option. Defaults to exporting PCK as separate file.")
        embed_pck = false
    }

    ep.options.binary_format_embed_pck = embed_pck
    return 0
}

lua_set_architecture :: proc "c" (L: ^lua.State) -> i32 {
    context = u.lua_callback_context(L)

    arch, ok := u.get_string(L, 1)
    if !ok {
        l.warning(.EXPORT_PRESET, "Called architecture without specifying an architecture. Defaults to 'x86_64'.")
        arch = "x86_64"
    }

    switch arch {
        case "x86_64", "x86_32", "arm64":
            ep.options.binary_format_architecture = arch
            return 0
        case:
            l.error(.EXPORT_PRESET, fmt.tprintf("Called architecture with invalid architecture (%s). Valids are: x86_64, x86_32 and arm64.", arch))
            return 1
    }
}

lua_set_texture_formats :: proc "c" (L: ^lua.State) -> i32 {
    context = u.lua_callback_context(L)

    formats := make([dynamic]string)
    did_get_formats := get_array_from_args(L, &formats)
    
    if !did_get_formats {
        l.warning(.EXPORT_PRESET, "Called texture_format without specifying any texture formats. Defaults to 's3tc'.")
        append(&formats, "s3tc")
    }

    ep.options.texture_format_s3tc_bptc = false
    ep.options.texture_format_etc2_astc = false

    for format in formats {
        switch format {
            case "s3tc":
                ep.options.texture_format_s3tc_bptc = true
            case "etc2":
                ep.options.texture_format_etc2_astc = true
            case:
                l.warning(.EXPORT_PRESET, fmt.tprintf("Texture format %s is not valid.", format))
        }
    }

    return 0
}

lua_set_shader_baker :: proc "c" (L: ^lua.State) -> i32 {
    context = u.lua_callback_context(L)
    
    enabled, ok := u.get_bool(L, 1)
    if !ok {
        l.warning(.EXPORT_PRESET, "Called shader_baker without an option. Defaults to 'false'.")
        enabled = false
    }

    ep.options.shader_baker_enabled = enabled
    return 0
}
