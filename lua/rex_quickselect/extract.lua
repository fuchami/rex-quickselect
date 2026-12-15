-- Pure logic that extracts candidates from screen text, with the same
-- selectors and overlap resolution as herdr-quickselect (internal/matcher)

local icons = {
	URL = "link",
	Path = "document",
	UUID = "code",
	["Git SHA"] = "code",
	IPv4 = "server",
	Number = "tag",
}

-- Go's \b: an ASCII word boundary
local function bounded(line, start, stop)
	local before = start > 1 and line:sub(start - 1, start - 1) or " "
	local after = stop < #line and line:sub(stop + 1, stop + 1) or " "
	return before:match("[%w_]") == nil and after:match("[%w_]") == nil
end

-- Trim trailing sentence punctuation and closing brackets with no matching opener
local function trim_url_end(line, start, stop)
	while stop > start do
		local value = line:sub(start, stop - 1)
		local last = value:sub(-1)
		local trim = (".,;:!?"):find(last, 1, true) ~= nil
		if last == ")" then
			trim = select(2, value:gsub("%)", "")) > select(2, value:gsub("%(", ""))
		elseif last == "]" then
			trim = select(2, value:gsub("%]", "")) > select(2, value:gsub("%[", ""))
		elseif last == "}" then
			trim = select(2, value:gsub("%}", "")) > select(2, value:gsub("%{", ""))
		end
		if not trim then
			break
		end
		stop = stop - 1
	end
	return stop
end

-- herdr's uriCandidate (RFC 3986 characters); non-ASCII (Japanese) ends a URL, like herdr
local URL_CHARS = "[%w%%._~:/?%#%[%]@!$&'()*+,;=%-]"

-- The gist of herdr's url.ParseRequestURI + validURL: reject malformed %XX
-- escapes, and require a host for http/https
local function valid_url(scheme, rest)
	for p in rest:gmatch("()%%") do
		if not rest:sub(p + 1, p + 2):match("^%x%x$") then
			return nil
		end
	end
	if scheme:lower() == "file" then
		-- a file URL with neither path nor host is invalid
		if rest == "" or rest:match("^[?#]") then
			return nil
		end
		return scheme
	end
	return rest:match("^[^/?#]+") and scheme or nil
end

local function find_url(line, add)
	for _, scheme in ipairs({ "[hH][tT][tT][pP][sS]?", "[fF][iI][lL][eE]" }) do
		for s, e in line:gmatch("()" .. scheme .. "://" .. URL_CHARS .. "+()") do
			local stop = trim_url_end(line, s, e)
			local value = line:sub(s, stop - 1)
			local sch = value:match("^([%a]+)://")
			if sch and valid_url(sch, value:sub(#sch + 4)) then
				add(s, stop, value)
			end
		end
	end
end

-- herdr's path regex: (~|\.{1,2}|/)?([A-Za-z0-9_.-]+/)+[A-Za-z0-9_.@:+-]+
local SEG = "[%w_.%-]"
local FINAL = "[%w_.@:+%-]"

-- Replay herdr's path regex on one scanned token: leftmost start wins, then
-- the longest run of "segment/" followed by a final segment (give one back
-- when only a "/" follows). The dot prefixes (".", "..") are segments
-- themselves, so only "~" and "/" need explicit prefix handling
-- shortcut: one match per token; herdr's regex can also match the remainder
-- of a token after a mid-token match, which is not replayed here
local function path_match(token)
	for s = 1, #token do
		local c = token:sub(s, s)
		local prev = s > 1 and token:sub(s - 1, s - 1) or ""
		-- a match starting mid-segment can never succeed
		if not (prev:match(SEG) and c:match(SEG)) then
			-- herdr tries the "~"/"/" prefix before the bare form
			local variants = { s }
			if c == "~" or c == "/" then
				variants = { s + 1, s }
			end
			for _, at in ipairs(variants) do
				local chain, p = {}, at
				while true do
					local seg = token:match("^(" .. SEG .. "+)/", p)
					if not seg then
						break
					end
					chain[#chain + 1] = p
					p = p + #seg + 1
				end
				if #chain >= 1 then
					local final = token:match("^" .. FINAL .. "+", p)
					local pos = p
					if not final and #chain >= 2 then
						pos = chain[#chain]
						final = token:match("^" .. FINAL .. "+", pos)
					end
					if final then
						return token:sub(s, pos + #final - 1), s, pos + #final
					end
				end
			end
		end
	end
end

-- Path token scan: a superset of the final-segment class plus "/" and "~", so
-- path_match sees the same token boundaries herdr's regex scans. ASCII only,
-- like herdr; a Japanese character ends a path
local PATH_TOKEN = "[%w_.@:+%-/%~]+"

local function find_path(line, add)
	for s, e in line:gmatch("()" .. PATH_TOKEN .. "()") do
		local value, m_start, m_stop = path_match(line:sub(s, e - 1))
		if value then
			add(s + m_start - 1, s + m_stop - 1, value)
		end
	end
end

-- uuid: version [1-5] and variant [89abAB] are part of the check
local H4 = string.rep("%x", 4)
local UUID = string.rep("%x", 8)
	.. "%-"
	.. H4
	.. "%-[1-5]"
	.. string.rep("%x", 3)
	.. "%-[89abAB]"
	.. string.rep("%x", 3)
	.. "%-"
	.. string.rep("%x", 12)

local function find_uuid(line, add)
	for s, e in line:gmatch("()" .. UUID .. "()") do
		if bounded(line, s, e - 1) then
			add(s, e, line:sub(s, e - 1))
		end
	end
end

local function find_sha(line, add)
	-- 7-40 hex digits; a longer run has no word boundary to cut at, so it yields nothing
	for s, e in line:gmatch("()%x+()") do
		local len = e - s
		if len >= 7 and len <= 40 and bounded(line, s, e - 1) then
			add(s, e, line:sub(s, e - 1))
		end
	end
end

local function find_ipv4(line, add)
	-- shortcut: a group longer than 3 digits drops the whole token, while
	-- herdr's regex re-anchors inside it (only reachable with junk input)
	for s, e in line:gmatch("()%d+%.%d+%.%d+%.%d+()") do
		local value = line:sub(s, e - 1)
		if not value:find("%d%d%d%d") and bounded(line, s, e - 1) then
			add(s, e, value)
		end
	end
end

local function find_number(line, add)
	-- 6+ digit numbers
	for s, e in line:gmatch("()%d+()") do
		if e - s >= 6 and bounded(line, s, e - 1) then
			add(s, e, line:sub(s, e - 1))
		end
	end
end

-- Maximum number of candidates. rex.ui.pick accepts at most 2,000 items, so
-- this defaults to that. Lower it if the picker feels slow, or set nil for no cap
local MAX_CANDIDATES = 2000

-- herdr's default selectors (lower priority wins an overlap)
local selectors = {
	{ label = "URL", priority = 10, find = find_url },
	{ label = "Path", priority = 20, find = find_path },
	{ label = "UUID", priority = 40, find = find_uuid },
	{ label = "Git SHA", priority = 50, find = find_sha },
	{ label = "IPv4", priority = 60, find = find_ipv4 },
	{ label = "Number", priority = 70, find = find_number },
}

local function extract(screen, cap)
	cap = cap or MAX_CANDIDATES
	local all, line_no = {}, 0
	for line in (screen .. "\n"):gmatch("([^\n]*)\n") do
		line_no = line_no + 1
		local found = {}
		for _, selector in ipairs(selectors) do
			selector.find(line, function(start, stop, value)
				found[#found + 1] = {
					start = start,
					stop = stop,
					value = value,
					label = selector.label,
					priority = selector.priority,
					line_no = line_no,
				}
			end)
		end
		-- herdr's resolution order: priority, then length, then position
		table.sort(found, function(a, b)
			if a.priority ~= b.priority then
				return a.priority < b.priority
			end
			local la, lb = a.stop - a.start, b.stop - b.start
			if la ~= lb then
				return la > lb
			end
			return a.start < b.start
		end)

		-- overlaps only matter within a line, like herdr's line check
		local line_accepted = {}
		for _, m in ipairs(found) do
			local ok = true
			for _, a in ipairs(line_accepted) do
				if a.start < m.stop and m.start < a.stop then
					ok = false
					break
				end
			end
			if ok then
				line_accepted[#line_accepted + 1] = m
				all[#all + 1] = m
			end
		end
	end
	-- screen order: top to bottom, left to right
	table.sort(all, function(a, b)
		if a.line_no ~= b.line_no then
			return a.line_no < b.line_no
		end
		return a.start < b.start
	end)
	local items, seen = {}, {}
	for _, m in ipairs(all) do
		if not seen[m.value] then
			seen[m.value] = true
			if cap and #items >= cap then
				break
			end
			items[#items + 1] = { id = m.value, title = m.value, icon = icons[m.label], detail = m.label }
		end
	end
	return items
end

-- Take the last n lines from the text (blank lines count as lines)
local function last_lines(text, n)
	text = text:gsub("\n$", "") -- a single trailing newline ends the last line, it is not a blank line
	local lines = {}
	for line in (text .. "\n"):gmatch("([^\n]*)\n") do
		lines[#lines + 1] = line
	end
	local out = {}
	for i = math.max(1, #lines - n + 1), #lines do
		out[#out + 1] = lines[i]
	end
	return table.concat(out, "\n")
end

return { extract = extract, last_lines = last_lines, MAX_CANDIDATES = MAX_CANDIDATES }
