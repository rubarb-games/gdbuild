package project_settings

// Lua API for changing project.godot, and the hook that runs the script's
// `project_settings` function.
//
// Lua API (see project_settings_api.md):
//   set_string(name, value)        set_string_name(name, value)
//   set_int(name, value)           set_float(name, value)
//   set_bool(name, value)          set_string_array(name, values)
//   set_raw(name, godot_text)      remove(name)
//
// Error handling, shared by every callback:
//   - Missing parameters: log an error that lists the required parameters, change nothing.
//   - Invalid parameters: log a warning with the invalid value, that the setting is
//     left unchanged, and what is valid.
//   - Setters (except set_raw) do not change the type of an existing setting.

import "core:c"
import "core:fmt"
import "core:path/filepath"
import "core:strings"
import "base:runtime"
import lua "vendor:lua/5.4"

import m "../models"
import l "../logger"
import u "../utils"

// The document the callbacks change while the script runs. Set by hook.
settings: ^m.ProjectSettings
changes: int

hook :: proc(build_target: ^m.BuildTarget, args: ^m.Args, config: ^m.Config, version: ^m.Version) {
    path, join_err := filepath.join({config.folder_project_abs, "project.godot"})
    if join_err != nil {
        l.error(.PROJECT_SETTINGS, "Cannot create the file path for project.godot. Project settings are not changed.")
        return
    }
    defer delete(path)

    doc, ok := ps_load(path)
    if !ok {
        l.error(.PROJECT_SETTINGS, "Project settings are not changed.")
        return
    }
    defer ps_destroy(doc)

    settings = doc
    changes = 0
    defer settings = nil

    L := lua.L_newstate()
    lua.L_openlibs(L)
    register_api(L)

    script_path := strings.clone_to_cstring(args.script_path)
    defer delete(script_path)

    if lua.L_dofile(L, script_path) != 0 {
        l.error(.PROJECT_SETTINGS, fmt.tprintf("Cannot run %s: %s", args.script_path, lua.tostring(L, -1)))
        lua.close(L)
        return
    }

    // The function is optional: without it, project.godot is left as it is.
    if !u.lua_require_function(L, "project_settings") { // closes L when the function is missing
        l.info(.PROJECT_SETTINGS, fmt.tprintf("No 'project_settings' function found in %s. Project settings are not changed.", args.script_path))
        return
    }
    defer lua.close(L)

    u.lua_pass_args(L, args)
    u.lua_pass_version(L, version)
    u.lua_pass_config(L, config)
    lua.pushstring(L, strings.clone_to_cstring(build_target.name, context.temp_allocator))

    if lua.pcall(L, 4, 0, 0) != 0 {
        // Don't save a half-finished set of changes.
        l.error(.PROJECT_SETTINGS, fmt.tprintf("Lua error in 'project_settings': %s. Project settings are not changed.", lua.tostring(L, -1)))
        return
    }

    if changes == 0 {
        l.info(.PROJECT_SETTINGS, "The script made no changes to the project settings.")
        return
    }

    ps_save(doc)
}

register_api :: proc(L: ^lua.State) {
    lua.register(L, "set_string", lua_set_string)
    lua.register(L, "set_string_name", lua_set_string_name)
    lua.register(L, "set_int", lua_set_int)
    lua.register(L, "set_float", lua_set_float)
    lua.register(L, "set_bool", lua_set_bool)
    lua.register(L, "set_string_array", lua_set_string_array)
    lua.register(L, "set_raw", lua_set_raw)
    lua.register(L, "remove", lua_remove)
}

// ---------------------------------------------------------------------------
// Callbacks
// ---------------------------------------------------------------------------

lua_set_string :: proc "c" (L: ^lua.State) -> i32 {
    context = runtime.default_context()
    FN :: "set_string"

    name, ok := check_args(L, FN, "name (string) and value (string)", `set_string("application/config/name", "Basalt")`)
    if !ok {
        return 0
    }
    if lua.type(L, 2) != .STRING {
        warn_invalid_value(L, FN, name, `a string, e.g. "Basalt"`)
        return 0
    }

    // Keep a StringName a StringName: &"..." stays &"...".
    string_name := false
    if index, found := find_setting(settings, name); found {
        string_name = value_shape(settings.entries[index].value) == .StringName
    }

    apply(FN, name, encode_string(lua_string(L, 2), string_name, context.temp_allocator), .String)
    return 0
}

lua_set_string_name :: proc "c" (L: ^lua.State) -> i32 {
    context = runtime.default_context()
    FN :: "set_string_name"

    name, ok := check_args(L, FN, "name (string) and value (string)", `set_string_name("basalt/platform/default_input_device", "MOUSE_KEYBOARD")`)
    if !ok {
        return 0
    }
    if lua.type(L, 2) != .STRING {
        warn_invalid_value(L, FN, name, `a string, e.g. "MOUSE_KEYBOARD"`)
        return 0
    }

    apply(FN, name, encode_string(lua_string(L, 2), true, context.temp_allocator), .StringName)
    return 0
}

lua_set_int :: proc "c" (L: ^lua.State) -> i32 {
    context = runtime.default_context()
    FN :: "set_int"

    name, ok := check_args(L, FN, "name (string) and value (integer)", `set_int("display/window/size/mode", 3)`)
    if !ok {
        return 0
    }
    if lua.type(L, 2) != .NUMBER || !lua.isinteger(L, 2) {
        warn_invalid_value(L, FN, name, "an integer, e.g. 3")
        return 0
    }

    apply(FN, name, encode_int(i64(lua.tointeger(L, 2)), context.temp_allocator), .Int)
    return 0
}

lua_set_float :: proc "c" (L: ^lua.State) -> i32 {
    context = runtime.default_context()
    FN :: "set_float"

    name, ok := check_args(L, FN, "name (string) and value (number)", `set_float("basalt/analytics_batch_flush_timeout", 2.5)`)
    if !ok {
        return 0
    }
    if lua.type(L, 2) != .NUMBER {
        warn_invalid_value(L, FN, name, "a number, e.g. 2.5 or 2")
        return 0
    }

    apply(FN, name, encode_float(f64(lua.tonumber(L, 2)), context.temp_allocator), .Float)
    return 0
}

lua_set_bool :: proc "c" (L: ^lua.State) -> i32 {
    context = runtime.default_context()
    FN :: "set_bool"

    name, ok := check_args(L, FN, "name (string) and value (boolean)", `set_bool("application/config/auto_accept_quit", false)`)
    if !ok {
        return 0
    }
    if lua.type(L, 2) != .BOOLEAN {
        warn_invalid_value(L, FN, name, "true or false")
        return 0
    }

    apply(FN, name, encode_bool(bool(lua.toboolean(L, 2)), context.temp_allocator), .Bool)
    return 0
}

lua_set_string_array :: proc "c" (L: ^lua.State) -> i32 {
    context = runtime.default_context()
    FN :: "set_string_array"
    VALID :: `a list of strings, e.g. { "res://a.gd", "res://b.gd" }`

    name, ok := check_args(L, FN, "name (string) and values (list of strings)", `set_string_array("editor/script/search_in_file_extensions", { "gd", "gdshader" })`)
    if !ok {
        return 0
    }
    if lua.type(L, 2) != .TABLE {
        warn_invalid_value(L, FN, name, VALID)
        return 0
    }

    count := int(lua.rawlen(L, 2))

    // A table with keys but no list part, e.g. { a = "x" }, is not a list.
    if count == 0 {
        lua.pushnil(L)
        if lua.next(L, 2) != 0 {
            lua.pop(L, 2)
            warn_invalid_value(L, FN, name, VALID)
            return 0
        }
    }

    items := make([dynamic]string, 0, count, context.temp_allocator)
    for i in 1..=count {
        lua.rawgeti(L, 2, lua.Integer(i))
        if lua.type(L, -1) == .STRING {
            // The string stays valid after pop: the table still holds it.
            append(&items, lua_string(L, -1))
        } else {
            l.warning(.PROJECT_SETTINGS, fmt.tprintf(
                "%s: element %d for '%s' is %s, not a string. The element is skipped. Valid elements are strings, e.g. \"res://a.gd\".",
                FN, i, name, describe_lua_value(L, -1)))
        }
        lua.pop(L, 1)
    }

    apply(FN, name, encode_packed_string_array(items[:], context.temp_allocator), .PackedStringArray)
    return 0
}

lua_set_raw :: proc "c" (L: ^lua.State) -> i32 {
    context = runtime.default_context()
    FN :: "set_raw"

    name, ok := check_args(L, FN, "name (string) and value (Godot value text)", `set_raw("application/boot_splash/bg_color", "Color(0, 0, 0, 1)")`)
    if !ok {
        return 0
    }
    if lua.type(L, 2) != .STRING {
        warn_invalid_value(L, FN, name, `Godot value text in a string, e.g. "Vector2(0, 0)"`)
        return 0
    }

    value := strings.trim_space(lua_string(L, 2))
    if complete, reason := value_is_complete(value); !complete {
        l.warning(.PROJECT_SETTINGS, fmt.tprintf(
            "%s: invalid value %q for '%s': %s The setting is left unchanged. Valid values are one complete Godot value as written in project.godot, e.g. \"Vector2(0, 0)\" or '&\"name\"'.",
            FN, value, name, reason))
        return 0
    }

    // set_raw is the way to change a setting's type on purpose, so no type check.
    apply(FN, name, value, nil)
    return 0
}

lua_remove :: proc "c" (L: ^lua.State) -> i32 {
    context = runtime.default_context()
    FN :: "remove"

    name, ok := check_args(L, FN, "name (string)", `remove("application/config/icon")`, needs_value = false)
    if !ok {
        return 0
    }

    if !ps_remove(settings, name) {
        l.warning(.PROJECT_SETTINGS, fmt.tprintf("%s: '%s' does not exist. Nothing was removed.", FN, name))
        return 0
    }

    changes += 1
    l.info(.PROJECT_SETTINGS, fmt.tprintf("Removed '%s'", name))
    return 0
}

// ---------------------------------------------------------------------------
// Helpers shared by the callbacks
// ---------------------------------------------------------------------------

// Checks that the required parameters were passed and that the name is valid.
// Logs an error for missing parameters (rule 1) and a warning for an invalid
// name (rule 2). Returns the setting name on success.
@(private = "file")
check_args :: proc(L: ^lua.State, fn: string, params: string, example: string, needs_value := true) -> (name: string, ok: bool) {
    missing := ""
    switch {
    case lua.gettop(L) == 0:                     missing = "any parameters"
    case lua.type(L, 1) <= .NIL:                 missing = "a name"
    case needs_value && lua.type(L, 2) <= .NIL:  missing = "a value"
    }
    if missing != "" {
        l.error(.PROJECT_SETTINGS, fmt.tprintf(
            "%s was called without %s. It requires %s, e.g. %s. Nothing was changed.",
            fn, missing, params, example))
        return "", false
    }

    if lua.type(L, 1) != .STRING {
        l.warning(.PROJECT_SETTINGS, fmt.tprintf(
            "%s: invalid name %s. The setting is left unchanged. Valid names are strings, e.g. \"application/config/name\".",
            fn, describe_lua_value(L, 1)))
        return "", false
    }

    name = lua_string(L, 1)
    if valid, reason := validate_setting_name(name); !valid {
        l.warning(.PROJECT_SETTINGS, fmt.tprintf(
            "%s: invalid name %q: %s. The setting is left unchanged. Valid names are parts separated by '/', without spaces or the characters = ; \" [ ] \\, e.g. \"application/config/name\".",
            fn, name, reason))
        return "", false
    }

    return name, true
}

// Logs a warning for an invalid value (parameter 2).
@(private = "file")
warn_invalid_value :: proc(L: ^lua.State, fn: string, name: string, valid: string) {
    l.warning(.PROJECT_SETTINGS, fmt.tprintf(
        "%s: invalid value %s for '%s'. The setting is left unchanged. Valid values are %s.",
        fn, describe_lua_value(L, 2), name, valid))
}

// Stores an encoded value, unless it would change the type of an existing setting.
// shape = nil skips the type check (set_raw).
@(private = "file")
apply :: proc(fn: string, name: string, value: string, shape: Maybe(ValueShape)) {
    old_value := ""
    if index, found := find_setting(settings, name); found {
        old_value = settings.entries[index].value

        if new_shape, check := shape.?; check {
            old_shape := value_shape(old_value)
            if !shapes_compatible(old_shape, new_shape) {
                l.warning(.PROJECT_SETTINGS, fmt.tprintf(
                    "%s: '%s' is %s (%s), and %s would change it to %s. The setting is left unchanged. Use %s for this setting, or set_raw to change its type on purpose.",
                    fn, name, shape_name(old_shape), shorten(old_value), fn, shape_name(new_shape), setter_for(old_shape)))
                return
            }
        }
    }

    switch ps_set(settings, name, value) {
    case .Changed:
        l.info(.PROJECT_SETTINGS, fmt.tprintf("Changed '%s' from %s to %s", name, shorten(old_value), shorten(value)))
    case .Added:
        l.info(.PROJECT_SETTINGS, fmt.tprintf("Added '%s' = %s", name, shorten(value)))
    case .AddedSection:
        section, _ := split_setting_name(name)
        l.info(.PROJECT_SETTINGS, fmt.tprintf("Added '%s' = %s in new section [%s]", name, shorten(value), section))
    }
    changes += 1
}

// String and StringName can replace each other; an unknown old value is not checked.
@(private = "file")
shapes_compatible :: proc(old, new: ValueShape) -> bool {
    if old == .Unknown || old == new {
        return true
    }
    is_text :: proc(s: ValueShape) -> bool { return s == .String || s == .StringName }
    return is_text(old) && is_text(new)
}

// The Lua function that writes values of the given shape.
@(private = "file")
setter_for :: proc(shape: ValueShape) -> string {
    #partial switch shape {
    case .String:            return "set_string"
    case .StringName:        return "set_string_name"
    case .Int:               return "set_int"
    case .Float:             return "set_float"
    case .Bool:              return "set_bool"
    case .PackedStringArray: return "set_string_array"
    }
    return "set_raw"
}

// A Lua value as text for log messages: "abc", 42, true, nil, a table.
@(private = "file")
describe_lua_value :: proc(L: ^lua.State, idx: i32) -> string {
    #partial switch lua.type(L, idx) {
    case .NONE, .NIL: return "nil"
    case .STRING:     return fmt.tprintf("%q", lua_string(L, idx))
    case .BOOLEAN:    return lua.toboolean(L, idx) ? "true" : "false"
    case .NUMBER:
        if lua.isinteger(L, idx) {
            return fmt.tprintf("%d", lua.tointeger(L, idx))
        }
        return fmt.tprintf("%v", lua.tonumber(L, idx))
    }
    return fmt.tprintf("a %s", lua.typename(L, lua.type(L, idx)))
}

// A Lua string without copying. Only valid while the value is on the Lua stack
// (or referenced from Lua), so it must be cloned to keep it; ps_set does that.
@(private = "file")
lua_string :: proc(L: ^lua.State, idx: i32) -> string {
    n: c.size_t
    cstr := lua.tolstring(L, idx, &n)
    return strings.string_from_ptr(cast(^u8)cstr, int(n))
}

// First line of a value, at most 60 characters, for log messages.
@(private = "file")
shorten :: proc(value: string) -> string {
    v := value
    if nl := strings.index_byte(v, '\n'); nl >= 0 {
        v = fmt.tprintf("%s ...", strings.trim_right_space(v[:nl]))
    }
    if len(v) > 60 {
        v = fmt.tprintf("%s ...", v[:56])
    }
    return v
}
