package project_settings

// Changing a ProjectSettings document and writing it back to text and to disk.
//
// - Encoders turn Odin values into Godot value text (the same text Godot writes).
// - ps_set / ps_remove change the document. Every string they store is cloned
//   into the document's arena, so callers may pass temporary strings.
// - ps_to_string / ps_save produce the file. Untouched entries are written
//   exactly as they were read.
//
// Nothing in this file knows about Lua.

import "core:fmt"
import "core:math"
import "core:os"
import "core:strconv"
import "core:strings"

import m "../models"
import l "../logger"

SetResult :: enum {
    Changed,      // an existing setting got a new value
    Added,        // a new setting was added to an existing section
    AddedSection, // a new setting was added together with a new section
}

// ---------------------------------------------------------------------------
// Encoders: Odin value -> Godot value text
// ---------------------------------------------------------------------------

// "text" or, with string_name, &"text". Escapes '\' and '"' like Godot does;
// newlines are kept as real newlines, which Godot reads back fine.
encode_string :: proc(s: string, string_name := false, allocator := context.allocator) -> string {
    sb := strings.builder_make(allocator)
    if string_name {
        strings.write_byte(&sb, '&')
    }
    strings.write_byte(&sb, '"')
    for i in 0..<len(s) {
        c := s[i]
        if c == '\\' || c == '"' {
            strings.write_byte(&sb, '\\')
        }
        strings.write_byte(&sb, c)
    }
    strings.write_byte(&sb, '"')
    return strings.to_string(sb)
}

encode_int :: proc(value: i64, allocator := context.allocator) -> string {
    return fmt.aprintf("%d", value, allocator = allocator)
}

// Shortest text that reads back as the same number. Whole numbers keep ".0",
// otherwise Godot would read the value as an int.
encode_float :: proc(value: f64, allocator := context.allocator) -> string {
    if math.is_nan(value) {
        return strings.clone("nan", allocator)
    }
    if math.is_inf(value) {
        return strings.clone(value > 0 ? "inf" : "-inf", allocator)
    }

    buf: [64]u8
    text := strconv.write_float(buf[:], value, 'g', -1, 64)
    text = strings.trim_prefix(text, "+")

    if !strings.contains_any(text, ".e") {
        return fmt.aprintf("%s.0", text, allocator = allocator)
    }
    return strings.clone(text, allocator)
}

encode_bool :: proc(value: bool, allocator := context.allocator) -> string {
    return strings.clone(value ? "true" : "false", allocator)
}

// PackedStringArray("a", "b"), or PackedStringArray() when empty.
encode_packed_string_array :: proc(items: []string, allocator := context.allocator) -> string {
    sb := strings.builder_make(allocator)
    strings.write_string(&sb, "PackedStringArray(")
    for item, i in items {
        if i > 0 {
            strings.write_string(&sb, ", ")
        }
        strings.write_string(&sb, encode_string(item, allocator = context.temp_allocator))
    }
    strings.write_byte(&sb, ')')
    return strings.to_string(sb)
}

// ---------------------------------------------------------------------------
// Editing
// ---------------------------------------------------------------------------

// Checks that a full setting name can be written as an unquoted key.
// Valid: "application/config/name", "config_version", "audio/default.web"
validate_setting_name :: proc(name: string) -> (ok: bool, reason: string) {
    if name == "" {
        return false, "the name is empty"
    }
    if name[0] == '/' || name[len(name) - 1] == '/' || strings.contains(name, "//") {
        return false, "the name has an empty part between '/' characters"
    }
    for i in 0..<len(name) {
        c := name[i]
        if c <= ' ' || c > '~' || c == '=' || c == ';' || c == '"' || c == '[' || c == ']' || c == '\\' {
            return false, fmt.tprintf("the name contains the character %q", rune(c))
        }
    }
    return true, ""
}

// Sets the raw value text of a setting, adding the setting (and its section)
// if it does not exist. The value must be complete Godot value text, e.g. the
// output of an encoder or text checked with value_is_complete.
// The name must have been checked with validate_setting_name.
ps_set :: proc(ps: ^m.ProjectSettings, name: string, value: string) -> SetResult {
    owned_value := strings.clone(value, ps.allocator)

    if index, found := find_setting(ps, name); found {
        ps.entries[index].value = owned_value
        return .Changed
    }

    section, key := split_setting_name(name)
    section = strings.clone(section, ps.allocator)
    key = strings.clone(key, ps.allocator)

    setting := m.ProjectSettingsEntry{
        kind    = .Setting,
        section = section,
        key     = key,
        prefix  = strings.concatenate({key, "="}, ps.allocator),
        value   = owned_value,
        suffix  = ps.newline,
    }

    if index, found := section_insert_index(ps, section); found {
        ensure_newline_before(ps, index)
        inject_at(&ps.entries, index, setting)
        return .Added
    }

    // New section. Godot writes sections in alphabetical order, so insert it
    // before the first section that sorts after it. That keeps the diff small
    // when the editor saves the file later.
    header := m.ProjectSettingsEntry{
        kind    = .Section,
        section = section,
        prefix  = strings.concatenate({"[", section, "]", ps.newline}, ps.allocator),
    }
    blank := m.ProjectSettingsEntry{kind = .Blank, section = section, prefix = ps.newline}

    insert_at := len(ps.entries)
    for e, i in ps.entries {
        if e.kind == .Section && e.section > section {
            insert_at = i
            break
        }
    }

    // Same layout as Godot: a blank line after the header and between sections.
    if insert_at < len(ps.entries) {
        // [new] / blank / setting / blank, followed by the next section's header
        inject_at(&ps.entries, insert_at, header, blank, setting, blank)
    } else {
        // At the end of the file: blank / [new] / blank / setting
        ensure_newline_before(ps, insert_at)
        needs_blank := insert_at > 0 && ps.entries[insert_at - 1].kind != .Blank
        if needs_blank {
            append(&ps.entries, blank)
        }
        append(&ps.entries, header, blank, setting)
    }
    return .AddedSection
}

// Removes a setting. Removes every occurrence if the key appears more than once.
// The section header is kept, even if the section becomes empty.
ps_remove :: proc(ps: ^m.ProjectSettings, name: string) -> (removed: bool) {
    for {
        index, found := find_setting(ps, name)
        if !found {
            return removed
        }
        ordered_remove(&ps.entries, index)
        removed = true
    }
}

// ---------------------------------------------------------------------------
// Output
// ---------------------------------------------------------------------------

// Joins all entries back into the text of project.godot.
// A document without edits produces exactly the text it was parsed from.
ps_to_string :: proc(ps: ^m.ProjectSettings, allocator := context.allocator) -> string {
    sb := strings.builder_make(allocator)

    if ps.bom {
        strings.write_string(&sb, UTF8_BOM)
    }

    for e in ps.entries {
        strings.write_string(&sb, e.prefix)
        if e.kind == .Setting {
            strings.write_string(&sb, e.value)
            strings.write_string(&sb, e.suffix)
        }
    }

    return strings.to_string(sb)
}

// Writes the document to path, or to the file it was read from if path is empty.
ps_save :: proc(ps: ^m.ProjectSettings, path := "") -> bool {
    target := path if path != "" else ps.path

    text := ps_to_string(ps)
    defer delete(text)

    if err := os.write_entire_file_from_string(target, text); err != nil {
        l.error(.PROJECT_SETTINGS, fmt.tprintf("Cannot write project settings to '%s': %v", target, err))
        return false
    }

    l.info(.PROJECT_SETTINGS, fmt.tprintf("Wrote project settings to '%s'", target))
    return true
}

// ---------------------------------------------------------------------------
// Internal helpers
// ---------------------------------------------------------------------------

// Makes sure the entry before index ends with a newline, so that text inserted
// at index starts on its own line. Only needed when the file has no final newline.
@(private = "file")
ensure_newline_before :: proc(ps: ^m.ProjectSettings, index: int) {
    if index <= 0 {
        return
    }
    prev := &ps.entries[index - 1]
    if prev.kind == .Setting {
        if !strings.has_suffix(prev.suffix, "\n") {
            prev.suffix = strings.concatenate({prev.suffix, ps.newline}, ps.allocator)
        }
    } else if !strings.has_suffix(prev.prefix, "\n") {
        prev.prefix = strings.concatenate({prev.prefix, ps.newline}, ps.allocator)
    }
}
