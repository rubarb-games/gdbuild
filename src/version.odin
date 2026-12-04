package main

import "core:strings"
import "core:strconv"
import "core:fmt"

import l "logger"
import m "models"
import u "utils"

// TODO: rewrite

// default: 0.0.0-0

parse_version_string :: proc(v: ^m.Version, version_str: string) -> bool {
    version_clean := u.strip_whitespace(version_str)
    versions, err_parts := strings.split(version_clean, ".", context.temp_allocator)
    
    if err_parts != nil {
        l.info(.CONFIG, "Cannot extract build type or mode from version string: %s", version_clean)
        return false
    }

    if len(versions) != 3 {
        l.info(.CONFIG, "Version is not formatted correctly [major].[minor].[build_num]: %s", version_clean)
        return false
    }

    if major, ok := strconv.parse_int(versions[0]); ok {
        v.major = major
    }
    if minor, ok := strconv.parse_int(versions[1]); ok {
        v.minor = minor
    }

    patch_buildnum, err_pb := strings.split(versions[2], "-", context.temp_allocator)
    if err_pb != nil {
        l.warning(.CONFIG, "Could not split patch from buildnum in %q", versions[2])
        return false
    }

    if patch, ok := strconv.parse_int(patch_buildnum[0]); ok {
        v.patch = patch
    }
    if build_num, ok := strconv.parse_int(patch_buildnum[1]); ok {
        v.build_num = build_num
    }

    return true
}

print_version :: proc(v: ^m.Version) {
    u.table("| Version",
        {"major", v.major},
        {"minor", v.minor},
        {"patch", v.patch},
        {"build_num", v.build_num},
    )
}