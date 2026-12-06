local c = require("scripts/common")


local function switch(value, cases)
	local case = cases[value] or cases.default
	if case then
		return case()
	end
end

-- One config -> multiple build targets -> multiple deployments
function build_config(args)
	-- Version from previous build is not accessible at this point.
	-- For any custom versioning, use the update_version callback

	-- Always update version through repo
	-- 1. change version file, push
	-- 2. start pipeline
	-- 3. pulls version, bumps build_num

	-- Through a wrapper script
	--   Makes it possible to manually bump major, minor and patches
	-- 
	-- 1. get version without build_num from args
	-- 2. pull repo
	-- 3. if no args passed
		-- bump build_num
	-- 4. if args passed
		-- if passed version is equal or less than pulled
			-- abort
		-- bump build_num
	-- 5. pass version string to pipeline, build all targets
	-- 6. push version and build_num to version repo

	-- 

	-- case 1: version is passed as arg
	-- Use to force a specific version
	-- REQ:
		-- version and schema passed as args
	-- OUTCOME:
		-- version_schema() in build_config() is ignored
		-- update_version() is not called

	-- case 2: version is pulled from repo
	-- Use when only build num should be updated
	-- REQ:
		-- set repo with version_repo()
		-- version repo is correctly setup
	-- OUTCOME:
		-- version is pulled after build_config()
		-- version is passed to update_version()

	-- This might be unnecessary. The schema can either be passed via args,
	-- or pulled as part of version repo
	version_schema("major.build_num")

	-- enable option to turn off version repo. Or just not set a repo.
	-- that will enable a pipeline to simply use the version string passed
	-- via args.
	version_repo("git@github.com:rubarb-games/basalt-01-version.git")
	-- maybe expose some simple git functions to lua, to not embed
	-- the version repo feature?

	project_folder("project")
	-- After the Godot version has been set, the export templates will be downloaded
	godot_version("4.6.1-stable")
	project_repo_url("git@github.com:rubarb-games/basalt-01.git")
	godot_preprocessor("build-script/preprocess.gd")

	-- print("build mode: " .. args.build_mode .. "!?")


	-- Enable archiving of builds
	-- Default behaviour could be to make a local copy. In some cases, that might be
	-- just fine. Other backup services could pick up the archive and take a backup.
	-- For any other custom archiving options, a lua script plugin could be the
	-- solution. One entry point, where you can zip, upload and do whatever.
	-- When archive == true, look for lua callback. If no lua callback, default backup.
	-- archive(true/false)

	-- type and mode are passed via args.
	-- In this case, we default to a full dev build unless type and mode
	-- was set in args.
	-- if args.build_type == "" then
	-- 	build_type("full")
	-- end
	-- if args.build_mode == "" then
	-- 	build_type("dev")
	-- end

	-- If no platform was passed with args, set defaults
	-- if num_platforms() == 0 then
	-- 	--platform("win")
	-- 	platforms({ "win", "linux", "mac", "steamdeck" })
	-- end

	-- Decide which build gets distributed where
	-- deploy("win", { "steam", "epic", "winstore" })
	-- deploy("mac", { "steam", "epic", "macstore" })
	-- deploy("linux", { "steam", "epic" })
	-- deploy("steamdeck", { "steam" })

	-- If this pipeline was running on one mac machine, and one Linux machine,
	-- mac would build the 3 mac editions
	-- linux would build 3 for windows, 2 for linux and 1 for steamdeck

end

-- also needs args and config(?)
function update_version(args, version, config)

	print("lua is about to update version")
	set("major", 17)
	
	-- if not args.version then
	-- 	-- no version provided from arguments. Do something
	-- 	add_version("build_num", 1)
	-- end

	-- read current from cur_version
	-- write via api
	-- if this function does not exist, pipeline defaults to bumping the buildnum only
	-- if this function exists, pipeline interprets that as you wanting to take
	-- control over versioning. The function can still do nothing, which would cause
	-- the last version and current version to be the same. We don't want that.
	-- Therefore, the pipeline will compare the previous and the updated version,
	-- and stop if they haven't changed.
end

-- Will run once per build
-- Before calling this function, create an instance of project settings.
-- That way, the api for this function won't have to pass extra params.
function project_settings(args, version, config)
	set_string("application/config/name", "Dummy")
	set_string_array("basalt/platform/input_devices", {
		"res://scripts/tull.gd",
		"res://scripts/ball.gd",
	})
	set_string_name("basalt/platform/default_input_device", "GAMEPAD")
	remove("autoload/AnalyticsBackend")
	set_int("basalt/build_num", version.build_num)
end

function export_preset(args, version, config, platform)
	local _name = ("%s %s %s"):format(platform, args.build_type, args.build_mode)
	print(_name)
	name(_name)
	
	-- FILES

	switch(args.build_type, {
		["full"] = function()
			-- export_all()
			exclude({
				"dev_tools",
			})
		end,
		
		["playtest"] = function()
			exclude({
				"dev-tools",
				"temp"
			})
		end,

		["demo"] = function()
			exclude({
				"dev-tools",
				"temp"
			})
		end,
	})

	include_filter({
		"*.toml",
		"*.ini"
	})

	-- exclude certain directories and files
	-- exclude({
	-- 	"dev_tools",
	-- 	"temp",
	-- 	"scripts/in-use.gd"
	-- })

	-- only export the specified scenes and all its dependencies
	-- export_scenes({
	-- 	"scenes/main.tscn"
	-- })

	-- only export the specified resources and all its dependencies
	-- export_resources({
	-- 	"assets/weird.glsl"
	-- })

	-- include non-resources by wildcard
	-- include_filter({
	-- 	"*.toml",
	-- 	"*.ini"
	-- })

	-- exclude files and folders from export
	-- exclude_filter({
	-- 	"*.secret",
	-- 	"dev_tools"
	-- })

	-- RESOURCES

	script_export_mode("compressed_binary_token") -- text, binary_token, compressed_binary_token
	embed_pck(false)
	architecture("x86_64") -- x86_64, x86_32, arm64
	texture_formats({"s3tc"}) -- s3tc, etc2
	shader_baker(true)

	-- DEBUG

	export_console_wrapper("no") -- "debug_only", "debug_and_release"

	-- WINDOWS

	if platform == "win" then
		win_icon("res://abc.png")
		win_console_wrapper_icon("res://abc_console.png")
		win_icon_interpolation("lanczos")

		win_file_version(version.full_string)
		win_product_version(version.full_string)
		win_company_name("Rubarb AS")
		win_product_name("Awesome game")
		win_file_description("This is cool")
		win_copyright("(c) Someone")
		win_trademarks("None")
		
		win_export_angle(true)
		win_export_d3d12(false)
		win_d3d12_agility_sdk_multiarch(false)
	end

	-- CUSTOM

	if args.build_mode == "release" then
		custom("imgui/debug=false")
		custom("imgui/release=false")
	else
		custom("imgui/debug=true")
		custom("imgui/release=false")
	end
end
