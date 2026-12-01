package project_settings

import "core:fmt"
import "core:os"
import "core:strings"
import "core:slice"
import "core:path/filepath"
import "core:encoding/ini"
import "base:runtime"
import lua "vendor:lua/5.4"

import m "../models"
import l "../logger"
import u "../utils"

settings: ini.Map

hook :: proc(build_target: ^m.BuildTarget, 
			 args: ^m.Args, 
			 config: ^m.Config, 
			 version: ^m.Version) {
    
    L: ^lua.State
    L = lua.L_newstate()
    lua.L_openlibs(L) // add standard libs to lua script

    register_api(L, build_target)

    script_path := strings.clone_to_cstring(args.script_path)
    defer delete(script_path)
    lua.L_dofile(L, script_path)

    if !u.lua_require_function(L, "project_settings") {
        l.fatal(.PROJECT_SETTINGS, fmt.tprintf("No 'project_settings' function found in %s. Cannot make changes to project settings.", args.script_path))
        os.exit(1)
    }

    // load the project settings
    preset_path, join_err := filepath.join({config.folder_project_abs, "project.godot"})
    if join_err != nil {
        l.error(.PROJECT_SETTINGS, fmt.tprintf("Cannot create file path for ./project.godot. Project settings will not be updated."))
        return
    }

    settings, settings_err, settings_ok := ini.load_map_from_path(preset_path, context.allocator)
    if !settings_ok {
        l.error(.PROJECT_SETTINGS, fmt.tprintf("Could not load project settings from '%s'. Error: %v", preset_path, settings_err))
        return
    }
    defer ini.delete_map(settings)

    u.lua_pass_args(L, args)
    u.lua_pass_version(L, version)
    u.lua_pass_config(L, config)
    lua.pushstring(L, strings.clone_to_cstring(build_target.name))

    // Call the function
    if lua.pcall(L, 4, 0, 0) != 0 {
        err_msg := lua.tostring(L, -1)
        l.error(.PROJECT_SETTINGS, strings.clone_from_cstring(err_msg))
        fmt.println("Lua err: ", err_msg)
    }

    // set_required(ep)

    // Default to writing to project folder
    // preset_path, join_err := filepath.join({config.folder_project_abs, "project.godot"})
    // if join_err != nil {
    //     l.error(.CONFIG, fmt.tprintf("Cannot create file path for ./project.godot. Project settings will not be updated."))
    //     return
    // }

    // write_file(ep, preset_path)
    ini_str := ini.save_map_to_string(settings, context.allocator)
    defer delete(ini_str)
    write_err := os.write_entire_file_from_string(preset_path, ini_str)
    if write_err != nil {
        l.error(.PROJECT_SETTINGS, fmt.tprintf("Cannot write project settings to %s", preset_path))
    }
}

@(private = "file")
register_api :: proc(L: ^lua.State, build_target: ^m.BuildTarget) {
    lua.register(L, "set_string", lua_set_string)
    lua.register(L, "remove_setting", lua_remove_setting)
}

lua_set_string :: proc "c" (L: ^lua.State) -> i32 {
    context = runtime.default_context()

    section_name, section_ok := u.get_string(L, 1)
    if !section_ok {
        l.error(.PROJECT_SETTINGS, fmt.tprintf("Missing 'section' parameter from set_string. Cannot continue."))
        return 1
    }

    path, path_ok := u.get_string(L, 2)
    if !path_ok {
        l.error(.PROJECT_SETTINGS, fmt.tprintf("Missing 'path' parameter from set_string. Cannot continue."))
        return 1
    }

    value, value_ok := u.get_string(L, 3)
    if !value_ok {
        l.error(.PROJECT_SETTINGS, fmt.tprintf("Missing 'value' parameter from set_string. Cannot continue."))
        return 1
    }

    section, section_exists := settings[section_name]
    if !section_exists {
        settings[section_name] = make(map[string]string)
        section = settings[section_name]
    }

    section[path] = value
    return 0
}

lua_remove_setting :: proc "c" (L: ^lua.State) -> i32 {
    context = runtime.default_context()
    // if s, ok := u.get_string(L, 1); ok {
    //     ep.name = s
    // }
    return 0
}
