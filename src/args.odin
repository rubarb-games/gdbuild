package main

import "core:os"
import "core:flags"
import "core:strings"

import m "models"
import l "logger"
import u "utils"

parse_args :: proc(args: ^m.Args) -> bool {
    err := flags.parse(args, os.args[1:])
    if err != nil {
        l.fatal(.CONFIG, "Error parsing arguments: %v", err)
        stderr_stream := os.to_stream(os.stderr)
        flags.write_usage(stderr_stream, m.Args, os.args[0])
        return false
    }

    platforms_str := u.strip_whitespace(args.platforms)
    platforms := strings.split(platforms_str, ",", context.temp_allocator)
    args.platforms_arr = make([]string, len(platforms))
    for p, i in platforms {
        args.platforms_arr[i] = p
    }
    return true
}

validate_args :: proc(args: ^m.Args) -> bool {
    valid := true
    if script_path_abs, ok := u.get_absolute_path(context.temp_allocator, args.script_path); !ok {
        l.fatal(.ARGS, "Cannot find main lua script at %s", args.script_path)
        valid = false
    }
    return valid
}

print_args :: proc(args: ^m.Args) {
    u.table("| Arguments",
        {"script_path", args.script_path},
        {"live", args.live},
        {"version", args.version},
        {"verbose", args.verbose},
        {"build_type", args.build_type},
        {"build_mode", args.build_mode},
        {"platforms", args.platforms},
    )
}
