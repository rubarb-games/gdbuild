package project_settings

// Parsing of project.godot into a list of entries (see m.ProjectSettings).
//
// The parser only understands the outer structure of the file:
//   ; comment
//   [section]
//   key=value
// Values are kept as raw Godot text. Their extent is found by skim_value, which
// only knows about strings, brackets and comments, so the parser never needs to
// understand Godot's types (Vector2(...), Object(...), dictionaries, ...).
//
// Nothing in this file changes a ProjectSettings document after it is parsed.

import "core:fmt"
import "core:mem/virtual"
import "core:os"
import "core:strings"

import m "../models"
import l "../logger"

UTF8_BOM :: "\xEF\xBB\xBF"

// The kind of a raw value, worked out from its first characters.
// Used to check that an edit keeps the type of a setting.
ValueShape :: enum {
    Unknown,
    Nil,               // null
    Bool,              // true / false
    Int,               // 42, -1
    Float,             // 1.0, 1e-05, inf, nan
    String,            // "text"
    StringName,        // &"text"
    PackedStringArray, // PackedStringArray("a", "b")
    Array,             // [1, 2]
    Dictionary,        // { "a": 1 }
    Constructor,       // any other Name(...) or Name[...](...), e.g. Vector2(0, 0)
}

// Reads and parses a project.godot file.
// Logs an error with the line number and returns ok = false if the file cannot be parsed.
ps_load :: proc(path: string) -> (ps: ^m.ProjectSettings, ok: bool) {
    ps = new(m.ProjectSettings)
    if err := virtual.arena_init_growing(&ps.arena); err != nil {
        l.error(.PROJECT_SETTINGS, fmt.tprintf("Cannot allocate memory for project settings: %v", err))
        free(ps)
        return nil, false
    }
    ps.allocator = virtual.arena_allocator(&ps.arena)

    data, err := os.read_entire_file_from_path(path, ps.allocator)
    if err != nil {
        l.error(.PROJECT_SETTINGS, fmt.tprintf("Cannot read project settings at '%s': %v", path, err))
        ps_destroy(ps)
        return nil, false
    }

    ps.path = strings.clone(path, ps.allocator)
    ps.source = string(data)
    ps.entries = make([dynamic]m.ProjectSettingsEntry, ps.allocator)

    if !ps_parse(ps) {
        ps_destroy(ps)
        return nil, false
    }

    return ps, true
}

// Frees the document and everything allocated for it, including edited values.
ps_destroy :: proc(ps: ^m.ProjectSettings) {
    if ps == nil {
        return
    }
    virtual.arena_destroy(&ps.arena)
    free(ps)
}

// Splits ps.source into entries. Replaces any existing entries.
ps_parse :: proc(ps: ^m.ProjectSettings) -> bool {
    context.allocator = ps.allocator // decoded keys are allocated in the document's arena

    s := ps.source
    pos := 0
    line := 1
    section := ""

    clear(&ps.entries)

    ps.bom = strings.has_prefix(s, UTF8_BOM)
    if ps.bom {
        pos = len(UTF8_BOM)
    }
    ps.newline = strings.contains(s, "\r\n") ? "\r\n" : "\n"

    for pos < len(s) {
        line_start := pos

        // Skip indentation to find out what kind of line this is.
        i := pos
        for i < len(s) && is_inline_space(s[i]) {
            i += 1
        }

        // Blank line
        if i >= len(s) || s[i] == '\n' {
            end := line_end(s, i)
            append(&ps.entries, m.ProjectSettingsEntry{kind = .Blank, section = section, prefix = s[line_start:end]})
            pos = end
            line += 1
            continue
        }

        switch s[i] {
        case ';':
            end := line_end(s, i)
            append(&ps.entries, m.ProjectSettingsEntry{kind = .Comment, section = section, prefix = s[line_start:end]})
            pos = end
            line += 1

        case '[':
            close, found := find_section_close(s, i + 1)
            if !found {
                parse_error(ps, line, "Section header is missing its closing ']'.")
                return false
            }
            section = strings.trim_space(s[i + 1:close])
            end := line_end(s, close)
            append(&ps.entries, m.ProjectSettingsEntry{kind = .Section, section = section, prefix = s[line_start:end]})
            pos = end
            line += 1

        case:
            key, eq, key_err := parse_key(s, i)
            if key_err != "" {
                parse_error(ps, line, key_err)
                return false
            }

            value_start := eq + 1
            for value_start < len(s) && is_inline_space(s[value_start]) {
                value_start += 1
            }
            if value_start >= len(s) || s[value_start] == '\n' || s[value_start] == ';' {
                parse_error(ps, line, fmt.tprintf("Setting '%s' has no value.", key))
                return false
            }

            value_end, newlines, value_err := skim_value(s, value_start, strict = false)
            if value_err != "" {
                parse_error(ps, line, fmt.tprintf("Setting '%s': %s", key, value_err))
                return false
            }

            end := line_end(s, value_end)
            append(&ps.entries, m.ProjectSettingsEntry{
                kind    = .Setting,
                section = section,
                key     = key,
                prefix  = s[line_start:value_start],
                value   = s[value_start:value_end],
                suffix  = s[value_end:end],
            })
            pos = end
            line += 1 + newlines
        }
    }

    return true
}

// Finds the end of a raw value starting at s[start].
//
// A value ends at the first newline or ';' comment that is outside any string and
// outside any (), [] or {} pair, or at the end of the text. Returns the index just
// after the last character of the value (trailing whitespace is not included) and
// how many newlines the value spans.
//
// With strict = true, a value made of several space-separated parts at the top
// level (e.g. "1 2") is an error. Godot would read the second part as a new key and
// fail, so this is used to validate text from set_raw.
skim_value :: proc(s: string, start: int, strict: bool) -> (end: int, newlines: int, err: string) {
    depth := 0
    i := start
    last := start // index after the last character that belongs to the value
    gap := false  // whitespace seen at depth 0 after the value started

    for i < len(s) {
        c := s[i]

        switch c {
        case ' ', '\t', '\r':
            if depth == 0 && i > start {
                gap = true
            }
            i += 1
            continue

        case '\n':
            if depth == 0 {
                return last, newlines, ""
            }
            newlines += 1
            i += 1
            continue

        case ';':
            if depth == 0 {
                return last, newlines, ""
            }
            for i < len(s) && s[i] != '\n' {
                i += 1
            }
            continue
        }

        if strict && depth == 0 && gap {
            return last, newlines, "Expected a single value, but found more text after it."
        }
        gap = false

        switch c {
        case '"':
            // Strings may contain escaped quotes and raw newlines.
            i += 1
            for {
                if i >= len(s) {
                    return last, newlines, "String is missing its closing '\"'."
                }
                if s[i] == '\\' {
                    if i + 1 < len(s) && s[i + 1] == '\n' {
                        newlines += 1
                    }
                    i += 2
                    continue
                }
                if s[i] == '\n' {
                    newlines += 1
                }
                if s[i] == '"' {
                    break
                }
                i += 1
            }

        case '(', '[', '{':
            depth += 1

        case ')', ']', '}':
            depth -= 1
            if depth < 0 {
                return last, newlines, fmt.tprintf("Unexpected '%c' without a matching opening bracket.", c)
            }
        }

        i += 1
        last = i
    }

    if depth != 0 {
        return last, newlines, "Value is missing a closing bracket."
    }
    return last, newlines, ""
}

// Reports whether text is exactly one complete Godot value: balanced brackets,
// terminated strings, no comments or extra text at the top level.
value_is_complete :: proc(text: string) -> (ok: bool, err: string) {
    t := strings.trim_space(text)
    if t == "" {
        return false, "The value is empty."
    }
    if t[0] == ';' {
        return false, "The value starts with a ';' comment."
    }

    end, _, skim_err := skim_value(t, 0, strict = true)
    if skim_err != "" {
        return false, skim_err
    }
    if end != len(t) {
        return false, "Expected a single value, but found more text after it."
    }
    return true, ""
}

// Works out the kind of a raw value from its first characters.
value_shape :: proc(value: string) -> ValueShape {
    v := strings.trim_space(value)
    if v == "" {
        return .Unknown
    }

    switch v {
    case "null":                          return .Nil
    case "true", "false":                 return .Bool
    case "inf", "-inf", "inf_neg", "nan": return .Float
    }

    switch v[0] {
    case '"': return .String
    case '[': return .Array
    case '{': return .Dictionary
    case '&', '@':
        if len(v) > 1 && v[1] == '"' {
            return .StringName
        }
        return .Unknown
    }

    if is_number_start(v) {
        digits := v[1:] if v[0] == '-' || v[0] == '+' else v
        for c in transmute([]u8)digits {
            switch c {
            case '0'..='9':
            case '.', 'e', 'E', '-', '+':
                return .Float
            case:
                return .Unknown
            }
        }
        return .Int
    }

    if strings.has_prefix(v, "PackedStringArray(") {
        return .PackedStringArray
    }

    // Identifier followed by '(' or '[' : Vector2(...), Object(...), Array[int]([...])
    n := 0
    for n < len(v) && is_identifier_char(v[n]) {
        n += 1
    }
    if n > 0 && n < len(v) && (v[n] == '(' || v[n] == '[') {
        return .Constructor
    }

    return .Unknown
}

// Human readable name of a shape, for log messages.
shape_name :: proc(shape: ValueShape) -> string {
    switch shape {
    case .Unknown:           return "an unknown value"
    case .Nil:               return "null"
    case .Bool:              return "a bool"
    case .Int:               return "an int"
    case .Float:             return "a float"
    case .String:            return "a String"
    case .StringName:        return "a StringName"
    case .PackedStringArray: return "a PackedStringArray"
    case .Array:             return "an Array"
    case .Dictionary:        return "a Dictionary"
    case .Constructor:       return "a Godot type such as Vector2 or Color"
    }
    return "an unknown value"
}

// ---------------------------------------------------------------------------
// Lookup helpers
// ---------------------------------------------------------------------------

// Splits a full setting name the same way Godot does when saving:
// everything before the first '/' is the section.
//   "application/config/name" -> "application", "config/name"
//   "config_version"          -> "",            "config_version"
split_setting_name :: proc(name: string) -> (section: string, key: string) {
    slash := strings.index_byte(name, '/')
    if slash < 0 {
        return "", name
    }
    return name[:slash], name[slash + 1:]
}

// Finds the entry of a setting by its full name, e.g. "application/config/name".
// If the key appears more than once, the last one is returned, because that is
// the one Godot uses.
find_setting :: proc(ps: ^m.ProjectSettings, name: string) -> (index: int, found: bool) {
    section, key := split_setting_name(name)
    #reverse for e, i in ps.entries {
        if e.kind == .Setting && e.section == section && e.key == key {
            return i, true
        }
    }
    return -1, false
}

// Finds the header entry of a section. The top-level section ("") has no header
// and is never found.
find_section :: proc(ps: ^m.ProjectSettings, section: string) -> (index: int, found: bool) {
    for e, i in ps.entries {
        if e.kind == .Section && e.section == section {
            return i, true
        }
    }
    return -1, false
}

// Index where a new setting in the given section should be inserted: right after
// the section's last setting, or right after its header if it has none.
// For the top-level section without settings, this is before the first header.
// found = false if a named section does not exist.
section_insert_index :: proc(ps: ^m.ProjectSettings, section: string) -> (index: int, found: bool) {
    #reverse for e, i in ps.entries {
        if e.kind == .Setting && e.section == section {
            return i + 1, true
        }
    }

    if section == "" {
        for e, i in ps.entries {
            if e.kind == .Section {
                return i, true
            }
        }
        return len(ps.entries), true
    }

    header, has_header := find_section(ps, section)
    if !has_header {
        return -1, false
    }
    return header + 1, true
}

// ---------------------------------------------------------------------------
// Internal helpers
// ---------------------------------------------------------------------------

@(private = "file")
parse_error :: proc(ps: ^m.ProjectSettings, line: int, message: string) {
    l.error(.PROJECT_SETTINGS, fmt.tprintf("Cannot parse '%s', line %d: %s", ps.path, line, message))
}

// Reads a key up to its '='. Returns the decoded key and the index of the '='.
@(private = "file")
parse_key :: proc(s: string, start: int) -> (key: string, eq: int, err: string) {
    i := start

    if s[i] == '"' {
        // Quoted key: Godot quotes keys that contain spaces, '=', ';', '[', ']', '"' or non-ASCII.
        close := i + 1
        has_escape := false
        for close < len(s) && s[close] != '"' && s[close] != '\n' {
            if s[close] == '\\' {
                has_escape = true
                close += 1
            }
            close += 1
        }
        if close >= len(s) || s[close] != '"' {
            return "", -1, "Quoted key is missing its closing '\"'."
        }
        key = unescape_key(s[i + 1:close]) if has_escape else s[i + 1:close]
        i = close + 1
        for i < len(s) && is_inline_space(s[i]) {
            i += 1
        }
        if i >= len(s) || s[i] != '=' {
            return "", -1, fmt.tprintf("Expected '=' after key '%s'.", key)
        }
        return key, i, ""
    }

    for i < len(s) && s[i] != '=' && s[i] != '\n' {
        i += 1
    }
    if i >= len(s) || s[i] != '=' {
        return "", -1, fmt.tprintf("Expected 'key=value', found '%s'.", strings.trim_space(s[start:i]))
    }
    return strings.trim_space(s[start:i]), i, ""
}

// Decodes the escapes Godot uses in quoted keys (c_escape). The result is allocated.
@(private = "file")
unescape_key :: proc(s: string) -> string {
    sb := strings.builder_make()
    for i := 0; i < len(s); i += 1 {
        c := s[i]
        if c == '\\' && i + 1 < len(s) {
            i += 1
            switch s[i] {
            case 'n': strings.write_byte(&sb, '\n')
            case 't': strings.write_byte(&sb, '\t')
            case 'r': strings.write_byte(&sb, '\r')
            case:     strings.write_byte(&sb, s[i])
            }
            continue
        }
        strings.write_byte(&sb, c)
    }
    return strings.to_string(sb)
}

// Index of the closing ']' of a section header. A backslash escapes the next character.
@(private = "file")
find_section_close :: proc(s: string, start: int) -> (index: int, found: bool) {
    for i := start; i < len(s) && s[i] != '\n'; i += 1 {
        if s[i] == '\\' {
            i += 1
            continue
        }
        if s[i] == ']' {
            return i, true
        }
    }
    return -1, false
}

// Index just after the newline that ends the line containing s[from], or len(s).
@(private = "file")
line_end :: proc(s: string, from: int) -> int {
    nl := strings.index_byte(s[from:], '\n')
    if nl < 0 {
        return len(s)
    }
    return from + nl + 1
}

@(private = "file")
is_inline_space :: proc(c: u8) -> bool {
    return c == ' ' || c == '\t' || c == '\r'
}

@(private = "file")
is_identifier_char :: proc(c: u8) -> bool {
    return (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z') || (c >= '0' && c <= '9') || c == '_'
}

@(private = "file")
is_number_start :: proc(v: string) -> bool {
    c := v[0]
    if c >= '0' && c <= '9' {
        return true
    }
    if (c == '-' || c == '+' || c == '.') && len(v) > 1 {
        n := v[1]
        return (n >= '0' && n <= '9') || n == '.'
    }
    return false
}
