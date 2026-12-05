package version

import "core:fmt"
import "core:strconv"
import "core:strings"
import "base:runtime"
import lua "vendor:lua/5.4"

import m "../models"
import l "../logger"
import u "../utils"

VersionParseError :: enum {
    None,
    Missing_Prefix,     // input doesn't start with the schema's prefix
    Missing_Number,     // expected digits for an element, found none
    Number_Too_Large,
    Missing_Separator,  // digits weren't followed by the expected separator
    Suffix_Mismatch,    // text after the last number isn't exactly the suffix
}

ver: ^m.Version
ver_schema: ^m.VersionSchema

// should return (ok: bool, changed: bool)
hook :: proc(args: ^m.Args, config: ^m.Config) {
    ctx := context
    L := u.new_lua_state(&ctx)
    defer lua.close(L)

    script_path := strings.clone_to_cstring(args.script_path)
    defer delete(script_path)

    if lua.L_dofile(L, script_path) != 0 {
        l.error(.VERSION, "Cannot run %s: %s", args.script_path, lua.tostring(L, -1))
        return
    }

    if !u.lua_require_function(L, "update_version") { // closes L when the function is missing
        l.info(.VERSION, "No 'update_version' function found in %s. Required.", args.script_path)
        return
    }
    
    ver = &config.version
    ver_schema = &config.version_schema

    register_api(L)

    // make copy of version
    //prev := version^ // creates a copy

    u.lua_pass_args(L, args)
    lua_pass_version(L, ver, ver_schema)
    u.lua_pass_config(L, config)

    if lua.pcall(L, 3, 0, 0) != 0 {
        // Don't save a half-finished set of changes.
        l.error(.VERSION, "Lua error in 'update_version': %s.", lua.tostring(L, -1))
        return
    }

    // check for changes
    //changed := prev != version^
    // compare versions
    // etc
}

register_api :: proc(L: ^lua.State) {
    lua.register(L, "set", lua_set)
}

lua_set :: proc "c" (L: ^lua.State) -> i32 {
    context = u.lua_callback_context(L)

    if lua.gettop(L) < 2 {
        l.error(.VERSION, "set(element, value) requires 2 arguments: element name and integer value")
        return 0
    }

    name, ok := u.get_string(L, 1)
    if !ok do return 0

    elem, found := element_from_name(name)
    if !found || elem not_in ver_schema.used {
        l.warning(.VERSION, "set: %q is not an element in the version schema. Version is unchanged. Valid elements: %v", name, ver_schema.used)
        return 0
    }

    if !lua.isinteger(L, 2) {
        l.warning(.VERSION, "set: value for %q must be an integer. Version is unchanged.", name)
        return 0
    }
    value := int(lua.tointeger(L, 2))
    if value < 0 {
        l.warning(.VERSION, "set: value for %q must be 0 or greater, got %d. Version is unchanged.", name, value)
        return 0
    }

    ver[elem] = value
    return 0
}

@(private = "file")
element_from_name :: proc(name: string) -> (m.VersionElement, bool) {
    for keyword, elem in m.VERSION_KEYWORDS {
        if keyword == name do return elem, true
    }
    return {}, false
}

lua_pass_version :: proc(L: ^lua.State, ver: ^m.Version, ver_schema: ^m.VersionSchema) {
    lua.newtable(L)

    for elem in ver_schema.used {
        lua.pushinteger(L, lua.Integer(ver[elem]))
        lua.setfield(L, -2, strings.clone_to_cstring(m.VERSION_KEYWORDS[elem], context.temp_allocator))
    }

    full := format_version(ver, ver_schema, context.temp_allocator)
    lua.pushlstring(L, cstring(raw_data(full)), len(full))
    lua.setfield(L, -2, "full_string")
}

default_version_schema :: proc() -> m.VersionSchema {
    return m.VersionSchema {
        prefix     = "",
        elements   = {.Major, .Minor, .Patch, .Build_Num},
        separators = {".", ".", ".", ""},   // the last one is the suffix
        count      = 4,
        used       = {.Major, .Minor, .Patch, .Build_Num},
    }
}

format_version :: proc(v: ^m.Version, schema: ^m.VersionSchema, allocator := context.allocator) -> string {
    sb := strings.builder_make(allocator)

    strings.write_string(&sb, schema.prefix)
    for i in 0..<schema.count {
        strings.write_int(&sb, v[schema.elements[i]])
        strings.write_string(&sb, schema.separators[i])
    }

    return strings.to_string(sb)
}

format_schema :: proc(schema: ^m.VersionSchema, allocator := context.allocator) -> string {
    sb := strings.builder_make(allocator)

    strings.write_string(&sb, schema.prefix)
    for i in 0..<schema.count {
        fmt.sbprintf(&sb, "%v", schema.elements[i])
        strings.write_string(&sb, schema.separators[i])
    }

    return strings.to_string(sb)
}

parse_version :: proc(str: string, schema: m.VersionSchema) -> (v: m.Version, err: VersionParseError) {
    rest := str

    if !strings.has_prefix(rest, schema.prefix) {
        return {}, .Missing_Prefix
    }
    rest = rest[len(schema.prefix):]

    for i in 0..<schema.count {
        // Read digits greedily. The schema guarantees no separator
        // starts with a digit, so this always stops at the right place.
        n := 0
        for n < len(rest) && rest[n] >= '0' && rest[n] <= '9' {
            n += 1
        }
        if n == 0 {
            return {}, .Missing_Number
        }

        value, ok := strconv.parse_int(rest[:n], 10)
        if !ok {
            return {}, .Number_Too_Large
        }
        v[schema.elements[i]] = value
        rest = rest[n:]

        sep := schema.separators[i]
        if i == schema.count - 1 {
            // The suffix must be all that's left
            if rest != sep {
                return {}, .Suffix_Mismatch
            }
        } else {
            if !strings.has_prefix(rest, sep) {
                return {}, .Missing_Separator
            }
            rest = rest[len(sep):]
        }
    }

    return v, .None
}
