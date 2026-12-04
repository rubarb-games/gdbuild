package utils

import "core:c"
import "core:fmt"
import "core:os"
import "core:strings"
import "core:path/filepath"
import lua "vendor:lua/5.4"

import l "../logger"
import m "../models"

main :: proc() {}

MAX_TABLE_COLUMNS :: 8

table :: proc(title: string, lines: ..[]any) {
    widths: [MAX_TABLE_COLUMNS]int
    measure_buf: [256]byte

    for line in lines {
        assert(len(line) <= MAX_TABLE_COLUMNS, "table: too many columns")
        for cell, i in line {
            widths[i] = max(widths[i], len(fmt.bprint(measure_buf[:], cell)))
        }
    }

    fmt.println(title)
    for line in lines {
        for cell, i in line {
            fmt.printf("  %-*v", widths[i], cell)
        }
        fmt.println()
    }
    fmt.println()
}

strip_whitespace :: proc(s: string) -> string {
    // Remove all types of whitespace from the entire string
    parts := strings.fields(s, context.temp_allocator)
    // Stitch them together to form a clean string
    return strings.concatenate(parts, context.temp_allocator)
}

walk_tree :: proc(abs_path: string, path_buffer: ^[dynamic]string) -> os.Error {
    // Open the current directory
    dir_handle, err := os.open(abs_path)
    if err != os.ERROR_NONE do return err
    defer os.close(dir_handle)

    // Read all files and folders inside this directory
    file_infos, read_err := os.read_dir(dir_handle, -1, context.temp_allocator)
    if read_err != os.ERROR_NONE do return read_err

    for info in file_infos {
        // Use filepath.join to correctly stitch the parent path and the file name
        full_path, join_err := filepath.join({abs_path, info.name}, path_buffer.allocator)
        
        // Append the current path to your dynamic array buffer
        append(path_buffer, full_path)

        // If it's a directory, recursively walk into it
        if info.type == .Directory {
            rec_err := walk_tree(full_path, path_buffer)
            if rec_err != os.ERROR_NONE {
                // Optional: Handle or return the error if a subdirectory fails to open
                return rec_err
            }
        }
    }

    return os.ERROR_NONE
}

get_absolute_path :: proc(allocator := context.allocator, segments: ..string) -> (value: string, ok: bool) {
    joined, join_err := os.join_path(segments[:], context.temp_allocator)
    if join_err != nil {
        l.warning(.CONFIG, "Failed to join path for %v. Abort.", segments[:])
        return "", false
    }

    absolute, abs_err := os.get_absolute_path(joined, allocator)
    if abs_err != nil {
        l.error(.CONFIG, "Failed to get absolute path for %v. err: %v", segments[:], abs_err)
        return "", false
    }

    return absolute, true
}

// Reads a boolean argument. ok = false if the argument is missing or is not a
// boolean (e.g. "true", 1 or nil).
get_bool :: proc(L: ^lua.State, arg_pos: int) -> (value: bool, ok: bool) {
    if lua.type(L, i32(arg_pos)) != .BOOLEAN {
        return false, false
    }
    return bool(lua.toboolean(L, i32(arg_pos))), true
}

// Reads the string argument at `arg_pos` and returns a copy that you own.
//
// Lua owns the memory behind lua.tolstring. It can free that memory once
// the value is no longer referenced, which may happen while the script is
// still running. So the result is always copied into `allocator`, and the
// caller chooses how long it lives.
//
// Numbers are accepted too and converted to text, as Lua itself does.
get_string :: proc(L: ^lua.State, arg_pos: int, allocator := context.allocator) -> (value: string, ok: bool) {
    idx := i32(arg_pos)
    if !lua.isstring(L, idx) {
        return "", false
    }

    length: c.size_t
    c_str := lua.tolstring(L, idx, &length)
    lua_owned := strings.string_from_ptr(cast(^u8)c_str, int(length))

    owned, err := strings.clone(lua_owned, allocator)
    if err != nil {
        return "", false
    }
    return owned, true
}

// Reads an integer argument. ok = false if the argument is missing or is not a
// Lua integer (e.g. 1.5, "7" or nil).
get_int :: proc(L: ^lua.State, arg_pos: int) -> (value: int, ok: bool) {
    if lua.type(L, i32(arg_pos)) != .NUMBER || !lua.isinteger(L, i32(arg_pos)) {
        return -1, false
    }
    return int(lua.tointeger(L, i32(arg_pos))), true
}

// Reads a number argument. Integers are accepted (2 -> 2.0). ok = false if the
// argument is missing or is not a number (e.g. "2.5" or nil).
get_float :: proc(L: ^lua.State, arg_pos: int) -> (value: f64, ok: bool) {
    if lua.type(L, i32(arg_pos)) != .NUMBER {
        return -1.0, false
    }
    return f64(lua.tonumber(L, i32(arg_pos))), true
}

lua_require_function :: proc(L: ^lua.State, function_name: cstring) -> bool {
    lua.getglobal(L, function_name)
    if !lua.isfunction(L, -1) {
        lua.pop(L, 1)
        return false
    }
    return true
}

lua_pass_args :: proc(L: ^lua.State, args: ^m.Args) {
    lua.newtable(L)

    push_string(L, "script_path", args.script_path)
    push_string(L, "version", args.version)
    push_bool(L, "live", args.live)
    push_bool(L, "verbose", args.verbose)
    push_string(L, "build_type", args.build_type)
    push_string(L, "build_mode", args.build_mode)
}

lua_pass_config :: proc(L: ^lua.State, cfg: ^m.Config) {
    lua.newtable(L)

    push_string(L, "version_repo", cfg.version_repo)
    push_string(L, "folder_project", cfg.folder_project)
    push_string(L, "folder_project_abs", cfg.folder_project_abs)
    push_string(L, "godot_version", cfg.godot_version)
    push_string(L, "repo_url", cfg.repo_url)
    push_string(L, "repo_branch", cfg.repo_branch)
    push_string(L, "repo_commit", cfg.repo_commit)
    push_string(L, "godot_preprocessor", cfg.godot_preprocessor)
    push_string(L, "build_type", cfg.build_type)
    push_string(L, "build_mode", cfg.build_mode)
}

// TODO: move to version.odin, so that it can easily access a to_str function
lua_pass_version :: proc(L: ^lua.State, v: ^m.Version) {
    lua.newtable(L)

    push_int(L, "major", v.major)
    push_int(L, "minor", v.minor)
    push_int(L, "patch", v.patch)
    push_int(L, "build_num", v.build_num)
    push_string(L, "full_string", fmt.tprintf("%d.%d.%d-%d", v.major, v.minor, v.patch, v.build_num))
}

push_string :: proc(L: ^lua.State, field_name: cstring, field_value: string) {
    lua.pushlstring(L, cstring(raw_data(field_value)), len(field_value))
    lua.setfield(L, -2, field_name)
}

push_int :: proc(L: ^lua.State, field_name: cstring, field_value: int) {
    lua.pushinteger(L, lua.Integer(field_value))
    lua.setfield(L, -2, field_name)
}

push_bool :: proc(L: ^lua.State, field_name: cstring, field_value: bool) {
    lua.pushboolean(L, b32(field_value))
    lua.setfield(L, -2, field_name)
}
