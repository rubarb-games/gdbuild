package main

import "core:os"
import "core:fmt"
import "core:strings"
import "core:mem"

import u "utils"
import l "logger"
import m "models"
import v "version"
import "export_preset"
import "project_settings"

main :: proc() {
    // The tracking allocator wraps the real heap.
    // Let the arena allocator get its block from the tracker.
    // That way, the tracker can monitor all allocations.
    when ODIN_DEBUG {
        track: mem.Tracking_Allocator
        mem.tracking_allocator_init(&track, context.allocator)
        defer report_and_destroy(&track)
        context.allocator = mem.tracking_allocator(&track)
    }

    run_arena: mem.Dynamic_Arena
    mem.dynamic_arena_init(&run_arena)
    defer mem.dynamic_arena_destroy(&run_arena)
    context.allocator = mem.dynamic_arena_allocator(&run_arena)

    fmt.println("== gdbuild ========================================================\n")

    // Init build
    build := m.Build {
        // Default command line arguments
        args = {
            script_path = "./scripts/main.lua",
            verbose = false,
            live = false
        },
        // Default config
        config = {
            version_schema = v.default_version_schema(),
            repo_branch = "main",
        }
    }

    // Parse command line args, validate and prepare any values
    // that should immediately be set
    if !parse_args(&build) {
        os.exit(1)
    }

    print_args(&build.args)

    // Alternative: set the log level as a string (trace, debug, info, etc)
    if build.args.verbose {
        l.set_log_level(.TRACE)
    }

    // l.set_dump_location(args.log_dir, args.log_file)

    build.targets = make([]m.BuildTarget, len(build.args.platforms_arr))
    
    for platform, i in build.args.platforms_arr {
        build.targets[i] = m.BuildTarget {
            name = strings.clone(platform),
            export_preset = {},
        }
    }

    // Build Config
    if !config_hook(&build.config, &build.args) {
        os.exit(1)
    }

    print_config(&build.config)

    // post config:
    // * make directories
    // * download editor
    // * download eport templates
    // * checkout main repo

    // * checkout version repo
    // * get and verify the version files
    // * get version from args
    // * make copy of current version
    // > lua.update_version(current) [optional]
    // * if lua callback exists, but new version is not the same as current:
    //   * ABORT. Must make a change to version
    // * if lua callback does NOT exist:
    //   * bump build num
    // * print config and version info

    v.hook(&build.args, &build.config)

    // Could maybe pass a regex string from lua to odin, to instruct odin of how
    // to read the version string. Not everyone follows the same convention.
    // [0-9]+(major).[0-9]+(minor).[0-9]+(buildnum)
    // Something like this to indicate what a version string look like, and what
    // each part is called

    // When passing a full version string to args, buildnum should not be bumped.
    // That will allow the build pipeline to be distributed over multiple machines.
    // One machine gets the instructions, prepares the version number, then
    // delegates to other build units.


    // checkout from git

    // pre_build hook
    // * Would make it possible to make changes that are common for all build targets
    // * make it possible to trigger a re-import of assets from lua

    // duplicate project tree, once for each target?
    // * would make it safer to make changes per target

    for &build_target in build.targets {
        // Runs at the end of the loop, regardless of how the loop
        // ends
        defer free_all(context.temp_allocator)
        
        l.info(.CONFIG, "Current build target: %v", build_target.name)
        // Pass the individual componented of build, so that each hook cannot
        // get any other build targets.

        // Project Settings
        project_settings.hook(&build_target, &build.args, &build.config)

        // Export Preset
        // overwrites the preset
        if !export_preset.hook(&build_target, &build.args, &build.config) {
            l.error(.EXPORT_PRESET, "Could not execute hook for export presets. Abort the build for %s amd continue to the next.", build_target.name)
            continue
        }
        
        // pre_export hook
        // * expose a reimport_assets function to lua

        // export project

        // post_export hook
        // * get access to build dir and artifacts
        // * can add files to artifacts (like readme, whatever)

    }

    // update version repo
    // * unless a full version string was passed to args

    // for each artifact:

        // archive build
        // * if enabled

        // for each distribution target:
            // distribute

    if err := l.dump_log(); err != .None {
        fmt.eprintfln("Could not write log file: %v", err)
    }
}

create_build_targets :: proc(build: ^m.Build) {
    for platform, i in build.args.platforms_arr {
        build.targets[i] = m.BuildTarget {
            name = strings.clone(platform),
            export_preset = {},
        }
    }
}

report_and_destroy :: proc(track: ^mem.Tracking_Allocator) {
    for _, entry in track.allocation_map {
        fmt.eprintf("LEAK %v bytes @ %v\n", entry.size, entry.location)
    }
    for entry in track.bad_free_array {
        fmt.eprintf("BAD FREE %p @ %v\n", entry.memory, entry.location)
    }
    mem.tracking_allocator_destroy(track)
}
