package main

import "core:os"
import "core:flags"
import "core:strings"

import m "models"
import l "logger"
import u "utils"
import v "version"

parse_args :: proc(build: ^m.Build) -> bool {
    err := flags.parse(&build.args, os.args[1:])
    if err != nil {
        l.fatal(.CONFIG, "Error parsing arguments: %v", err)
        stderr_stream := os.to_stream(os.stderr)
        flags.write_usage(stderr_stream, m.Args, os.args[0])
        return false
    }

    valid := true

    if build.args.version != "" {
        if build.args.version_schema == "" {
            l.error(.ARGS, "Version is passed as argument, but schema is missing. Cannot parse version. Abort.")
            valid = false
        
        } else {
            schema, schema_err := v.tokenize_schema(build.args.version_schema)
            if schema_err != .None {
                l.error(.VERSION, "Cannot parse the version schema from '%s'. Error: %v", build.args.version_schema, schema_err)
                valid = false
            } else {
                build.config.version_schema = schema
                if version, err := v.parse_version(build.args.version, schema); err == .None {
                    build.config.version_schema = schema
                } else {
                    l.error(.VERSION, "Cannot parse version from command line arguments '%s'. Error: %v", build.args.version, err)
                    valid = false
                }
            }
        }
    }

    platforms_str := u.strip_whitespace(build.args.platforms)
    platforms := strings.split(platforms_str, ",", context.temp_allocator)
    build.args.platforms_arr = make([]string, len(platforms))
    for p, i in platforms {
        build.args.platforms_arr[i] = p
    }

    build.config.build_type = build.args.build_type
    build.config.build_mode = build.args.build_mode

    if script_path_abs, ok := u.get_absolute_path(context.temp_allocator, build.args.script_path); !ok {
        l.fatal(.ARGS, "Cannot find main lua script at %s", build.args.script_path)
        valid = false
    }

    return valid
}

print_args :: proc(args: ^m.Args) {
    u.table("| Arguments",
        {"script_path", args.script_path},
        {"live", args.live},
        {"version", args.version},
        {"version_schema", args.version_schema},
        {"verbose", args.verbose},
        {"build_type", args.build_type},
        {"build_mode", args.build_mode},
        {"platforms", args.platforms},
    )
}
