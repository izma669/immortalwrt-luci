--[[
LuCI - Lua Configuration Interface


Copyright 2013-2014 Diego Manas <diegomanas.dev@gmail.com>

Copyright (C) 2019, KFERMercer <iMercer@yeah.net>

Licensed under the Apache License, Version 2.0 (the "License");
you may not use this file except in compliance with the License.
You may obtain a copy of the License at

   http://www.apache.org/licenses/LICENSE-2.0

$Id$

2019-07-12  modified by KFERMercer <iMercer@yeah.com>:
	format code

]] --
module("luci.controller.tcpdump", package.seeall)

tcpdump_root_folder = "/tmp/tcpdump/"
tcpdump_cap_folder = tcpdump_root_folder .. "cap/"
tcpdump_filter_folder = tcpdump_root_folder .. "filter/"
pid_file = tcpdump_root_folder .. "tcpdump.pid"
log_file = tcpdump_root_folder .. "tcpdump.log"
out_file = tcpdump_root_folder .. "tcpdump.out"
sleep_file = tcpdump_root_folder .. "tcpdump.sleep"

local savedir_file = "/etc/tcpdump.savedir"
do
	local f = io.open(savedir_file, "r")
	if f then
		local p = (f:read("*l") or ""):gsub("%s+$", "")
		f:close()
		if (p:match("^/mnt/") or p:match("^/tmp/")) and not p:find("..", 1, true) then
			tcpdump_cap_folder = p:gsub("/+$", "") .. "/"
		end
	end
end

function index()
	template("myapp-mymodule/helloworld")
	entry({"admin", "network", "tcpdump"}, template("tcpdump"), _ "Tcpdump", 70).dependent =
		false

	page = entry({"admin", "network", "tcpdump", "capture_start"},
				 call("capture_start"), nil)
	page.leaf = true

	page = entry({"admin", "network", "tcpdump", "capture_stop"},
				 call("capture_stop"), nil)
	page.leaf = true

	page = entry({"admin", "network", "tcpdump", "update"}, call("update"), nil)
	page.leaf = true

	page = entry({"admin", "network", "tcpdump", "capture_get"},
				 call("capture_get"), nil)
	page.leaf = true

	page = entry({"admin", "network", "tcpdump", "capture_decode"},
				 call("capture_decode"), nil)
	page.leaf = true

	page = entry({"admin", "network", "tcpdump", "capture_remove"},
				 call("capture_remove"), nil)
	page.leaf = true

	page = entry({"admin", "network", "tcpdump", "capture_stats"},
				 call("capture_stats"), nil)
	page.leaf = true

	page = entry({"admin", "network", "tcpdump", "capture_filter_view"},
				 call("capture_filter_view"), nil)
	page.leaf = true

	page = entry({"admin", "network", "tcpdump", "capture_browse"},
				 call("capture_browse"), nil)
	page.leaf = true

	page = entry({"admin", "network", "tcpdump", "capture_mkdir"},
				 call("capture_mkdir"), nil)
	page.leaf = true

end

function param_check(ifname, stop_value, stop_unit, filter)
	local check = false
	local message = {}
	-- Check interface
	-- Check for empty interface
	if ifname == nil or ifname == '' then
		table.insert(message, "Interface name is null or blank.")
	end
	-- Check for existing interface
	local nixio = require "nixio"
	for k, v in ipairs(nixio.getifaddrs()) do
		if v.family == "packet" then
			if ifname == v.name then
				check = true
				break
			end
		end
	end
	-- Check special interface name "any"
	if ifname == 'any' then check = true end
	-- ERROR interface name not found
	if not check then
		table.insert(message, "Interface does not exist or is not valid.")
	end
	-- Check stop condition value
	if tonumber(stop_value) == nil then
		check = false
		table.insert(message, "Capture length parameter must be a number.")
	end
	-- Check stop condition flag
	if stop_unit == nil then
		check = false
		table.insert(message, "Capture unit is null or blank.")
	else
		stop_unit = string.upper(stop_unit)
		if stop_unit ~= "T" and stop_unit ~= "P" then
			check = false
			table.insert(message, "Capture unit must be Time(T) or packet(P).")
		end
	end
	return check, message
end

function capture_start(ifname, stop_value, stop_unit, filter, save_dir)
	ifname = ifname or luci.http.formvalue("ifname")
	stop_value = stop_value or luci.http.formvalue("stop_value")
	stop_unit = stop_unit or luci.http.formvalue("stop_unit")
	filter = filter or luci.http.formvalue("filter")
	save_dir = save_dir or luci.http.formvalue("save_dir")
	local active, pid = capture_active()
	local res = {}
	local cmd = {}
	if active then
		cmd["ok"] = false
		cmd["msg"] = {"上一次抓包仍在进行"}
	else
		local check, msg = param_check(ifname, stop_value, stop_unit, filter)
		if not check then
			cmd["ok"] = false
			cmd["msg"] = msg
		else
			if save_dir and (save_dir:match("^/mnt/") or save_dir:match("^/tmp/")) and not save_dir:find("..", 1, true) then
				save_dir = save_dir:gsub("/+$", "")
				os.execute("mkdir -p '" .. save_dir .. "'")
				tcpdump_cap_folder = save_dir .. "/"
				local sf = io.open(savedir_file, "w")
				if sf then sf:write(save_dir .. "\n"); sf:close() end
			end
			-- Create temporal folders
			os.execute("mkdir -p " .. tcpdump_cap_folder)
			os.execute("mkdir -p " .. tcpdump_filter_folder)
			local prefix = "capture_" .. os.date("%Y-%m-%d_%H.%M.%S")
			local pcap_file = tcpdump_cap_folder .. prefix .. ".pcap"
			local filter_file = tcpdump_filter_folder .. prefix .. ".filter"
			string_to_file(filter_file, filter)
			string_to_file(out_file, prefix)
			tcpdump_start(ifname, stop_value, stop_unit, filter_file, pcap_file)
			res["filter"] = filter
			cmd["ok"] = true
			cmd["msg"] = {"正在抓包…"}
		end
	end
	res["cmd"] = cmd
	res["capture"] = capture()
	res["list"] = list()
	luci.http.prepare_content("application/json")
	luci.http.write_json(res)
end

function string_to_file(file, data)
	if data == nil then data = "" end
	local f = io.open(file, "w")
	f:write(data)
	f:close()
end

function tcpdump_start(ifname, stop_value, stop_unit, filter_file, pcap_file)
	local cmd = "tcpdump -i %s -F %s -w %s"
	cmd = string.format(cmd, ifname, filter_file, pcap_file)
	-- Packet limit if required
	if tonumber(stop_value) ~= 0 and stop_unit == "P" then
		cmd = cmd .. " -c " .. stop_value
	end
	-- Mute output and record PID on pid_file
	cmd = string.format("%s &> %s & echo $! > %s", cmd, log_file, pid_file)
	os.execute(cmd)
	-- Time limit if required
	if tonumber(stop_value) ~= 0 and stop_unit == "T" then
		local f = io.open(pid_file, "r")
		if f ~= nil then
			local pid = f:read()
			f:close()
			local t_out =
				string.format("sleep %s && kill %s &", stop_value, pid)
			os.execute(t_out)
		end
	end
end

function capture_stop()
	local res = {}
	local cmd = {}
	local _, active, pid = capture()
	if active then
		luci.sys.process.signal(pid, 9)
		cmd["ok"] = true
		cmd["msg"] = {"Capture has been terminated"}
	else
		cmd["ok"] = false
		cmd["msg"] = {"当前没有正在进行的抓包"}
	end
	capture_cleanup()
	res["cmd"] = cmd
	res["capture"] = capture()
	res["list"] = list()
	luci.http.prepare_content("application/json")
	luci.http.write_json(res)
end

function capture_active()
	local f = io.open(pid_file, "r")
	if f ~= nil then
		pid = f:read()
		f:close()
		-- Check it is a legal PID and still alive
		if tonumber(pid) ~= nil and luci.sys.process.signal(pid, 0) then
			return true, pid
		end
	end
	return false, nil
end

function capture_log()
	local log
	local f = io.open(log_file, "r")
	if f ~= nil then
		log = f:read("*all")
		f:close()
	else
		log = ""
	end
	return log
end

function capture_name()
	local cap_name = nil
	local f = io.open(out_file, "r")
	if f ~= nil then
		cap_name = f:read()
		f:close()
	end
	return cap_name
end

function capture()
	local fs = require "nixio.fs"
	local res = {}
	local active, pid = capture_active()
	local msg
	res["active"] = active
	res["log"] = capture_log()
	if active then
		res["msg"] = "正在抓包…"
		res["cap_name"] = capture_name()
	elseif fs.access(pid_file) then
		capture_cleanup()
		res["msg"] = "抓包进程已结束，正在清理"
	else
		res["msg"] = "当前没有抓包任务"
	end
	return res, active, pid
end

function capture_cleanup()
	-- Careless file removal
	os.remove(pid_file)
	os.remove(log_file)
	os.remove(out_file)
	local f = io.open(sleep_file, "r")
	if f ~= nil then
		pid = f:read()
		f:close()
		-- Kill sleep process if still alive
		if tonumber(pid) ~= nil or not luci.sys.process.signal(pid, 0) then
			luci.sys.process.signal(pid, 9)
		end
	end
	-- Careless file removal
	os.remove(sleep_file)
end

function list_entries(cap_name)
	local fs = require "nixio.fs"
	local entries = {}
	local name
	local size
	local mtime
	local filter
	local glob_str
	if cap_name == nil then
		glob_str = tcpdump_cap_folder .. "*.pcap"
	else
		glob_str = tcpdump_cap_folder .. cap_name .. ".pcap"
	end
	for file in fs.glob(glob_str) do
		name = string.sub(fs.basename(file), 1, -6)
		size = fs.stat(file, "size")
		mtime = fs.stat(file, "ctime")
		-- Figure out if there's an associated filter
		if fs.access(tcpdump_filter_folder .. name .. ".filter") then
			filter = true
		else
			filter = false
		end
		table.insert(entries,
					 {name = name, size = size, mtime = mtime, filter = filter})
	end
	return entries
end

function list(cap_name)
	res = {}
	res["entries"] = list_entries(cap_name)
	res["update"] = (cap_name ~= nil)
	return res
end

function update(cap_name)
	local res = {}
	local cmd = {}
	cmd["ok"] = true
	res["cmd"] = cmd
	res["capture"] = capture()
	res["list"] = list(cap_name)
	-- Build response
	luci.http.prepare_content("application/json")
	luci.http.write_json(res)
end

function pump_file(file, mime_str)
	local fh = io.open(file)
	local reader = luci.ltn12.source.file(fh)
	luci.http.header("Content-Disposition", "attachment; filename=\"" ..
						 nixio.fs.basename(file) .. "\"")
	if mime_str ~= nil then
		luci.http.prepare_content(mime_str)
	else
		luci.http.prepare_content("application/octet-stream")
	end
	luci.ltn12.pump.all(reader, luci.http.write)
	fh:close()
end

function capture_get(file_type, cap_name)
	if file_type == "all" then
		local system = require "luci.controller.admin.system"
		local tar_captures_cmd = "tar -c " .. tcpdump_cap_folder ..
									 "*.pcap 2>/dev/null"
		local reader = system.ltn12_popen(tar_captures_cmd)
		luci.http.header('Content-Disposition',
						 'attachment; filename="captures-%s.tar"' %
							 {os.date("%Y-%m-%d_%H.%M.%S")})
		luci.http.prepare_content("application/x-tar")
		luci.ltn12.pump.all(reader, luci.http.write)
	elseif file_type == "pcap" then
		local file = tcpdump_cap_folder .. cap_name .. '.pcap'
		pump_file(file)
	elseif file_type == "filter" then
		local file = tcpdump_filter_folder .. cap_name .. '.filter'
		pump_file(file, "text/plain")
	else
		-- TODO
	end
end

function capture_decode()
	local name = luci.http.formvalue("name") or ""
	local mode = luci.http.formvalue("mode") or "ascii"
	local filter = luci.http.formvalue("filter") or ""
	local ip = luci.http.formvalue("ip") or ""
	local search = luci.http.formvalue("search") or ""
	local ip_dir = luci.http.formvalue("ip_dir") or ""
	local port = luci.http.formvalue("port") or ""
	local port_dir = luci.http.formvalue("port_dir") or ""
	local ip_ex = luci.http.formvalue("ip_ex") or ""
	local port_ex = luci.http.formvalue("port_ex") or ""
	local limit = tonumber(luci.http.formvalue("limit")) or 500
	local tail = luci.http.formvalue("tail") or ""
	if limit < 50 then limit = 50 end
	if limit > 1000 then limit = 1000 end
	local res = { ok = false, text = "" }
	if name == "" or name:find("/", 1, true) or name:find("\\", 1, true) or name:find("..", 1, true) then
		res.text = "invalid capture name"
		luci.http.prepare_content("application/json")
		luci.http.write_json(res)
		return
	end
	local path = tcpdump_cap_folder .. name .. ".pcap"
	local f = io.open(path, "rb")
	if not f then
		res.text = "capture file not found"
		luci.http.prepare_content("application/json")
		luci.http.write_json(res)
		return
	end
	f:close()
	if not filter:match("^[%w%s%.:%/%-%*]*$") then filter = "" end
	if not ip:match("^[%w%.:]*$") then ip = "" end
	if ip_dir ~= "src" and ip_dir ~= "dst" then ip_dir = "" end
	if not port:match("^%d+$") then port = "" end
	if port_dir ~= "src" and port_dir ~= "dst" then port_dir = "" end
	local bpf = filter
	if ip ~= "" then
		local pfx = (ip_dir ~= "" and (ip_dir .. " ") or "")
		if ip_ex == "1" then pfx = "not " .. pfx end
		bpf = (bpf ~= "" and (bpf .. " and ") or "") .. pfx .. "host " .. ip
	end
	if port ~= "" then
		local pfx = (port_dir ~= "" and (port_dir .. " ") or "")
		if port_ex == "1" then pfx = "not " .. pfx end
		bpf = (bpf ~= "" and (bpf .. " and ") or "") .. pfx .. "port " .. port
	end
	if bpf ~= "" then bpf = " '" .. bpf .. "'" end
	local opt = (mode == "hex") and "-X" or "-A"
	local cmd
	if tail == "1" then
		cmd = string.format("tcpdump -nn -tttt -r '%s'%s %s 2>/dev/null | tail -n 4000", path, bpf, opt)
	else
		cmd = string.format("tcpdump -nn -tttt -r '%s'%s %s -c %d 2>/dev/null", path, bpf, opt, limit)
	end
	local raw = luci.sys.exec(cmd) or ""
	res.text = raw
	res.packets = {}
	local names = {}
	local lf = io.open("/tmp/dhcp.leases", "r")
	if lf then
		for line in lf:lines() do
			local ip, nm = line:match("^%S+%s+%S+%s+(%S+)%s+(%S+)")
			if ip and nm and nm ~= "*" then names[ip] = nm end
		end
		lf:close()
	end
	local hf = io.open("/etc/hosts", "r")
	if hf then
		for line in hf:lines() do
			local ip, nm = line:match("^(%S+)%s+(%S+)")
			if ip and nm and not names[ip] then names[ip] = nm end
		end
		hf:close()
	end
	local cur = nil
	local function flush()
		if cur then
			cur.payload = table.concat(cur.pl, "\n")
			cur.pl = nil
			res.packets[#res.packets + 1] = cur
			cur = nil
		end
	end
	local function ep(tok)
		tok = tok:gsub("^%[", ""):gsub("%]$", "")
		local h, p = tok:match("^(.*)%.(%d+)$")
		return h or tok, p or ""
	end
	for line in raw:gmatch("[^\n]+") do
		local ts, src, dst, info = line:match("^(%d%d%d%d%-%d%d%-%d%d %d%d:%d%d:%d%d%.%d+) IP6? (%S+) > (%S+): (.*)$")
		if ts then
			flush()
			local sh, sp = ep(src)
			local dh, dp = ep(dst)
			local proto = info:match("^(%u+)") or ""
			if info:match("^Flags") then proto = "TCP" end
			cur = { time = ts, src = sh, src_name = names[sh] or "", sport = sp, dst = dh, dst_name = names[dh] or "", dport = dp,
				proto = proto, info = info, len = tonumber(info:match("length (%d+)")) or 0, pl = {} }
		elseif cur then
			cur.pl[#cur.pl + 1] = line
		end
	end
	flush()
	if search ~= "" then
		local sl = search:lower()
		local f = {}
		for _, p in ipairs(res.packets) do
			local blob = ((p.payload or "") .. " " .. (p.info or "") .. " " .. (p.src or "") .. " " .. (p.dst or "")):lower()
			if blob:find(sl, 1, true) then f[#f + 1] = p end
		end
		res.packets = f
	end
	local rawhex = ""
	if filter == "" and ip == "" and search == "" then rawhex = luci.sys.exec(string.format("tcpdump -nn -tttt -r '%s' -X -c %d 2>/dev/null", path, limit)) or "" end
	local hp, hcur = {}, nil
	for line in rawhex:gmatch("[^\n]+") do
		if line:match("^%d%d%d%d%-%d%d%-%d%d %d%d:%d%d:%d%d%.%d+ IP") then
			hcur = { hex = "" }
			hp[#hp + 1] = hcur
		elseif hcur then
			local body = line:match("^%s*0x%x+:%s*(.*)$")
			if body then
				body = body:gsub("%s%s.*$", ""):gsub("%s+$", "")
				hcur.hex = hcur.hex .. body
			end
		end
	end
	for i, p in ipairs(res.packets) do
		if hp[i] then p.hex = hp[i].hex end
	end
	res.matched = #(res.packets or {})
	res.ok = true
	luci.http.prepare_content("application/json")
	luci.http.write_json(res)
end

function capture_mkdir()
	local path = luci.http.formvalue("path") or ""
	local name = luci.http.formvalue("name") or ""
	local res = { ok = false }
	if not path:match("^/[%w%._/%-]*$") or path:find("..", 1, true) or not name:match("^[%w%._%-]+$") then
		res.error = "invalid path or name"
		luci.http.prepare_content("application/json")
		luci.http.write_json(res)
		return
	end
	local target = path:gsub("/+$", "") .. "/" .. name
	os.execute("mkdir -p '" .. target .. "'")
	res.ok = true
	res.path = target
	luci.http.prepare_content("application/json")
	luci.http.write_json(res)
end

function capture_browse()
	local path = luci.http.formvalue("path") or "/mnt"
	if not path:match("^/[%w%._/%-]*$") or path:find("..", 1, true) then path = "/mnt" end
	path = path:gsub("/+$", "")
	if path == "" then path = "/" end
	local fs = require "nixio.fs"
	local dirs = {}
	for p in fs.glob(path .. "/*") do
		local st = fs.stat(p)
		if st and st.type == "dir" then
			dirs[#dirs + 1] = { name = p:match("([^/]+)$") or p, path = p }
		end
	end
	table.sort(dirs, function(a, b) return a.name < b.name end)
	local parent = path:match("^(.*)/[^/]+$") or "/"
	luci.http.prepare_content("application/json")
	luci.http.write_json({ ok = true, path = path, parent = parent, dirs = dirs })
end

function capture_filter_view()
	local name = luci.http.formvalue("name") or ""
	local res = { ok = false }
	if name == "" or name:find("/", 1, true) or name:find("\\", 1, true) or name:find("..", 1, true) then
		res.error = "invalid capture name"
		luci.http.prepare_content("application/json")
		luci.http.write_json(res)
		return
	end
	local f = io.open(tcpdump_filter_folder .. name .. ".filter", "r")
	if not f then
		res.error = "filter file not found"
		luci.http.prepare_content("application/json")
		luci.http.write_json(res)
		return
	end
	res.text = f:read("*a") or ""
	f:close()
	res.ok = true
	luci.http.prepare_content("application/json")
	luci.http.write_json(res)
end

function capture_stats()
	local name = luci.http.formvalue("name") or ""
	local res = { ok = false }
	if name == "" or name:find("/", 1, true) or name:find("\\", 1, true) or name:find("..", 1, true) then
		res.error = "invalid capture name"
		luci.http.prepare_content("application/json")
		luci.http.write_json(res)
		return
	end
	local path = tcpdump_cap_folder .. name .. ".pcap"
	local st = require("nixio.fs").stat(path)
	if not st then
		res.error = "capture file not found"
		luci.http.prepare_content("application/json")
		luci.http.write_json(res)
		return
	end
	local cnt = luci.sys.exec(string.format("tcpdump -nn -r '%s' 2>/dev/null | wc -l", path)) or "0"
	local first = luci.sys.exec(string.format("tcpdump -nn -tttt -r '%s' -c 1 2>/dev/null | cut -d' ' -f1-2", path)) or ""
	local last = luci.sys.exec(string.format("tcpdump -nn -tttt -r '%s' 2>/dev/null | tail -n 1 | cut -d' ' -f1-2", path)) or ""
	res.ok = true
	res.name = name
	res.size = st.size or 0
	res.count = tonumber((cnt:gsub("%s+", ""))) or 0
	res.first = (first:gsub("%s+$", ""))
	res.last = (last:gsub("%s+$", ""))
	luci.http.prepare_content("application/json")
	luci.http.write_json(res)
end

function capture_remove(cap_name)
	if cap_name == 'all' then
		local fs = require "nixio.fs"
		for file in fs.glob(tcpdump_cap_folder .. "*.pcap") do
			os.remove(file)
		end
		for file in fs.glob(tcpdump_filter_folder .. "*.filter") do
			os.remove(file)
		end
	else
		-- Remove both, capture and filter file
		os.remove(tcpdump_cap_folder .. cap_name .. ".pcap")
		os.remove(tcpdump_filter_folder .. cap_name .. ".filter")
	end
	-- Return current status and list
	update()
end
