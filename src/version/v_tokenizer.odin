package version

import "core:strings"
import "base:runtime"

import m "../models"

SchemaError :: enum {
    None,
    No_Elements,
    Duplicate_Element,
    Missing_Separator,         // two elements back to back
    Separator_Starts_With_Digit,
}

@(rodata)
VERSION_KEYWORDS := [m.VersionElement]string {
    .Major     = "major",
    .Minor     = "minor",
    .Patch     = "patch",
    .Build_Num = "build_num",
}

tokenize_schema :: proc(schema_str: string, allocator := context.allocator) -> (schema: m.VersionSchema, err: SchemaError) {
    literal_start := 0
    i := 0

    for i < len(schema_str) {
        elem, ok := match_keyword(schema_str[i:])
        if !ok {
            i += 1
            continue
        }

        if elem in schema.used {
            return {}, .Duplicate_Element
        }

        literal := schema_str[literal_start:i]
        if schema.count == 0 {
            schema.prefix = literal
        } else {
            if literal == ""             do return {}, .Missing_Separator
            if starts_with_digit(literal) do return {}, .Separator_Starts_With_Digit
            schema.separators[schema.count - 1] = literal
        }

        schema.elements[schema.count] = elem
        schema.used += {elem}
        schema.count += 1

        i += len(VERSION_KEYWORDS[elem])
        literal_start = i
    }

    if schema.count == 0 {
        return {}, .No_Elements
    }

    suffix := schema_str[literal_start:]
    if starts_with_digit(suffix) {
        return {}, .Separator_Starts_With_Digit
    }
    schema.separators[schema.count - 1] = suffix

    // Slices point into the Lua-owned string: clone only once it's valid
    schema.prefix = strings.clone(schema.prefix, allocator)
    for j in 0..<schema.count {
        schema.separators[j] = strings.clone(schema.separators[j], allocator)
    }
    return schema, .None
}

@(private = "file")
match_keyword :: proc(s: string) -> (m.VersionElement, bool) {
    for keyword, elem in VERSION_KEYWORDS {
        if strings.has_prefix(s, keyword) do return elem, true
    }
    return {}, false
}

@(private = "file")
starts_with_digit :: proc(s: string) -> bool {
    return len(s) > 0 && s[0] >= '0' && s[0] <= '9'
}
