# Memory review: leaks, Lua garbage collection, memory management

Read-only review of every `.odin` file in `src/`.

Overall, the Lua→Odin path is now mostly safe: after the `get_string` fix, the remaining risks are elsewhere. The bigger issues are **temporary strings stored in long-lived structures** (bugs waiting to happen) and **unclear ownership**. Most leaks follow from that, so the findings are ordered by risk, not by file.

## 1. Values from Lua lost to garbage collection

| Where | Status |
|---|---|
| `u.get_string` | **Fixed.** It returns a clone. |
| `get_array_from_args` (`export_preset.odin:261`) | Safe: it clones each element. Two smaller issues: `lua.isstring` accepts numbers, and a string is cut at a `\0` byte. |
| `project_settings` callbacks | Safe. Lua strings are only used during the call, and `ps_set` copies them into the document's arena. |
| `u.to_string_arr` (`utils.odin:140`) | **Unsafe if ever used.** It treats a Lua userdata as an Odin `[]string`, so the memory layout would be whatever Lua put there. It's unused; I'd delete it. |
| Lua errors (`lua.tostring(L, -1)`) | Safe: always used right away. |

One remaining risk: **`lua.error` / `lua.L_error` called from Odin code** (`export_preset.odin:243` and `:257`, plus the new `ep_resources.odin` architecture callback). These calls don't return. They jump straight back to `pcall` in C, so:

- Odin `defer`s in the callback don't run. For example, `scenes` in `lua_export_scenes` leaks when `get_array_from_args` raises.
- In `lua_set_architecture`, the cloned `arch` leaks on the invalid path. (The comment "Store the constant, not Lua's string" is now stale too, since `arch` is a clone.)
- **The rest of the user's `export_preset` Lua function is skipped.** `hook` then still writes the preset, with whatever was set before the error. That contradicts rule 2 (warn, use a default, carry on). Logging and returning 0 avoids all three problems.

## 2. Temporary strings in long-lived data (dangling pointers waiting to happen)

`fmt.tprintf` allocates in the temporary allocator. It's only safe for values used before the temporary memory is freed. Nothing in the project calls `free_all(context.temp_allocator)` yet, so this works by accident. The first time someone adds that call (which will be wanted once the main loop runs per target), these become dangling pointers:

- **`create_res_path` (`export_preset.odin:207`)** returns a `tprintf` string, which is appended to `ep.export_files` and read much later by the serializer.
- **The logger (`logger.odin:50-55`)** stores `message` and `timestamp` in the global `entries` array. Almost every caller passes a `tprintf` string, and `timestamp` is a `tprintf` string too. `dump_log` would later read freed memory.

## 3. Memory leaks

Grouped by how much they grow:

**Grows with project size or log volume**

| Where | Leak |
|---|---|
| `u.walk_tree` (`utils.odin:78-80`) | `delete(file_infos)` frees only the slice, not the `fullpath` string inside each `File_Info`. One leak **per file in the walked folder**, which matters in a big Godot project. Fix: `os.file_info_slice_delete(file_infos, context.allocator)`. |
| `logger.log` → `colorize_tags`/`colorize_msg` (`color.odin:71`) | `color()` uses `aprintf` with the default allocator, so **two heap strings per log line** are never freed. |
| `u.table` (`utils.odin:28, 40, 42-48`) | Two `aprintf` calls per cell, plus `s_left`/`s_right`, plus the `cells` array, none of them freed. |
| Temporary allocator | Never reset, so it grows with all logs and the serializer's `tprintln` per line (`ep_serializer.odin:13-17`). |

**Once per hook or per build target**

| Where | Leak |
|---|---|
| `config_hook` (`config.odin:16`), `ep.hook` (`export_preset.odin:23`) | **The Lua state is never closed.** The whole VM, the script and its tables stay alive. `project_settings` closes its state. |
| `u.push_string` (`utils.odin:210`) | `clone_to_cstring` per table field (about 20 per hook), never freed. `lua.pushstring` copies the string, so a temp string is enough. |
| `config.odin:39`, `ep.hook` error path | `strings.clone_from_cstring(err_msg)` passed to the logger, never freed. |
| `lua_exclude_files_and_dirs` (`ep_files.odin:66`) | `dirs` and its strings are never freed (no `defer`, unlike the sibling functions). |
| `create_res_path` (`export_preset.odin:202`) | The result of `filepath.rel` is never freed. |
| `version.odin:17, 36` | The `strings.split` results are never freed. |
| `validate_args` (`args.odin:25`) | `script_path_abs` is allocated and never used. |

**Small, per call**

- Callbacks that only compare a string from `get_string`: `win_icon_interpolation`, and the error paths of `win_icon`/`win_console_wrapper_icon`.
- Setters called twice (`include_filter`, `folder_project`, ...) leak the previous value.
- All the `new(...)` allocations for build targets, presets and options in `create_build_targets`, which live until exit.

**Why the tracking allocator doesn't show this:** every callback starts with `context = runtime.default_context()`, which replaces `main`'s tracking allocator. Nothing allocated inside a Lua callback is tracked, and the leak report in `main.odin:19-24` is commented out. Even with it enabled, it would only show part of the picture.

## 4. Recommendation: allocate by lifetime, not by value

The program has three clear lifetimes. Give each one its own allocator, and the manual `delete`/`defer` bookkeeping mostly disappears:

| Lifetime | What lives there | Allocator | Freed |
|---|---|---|---|
| **Run** | args, config, version, build targets, log entries | `run_arena` (a `virtual.Arena`) | once, at the end of `main` |
| **Build target** | export preset, project settings, file lists, Lua state | `target_arena` | at the end of each loop iteration (fits the "fresh repo per target" plan) |
| **Scratch** | log formatting, serialization, comparisons | `context.temp_allocator` | `free_all` at the end of each iteration |

Three rules make it work:

1. **A value stored in a struct comes from that struct's lifetime allocator.** The temporary allocator is only for values used before the function returns. That one rule fixes section 2.
2. **Callbacks get their context from the hook instead of building a fresh one.** This is the standard Odin pattern, and `get_string`, `strings.join` and friends then automatically allocate in the right arena:
   ```odin
   @(private) hook_context: runtime.Context

   hook :: proc(...) {
       hook_context = context            // allocator = target_arena, tracked
       ...
   }

   lua_set_name :: proc "c" (L: ^lua.State) -> i32 {
       context = hook_context
       ...
   }
   ```
   As a bonus, the tracking allocator sees everything again.
3. **The logger owns its data.** `log` clones `message` and `timestamp` into its own arena and colours into the temporary allocator, so callers can keep passing `tprintf` strings safely.

What this gives you:

- **Scales better:** freeing a target is one arena reset, however many files `walk_tree` found.
- **Easier to read:** there's a single question to answer, "which lifetime does this value belong to?", instead of a `defer delete` loop in every function.
- **Safer:** no dangling temporary strings, no double frees, and a leak can grow at most to one target's worth.

Two related tidy-ups:

- `lua_require_function` shouldn't close the state as a hidden side effect. Let each hook `defer lua.close(L)`, which is now safe because every value is cloned out.
- Use log-and-return instead of `lua.error` in callbacks.

## 5. Not memory, but noticed on the way

- **`ep_serializer.odin:130`:** `write_stringf(sb, custom)` uses the user's string **as a format string**. A `%` in a custom option garbles the output. Use `write_string`.
- **`version.odin:45`:** `patch_buildnum[1]` crashes with an index out of range if the version has no `-` (e.g. `0.4.0`).
- **`main.odin:57`:** the return value of `validate_args` is ignored, so a missing script is logged as fatal but the run continues.
