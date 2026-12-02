# Project Settings API

Changes `project.godot` in the project folder. Define a `project_settings` function in the build script; it is called once per build target, before the export preset is written:

```lua
function project_settings(args, version, config, platform)
	set_int("basalt/build_num", version.build_num)
	set_string("basalt/build_type", args.build_type)
end
```

The function is optional. If it is missing, or the script raises a Lua error, `project.godot` is not changed. The file is only written when at least one setting changed.

Setting names are the full names used by Godot's `ProjectSettings`: the part before the first `/` is the section in `project.godot`.
`"application/config/name"` is `config/name` in `[application]`; a name without `/`, like `"config_version"`, is a top-level key.

Only the changed lines are rewritten; comments, ordering and all other values stay exactly as they were.

## Errors and warnings

- Missing parameters: an error that lists the required parameters. Nothing is changed.
- Invalid name or value: a warning with the invalid value and the valid options. The setting is left unchanged.
- Type check: a setter does not change the type of an existing setting, e.g. `set_float` on a setting that holds an int. Use the setter the warning suggests, or `set_raw` to change the type on purpose.

## set_string

`set_string(name: string, value: string)`

Writes `"value"`. If the existing value is a StringName (`&"..."`), it stays a StringName.

## set_string_name

`set_string_name(name: string, value: string)`

Writes `&"value"`. Can also turn an existing String into a StringName.

## set_int

`set_int(name: string, value: integer)`

Writes `42`. Only Lua integers are valid: `1.5` and `"7"` are rejected.

## set_float

`set_float(name: string, value: number)`

Writes `2.5`. Whole numbers are written as `2.0`, so Godot reads them as floats.

## set_bool

`set_bool(name: string, value: boolean)`

Writes `true` or `false`. Only Lua booleans are valid: `"true"` is rejected.

## set_string_array

`set_string_array(name: string, values: {string})`

Writes `PackedStringArray("a", "b")`. Elements that are not strings are skipped with a warning. `{}` writes an empty array.

## set_raw

`set_raw(name: string, value: string)`

Writes the text as it is, for types without their own setter: `set_raw("application/boot_splash/bg_color", "Color(0, 0, 0, 1)")`.
The text must be exactly one complete Godot value (balanced brackets, closed strings). No type check is done.

## remove

`remove(name: string)`

Removes the setting. Godot then uses the setting's default value. The section header is kept.
