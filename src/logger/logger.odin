package logger

import "core:os"
import "core:fmt"
import "core:time"
import "core:strings"
import "core:path/filepath"

LogType :: enum {
    TRACE,   // Very detailed information (every file loaded, every function called)
    DEBUG,   // Useful during development
    INFO,    // Normal progress
    WARNING, // Something unexpected but recoverable
    ERROR,   // An operation failed
    FATAL,   // The project cannot continue
}

LogCategory :: enum {
    ARGS,
    CONFIG,
    GIT,
    BUILD_TARGET,
    EXPORT_PRESET,
    PROJECT_SETTINGS,
    ASSETS,
    ARCHIVE,
    PLATFORM,
    DISTRIBUTION,
    PROJECT_SETTINGS,
}

LogEntry :: struct {
    time : time.Time,
    level : LogType,
    category: LogCategory,
    message : string
}

Dump_Error :: enum {
    None,
    Missing_Directory,
    Missing_File_Name,
    Directory_Not_Found,
    Write_Failed,
}

dump_dir: string
dump_filename: string
entries: [dynamic]LogEntry
log_level := LogType.INFO 

set_log_level :: proc(level: LogType) {
    log_level = level
}

set_dump_location :: proc(dir: string, file_name: string) {
    dump_dir      = strings.clone(dir)
    dump_filename = strings.clone(file_name)
}

log :: proc(level: LogType, category: LogCategory, message: string) {
    if level < log_level {
        return
    }

    entry := LogEntry{
        time     = time.now(),
        level    = level,
        category = category,
        message  = strings.clone(message),
    }

    append(&entries, entry)

    hour, minute, second := time.clock_from_time(entry.time)
    fmt.printfln("%s %s",
        colorize_tags(fmt.tprintf("[%02d:%02d:%02d] [%v] [%v]", 
            hour, minute, second,
            entry.level, 
            entry.category), 
        level),
    colorize_msg(entry.message, level))
}

trace :: proc(category: LogCategory, format: string, args: ..any) {
    log(.TRACE, category, fmt.tprintf(format, ..args))
}

debug :: proc(category: LogCategory, format: string, args: ..any) {
    log(.DEBUG, category, fmt.tprintf(format, ..args))
}

info :: proc(category: LogCategory, format: string, args: ..any) {
    log(.INFO, category, fmt.tprintf(format, ..args))
}

warning :: proc(category: LogCategory, format: string, args: ..any) {
    log(.WARNING, category, fmt.tprintf(format, ..args))
}

error :: proc(category: LogCategory, format: string, args: ..any) {
    log(.ERROR, category, fmt.tprintf(format, ..args))
}

fatal :: proc(category: LogCategory, format: string, args: ..any) {
    log(.FATAL, category, fmt.tprintf(format, ..args))
}

@(private = "file")
colorize_tags :: proc(msg: string, log_type: LogType) -> string {
    switch log_type {
    case .TRACE: return white(msg)
    case .DEBUG: return white(msg)
    case .INFO: return green(msg)
    case .WARNING: return yellow(msg)
    case .ERROR: return red(msg)
    case .FATAL: return on_bright_red(msg)
    case: return white(msg)
    }
}

@(private = "file")
colorize_msg :: proc(msg: string, log_type: LogType) -> string {
    switch log_type {
    case .TRACE: return white(msg)
    case .DEBUG: return white(msg)
    case .INFO: return green(msg)
    case .WARNING: return yellow(msg)
    case .ERROR: return red(msg)
    case .FATAL: return bright_red(msg)
    case: return white(msg)
    }
}

dump_log :: proc() -> Dump_Error {
    if dump_dir == "" do return .Missing_Directory
    if dump_filename == "" do return .Missing_File_Name
    if !os.is_directory(dump_dir) do return .Directory_Not_Found

    path, join_err := filepath.join({dump_dir, dump_filename}, context.temp_allocator)
    if join_err != nil do return .Write_Failed

    sb := strings.builder_make(context.temp_allocator)
    for entry in entries {
        hour, minute, second := time.clock_from_time(entry.time)
        fmt.sbprintfln(&sb, "[%02d:%02d:%02d] [%v] [%v] %s",
            hour, minute, second,
            entry.level, entry.category, entry.message)
    }

    if os.write_entire_file_from_string(path, strings.to_string(sb)) != nil {
        return .Write_Failed
    }
    
    return .None
}
