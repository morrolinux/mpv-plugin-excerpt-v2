-- This script allows to create excerpts of a video that is played,
-- press "i" to mark the begin of the range to excerpt,
-- press "o" to mark the end   of the range to excerpt,
-- use the chapter markers on the OSD to jump between IN and OUT points,
-- press "E" to toggle between encoding (precise, negligible quality loss) and no-encoding (very fast, no quality loss),
-- press "x" to actually start the creation of the excerpt,
--  which will be done by starting an external executable (ffmpeg)
-- (see bottom of this file for all key bindings)
--
-- homezappa
-- Intel graphics cards vaapi compatible as in https://www.intel.com/content/www/us/en/developer/articles/technical/linuxmedia-vaapi.html
-- GMA X4500HD.
-- Intel® HD Graphics (in Intel® 2010 Core™ i7/i5/i3 processor family).   Can't check .. too old board?
-- Intel® HD Graphics 2000/3000 (in 2nd Generation Intel® Core™ i7/i5/i3 Processor family).
-- Intel® HD Graphics 2500/4000 (in 3nd Generation Intel® Core™ i7/i5/i3 Processor family).
-- Intel® HD Graphics 4200/4400/4600/5000, Intel® Iris™ Graphics 5100, and Intel® Iris™ Pro Graphics 5200 (in 4nd Generation Intel®
-- initialization:

utils = require 'mp.utils'

-- if not wanted, disable here
USE_FFPROBE = true

excerpt_begin = 0.0
excerpt_end   = mp.get_property_native("length")
if excerpt_end == nil or excerpt_end == "none" then
 excerpt_end = 0.0
end

mp.set_property("hr-seek-framedrop","no")
mp.set_property("options/keep-open","always")

function excerpt_on_eof()
	-- pause upon reaching the end of the file
	mp.msg.log("info", "playback reached end of file")
	mp.set_property("pause","yes")
	mp.commandv("seek", 100, "absolute-percent", "exact")
end
mp.register_event("eof-reached", excerpt_on_eof)

-- check if intel board is vaapi compatible

function excerpt_check_intel_board( installed_gpus_string ) 
	if not string.find(installed_gpus_string, "intel") then
		mp.msg.log("info", "No Intel board")
		return false
	end
	if 	string.find(installed_gpus_string, "x4500") or
		string.find(installed_gpus_string, "x2000") or
		string.find(installed_gpus_string, "x2500") or
		string.find(installed_gpus_string, "x3000") or
		string.find(installed_gpus_string, "x4000") or
		string.find(installed_gpus_string, "x4200") or
		string.find(installed_gpus_string, "x4400") or
		string.find(installed_gpus_string, "x4600") or
		string.find(installed_gpus_string, "x5000") or
		string.find(installed_gpus_string, "x5100") or
		string.find(installed_gpus_string, "x5200") then
		mp.msg.log("info", "Intel board vaapi capable")
		return true
	end
	return false
end

-- range marking

keyframe_times = {}
keyframes_status = "idle" -- "idle", "loading", "ready", "error", "disabled"
local ffprobe_command_id
local marked_begin, marked_end -- positions marked by the user, never aligned (nil = not set)

-- start an async command that loads the timestamp of keyframes used for markers alignment
local function excerpt_load_keyframes()
	keyframe_times = {}
	if not USE_FFPROBE then
		keyframes_status = "disabled"
		return
	end
	keyframes_status = "loading"

	local path = mp.get_property_native("path")
	if not path or path == "" then
		keyframes_status = "error"
		return
	end

	local command_id
	command_id = mp.command_native_async({
		name = "subprocess",
		args = {
			"ffprobe", "-v", "error", "-select_streams", "v:0", "-skip_frame", "nokey",
			"-show_frames", "-show_entries", "frame=best_effort_timestamp_time", "-of", "json",
			tostring(path)
		},
		capture_stdout = true,
		capture_stderr = true,
		playback_only = false
	}, function(success, res, err)
		-- called even after an abort: ignore the result if it belongs to a previous file
		if command_id ~= ffprobe_command_id then return end
		ffprobe_command_id = nil

		if not success or not res or res.status ~= 0 or not res.stdout then
			keyframes_status = "error"
			mp.osd_message("ffprobe: " .. keyframes_status, 3)
			mp.msg.log("error", "excerpt: ffprobe failed: " ..
				tostring(err or (res and res.stderr)))
			return
		end

		local ok, data = pcall(utils.parse_json, res.stdout)
		if not ok or not data or not data.frames then
			keyframes_status = "error"
			mp.osd_message("ffprobe: " .. keyframes_status, 3)
			mp.msg.log("error", "excerpt: ffprobe JSON response not valid")
			return
		end

		for _, frame in ipairs(data.frames) do
			local t = tonumber(frame.best_effort_timestamp_time)
			if t then
				table.insert(keyframe_times, t)
			end
		end

		table.sort(keyframe_times)
		keyframes_status = "ready"
		excerpt_update_markers()
		mp.osd_message("ffprobe: "  .. keyframes_status, 3)
		mp.msg.log("info", "excerpt: loaded " .. #keyframe_times .. " keyframe")
	end)
	ffprobe_command_id = command_id
end

local function excerpt_snap_to_previous_keyframe(t)
	local snapped = 0.0
	for _, kt in ipairs(keyframe_times) do
		if kt > t then break end
		snapped = kt
	end
	return snapped
end

local function excerpt_snap_to_next_keyframe(t)
	for _, kt in ipairs(keyframe_times) do
		if kt >= t then
			return kt
		end
	end

	-- if end is not marked, use end of file
	if not t then
		t = tonumber(mp.get_property_native("length"))
	end

	return t
end

local function excerpt_is_fast_profile()
	local profile = ffmpeg_profiles[export_profile_idx]
	return profile ~= nil and profile[1] == "FAST"
end

-- effective range from the marked positions and show it as chapters
function excerpt_update_markers()
	if not marked_begin and not marked_end then
		return
	end

	excerpt_begin = marked_begin or 0.0
	excerpt_end = marked_end or excerpt_begin

	-- only FAST cuts on keyframes; an empty range must stay empty, aligning it would widen it to a whole GOP
	if excerpt_is_fast_profile() and keyframes_status == "ready" and marked_begin ~= marked_end then
		if marked_begin then
			excerpt_begin = excerpt_snap_to_previous_keyframe(marked_begin)
		end
		excerpt_end = marked_end and excerpt_snap_to_next_keyframe(marked_end) or excerpt_begin
	end

	local all_chapters = mp.get_property_native("chapter-list")
	-- table.remove(all_chapters,2) -- TODO find an elegant way to do this without breaking on different lua versions
	all_chapters[1] = {
		title = "in",
		time = excerpt_begin
	}
	if marked_end then
		all_chapters[2] = {
			title = "out",
			time = excerpt_end
		}
	end
	mp.set_property_native("chapter-list", all_chapters)
end

local function excerpt_marker_message(name)
	if excerpt_is_fast_profile() and keyframes_status == "loading" then
		return name .. " point set (will be aligned when ffprobe is done)."
	end
	return name .. " point set."
end

function excerpt_mark_begin_handler()
	local pt = mp.get_property_native("playback-time")
	if pt == nil or pt == "none" then
		pt = 0.0
	end

	marked_begin = pt
	if marked_end and marked_end < marked_begin then
		marked_end = marked_begin
	end
	excerpt_update_markers()

	local message = excerpt_marker_message("IN")
	mp.msg.log("info", message)
	mp.osd_message(message, 5)

	-- alas, the following setting seems to not take effect - needs
	-- to be specified on the command line of mpv, instead:
	mp.set_property("options/script-opts","osc-layout=bottombar,osc-hidetimeout=120000")

 end

function excerpt_mark_end_handler() 
	local pt = mp.get_property_native("playback-time")
	if pt == nil or pt == "none" then
		pt = mp.get_property_native("duration") or 0.0
	end

	marked_end = pt
	if marked_begin and marked_begin > marked_end then
		marked_begin = marked_end
	end
	excerpt_update_markers()

	local message = excerpt_marker_message("OUT")
	mp.msg.log("info", message)
	mp.osd_message(message, 5)
end

-- writing
srcname = ""
srcpath = ""
srcext = ""
installed_gpus = ""
encoding = true
ffmpeg_profiles = {}
export_profile_idx = 1

-- last selected profile remembered by name: index unreliable on GPU detection changes
state_path = nil

-- "~~state/" needs mpv >= 0.36
for _, prefix in ipairs({"~~state/", "~~home/"}) do
	local dir = mp.command_native({"expand-path", prefix})
	if dir and dir ~= "" then
		state_path = utils.join_path(dir, "excerpt.state.json")
		break
	end
end

local function excerpt_load_state()
	local file = state_path and io.open(state_path, "r")
	if not file then return {} end
	local state = utils.parse_json(file:read("*a") or "")
	file:close()
	return type(state) == "table" and state or {}
end

local function excerpt_save_state(state)
	if not state_path then return end

	local json = utils.format_json(state)
	local file, err = io.open(state_path, "w")
	if not file then
		local dir = utils.split_path(state_path)
		mp.command_native({name = "subprocess", args = {"mkdir", "-p", dir}, playback_only = false})
		file, err = io.open(state_path, "w")
	end
	if not file then
		mp.msg.log("warn", "excerpt: can't save state: " .. tostring(err))
		return
	end
	file:write(json)
	file:close()
end

local saved_profile = excerpt_load_state().profile

function get_destination_filename()	
	srcname   = mp.get_property_native("filename")
	local srcnamene = mp.get_property_native("filename/no-ext")	
	local ext_length = string.len(srcname) - string.len(srcnamene)
	srcext = string.sub(srcname, -ext_length)
	local name_length = string.len(tostring(srcname))
	srcpath = tostring(mp.get_property_native("path")) -- string.sub(tostring(mp.get_property_native("path")), name_length)
	return tostring(srcpath .. ".excerpt_" .. excerpt_begin .. "-" .. excerpt_end)
end

function excerpt_profile_message() 
	return "Export profile: " .. (ffmpeg_profiles[export_profile_idx][1] or "unknown")
end

function excerpt_encoding_toggle_handler() 
	export_profile_idx = (export_profile_idx % #ffmpeg_profiles) + 1
	excerpt_update_markers()
	excerpt_save_state({profile = ffmpeg_profiles[export_profile_idx][1]})
	mp.osd_message(excerpt_profile_message(), 3)
end

function excerpt_write_handler() 
	if excerpt_begin == excerpt_end then
		message = "excerpt_write: not writing because IN and OUT are equals"
		mp.osd_message(message, 3)
		return
	end

	-- only FAST depends on keyframes
	if excerpt_is_fast_profile() then
		if keyframes_status == "loading" then
			mp.osd_message("ffprobe analysis still running: retry later...", 3)
			return
		elseif keyframes_status ~= "ready" and keyframes_status ~= "disabled" then
			mp.osd_message("ffprobe analysis NOT AVAILABLE: " .. keyframes_status, 3)
		end
	end

	dstname = get_destination_filename()
	duration = excerpt_end - excerpt_begin

	if (dstname == "") then
		-- file name creation has failed
		return
	end

	local message = ""
	message = message .. "writing to destination file '" .. dstname .. "'" .. "\nPlease wait..." 
	mp.msg.log("info", message)
	mp.osd_message(message, 60)

	local cmd = {}
	cmd["cancellable"] = false
	cmd["args"] = {}

	table.insert(cmd["args"], "ffmpeg")

	-- try to enable HW acceleration if user selected a GPU profile
	if string.find(ffmpeg_profiles[export_profile_idx][1], "GPU") then
		-- enable HW acceleration only if supported
		if string.find(installed_gpus, "nvidia")  then
			table.insert(cmd["args"], "-hwaccel") 
			table.insert(cmd["args"], "cuda")
			table.insert(cmd["args"], "-hwaccel_output_format")
			table.insert(cmd["args"], "cuda")
		elseif excerpt_check_intel_board(installed_gpus) then
			table.insert(cmd["args"], "-hwaccel") 
			table.insert(cmd["args"], "vaapi")
			table.insert(cmd["args"], "-hwaccel_output_format") 
			table.insert(cmd["args"], "vaapi")
			table.insert(cmd["args"], "-vaapi_device") 
			table.insert(cmd["args"], "/dev/dri/renderD128") 
		end
	end

	-- set input file and cut options
	table.insert(cmd["args"], "-ss")
	table.insert(cmd["args"], tostring(excerpt_begin))
	table.insert(cmd["args"], "-i")
	table.insert(cmd["args"], tostring(srcpath))
	table.insert(cmd["args"], "-t")
	table.insert(cmd["args"], tostring(duration))

	-- set encoding parameters
	for k, v in ipairs(ffmpeg_profiles[export_profile_idx]) do
		if k == 1 then
			-- mp.osd_message("Exporting with profile: " .. v, 1)
		else
			table.insert(cmd["args"], v)
		end
	end

	-- preserve original extension if user specified "." or apply user provided extension.
	local dstext_idx = #ffmpeg_profiles[export_profile_idx]
	local dstext = ffmpeg_profiles[export_profile_idx][dstext_idx]
	if dstext == "." then
		cmd["args"][#cmd["args"]] = dstname .. srcext
	else
		cmd["args"][#cmd["args"]] = dstname .. dstext
	end 

	local res = utils.subprocess(cmd)
	
	if (res["status"] ~= 0) then
		message = message .. "failed!\nfailed to run excerpt - status = " .. res["status"]
		if (res["error"] ~= nil) then
			message = message .. ", error message: " .. res["error"]
		end
		mp.msg.log("error", message)
		mp.osd_message(message, 10)
	else
		mp.msg.log("info", "excerpt '" .. dstname .. "' written.")
		message = message .. "\n DONE!"
		mp.osd_message(message, 10)
	end
 
end

-- things to do whenever a new file was loaded:

function os.capture(cmd, raw)
	local f = assert(io.popen(cmd, 'r'))
	local s = assert(f:read('*a'))
	f:close()
	if raw then return s end
	s = string.gsub(s, '^%s+', '')
	s = string.gsub(s, '%s+$', '')
	s = string.gsub(s, '[\n\r]+', ' ')
	return s
end

function excerpt_on_loaded()
	excerpt_load_keyframes()

	local operating_system = string.lower(os.capture("uname"))
	installed_gpus = string.lower(os.capture("lspci -k | grep -E 'VGA|3D|Display'"))

	-- start from an empty list, or profiles would be duplicated at every loaded file
	ffmpeg_profiles = {}

	-- Set GPU profiles
	if operating_system == "darwin" then
		table.insert(ffmpeg_profiles, {"ACCURATE (MacOS GPU)", "-c:v", "h264_videotoolbox", "-b:v", "10000k", "-c:a", "aac", ".mp4"})
	else 
		if string.find(installed_gpus, "nvidia")  then
			table.insert(ffmpeg_profiles, {"ACCURATE (NVIDIA GPU)", "-c:v", "h264_nvenc", "-preset", "slow", "-c:a", "aac", ".mp4"})
		elseif excerpt_check_intel_board(installed_gpus)  then
			table.insert(ffmpeg_profiles, {"ACCURATE (INTEL GPU)", "-vf", "'format=nv12,hwupload'", "-c:v", "h264_vaapi", "-qp", "25", "-c:a", "aac", ".mp4"})
		end
	end 

	-- ADD YOUR EXPORT PROFILES HERE 
	table.insert(ffmpeg_profiles, {"ACCURATE (CPU)", "-c:v", "libx264", "-crf", "23", "-c:a", "aac", ".mp4"})
	table.insert(ffmpeg_profiles, {"FAST", "-c:v", "copy", "-c:a", "copy", "."})

	-- restore the last session's profile
	for idx, profile in ipairs(ffmpeg_profiles) do
		if profile[1] == saved_profile then
			export_profile_idx = idx
		end
	end
	saved_profile = nil

	mp.osd_message("excerpt: \"i\" = IN, \"o\" = OUT, \"e\" = ENCODING, \"x\" = EXPORT\n" .. excerpt_profile_message(), 3)
end

-- terminate ffprobe async command and forget markers when a file is unloaded (next file or mpv close)
function excerpt_on_end_file()
	if ffprobe_command_id then
		mp.abort_async_command(ffprobe_command_id)
		ffprobe_command_id = nil
	end

	keyframe_times = {}
	keyframes_status = "idle"
	marked_begin, marked_end = nil, nil
	excerpt_begin, excerpt_end = 0.0, 0.0
end

mp.register_event("file-loaded", excerpt_on_loaded)
mp.register_event("end-file", excerpt_on_end_file)

-- key bindings

mp.add_key_binding("i", "excerpt_mark_begin", excerpt_mark_begin_handler)
mp.add_key_binding("o", "excerpt_mark_end", excerpt_mark_end_handler)
mp.add_key_binding("shift+E", "excerpt_encoding_toggle", excerpt_encoding_toggle_handler)
mp.add_key_binding("x", "excerpt_write", excerpt_write_handler)
