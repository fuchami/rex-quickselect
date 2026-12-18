-- Pure logic that extracts candidates from screen text, with the same
-- selectors and overlap resolution as herdr-quickselect (internal/matcher)

local icons = {
	URL = "link",
	Link = "link",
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

local LEADING_PUNCT = "^[%(%[{<'\"`]+"
local TRAILING_PUNCT = "[%.,;:!%?%)%]}>'\"`]+$"

-- Fill a URL template: %0 = the whole match, %1..%9 = captures, %% = %
local function fill_url(template, whole, caps)
	return (template:gsub("%%([%d%%])", function(c)
		if c == "%" then
			return "%"
		end
		if c == "0" then
			return whole
		end
		return caps[tonumber(c)] or ""
	end))
end

-- User patterns match a whole whitespace-separated token (surrounding
-- punctuation removed), like rex-fzf-links
local function make_find_patterns(patterns)
	return function(line, add)
		for s, e in line:gmatch("()%S+()") do
			local tok = line:sub(s, e - 1)
			local lead = tok:match(LEADING_PUNCT) or ""
			local inner = tok:sub(#lead + 1):gsub(TRAILING_PUNCT, "")
			if inner ~= "" then
				for _, p in ipairs(patterns) do
					local res = { inner:find(p.match) }
					if res[1] == 1 and res[2] == #inner then
						local caps = {}
						for i = 3, #res do
							caps[i - 2] = tostring(res[i])
						end
						local start = s + #lead
						add(start, start + #inner, inner, { target = fill_url(p.url, inner, caps) })
						break
					end
				end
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
		local value, m_start = path_match(line:sub(s, e - 1))
		if value then
			value = value:gsub(":%d+:%d+$", ""):gsub(":%d+$", "") -- drop :line[:col]
			local start = s + m_start - 1
			add(start, start + #value, value)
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
-- this defaults to that. Lower it if the picker feels slow, or set opts.cap = false for no cap
local MAX_CANDIDATES = 2000

-- Keep the source line short in the picker.
-- shortcut: subtitle is cut at 200 bytes; raise it or window around the match if full lines matter
local MAX_SUBTITLE = 200

local function subtitle_of(line)
	local text = line:match("^%s*(.-)%s*$")
	if #text <= MAX_SUBTITLE then
		return text
	end
	local cut = text:sub(1, MAX_SUBTITLE)
	local i = #cut
	while i > 0 do
		local b = cut:byte(i)
		if b < 0x80 or b >= 0xC0 then
			break
		end
		i = i - 1
	end
	if i == 0 then
		return ""
	end
	local lead = cut:byte(i)
	local need = 1
	if lead >= 0xF0 then
		need = 4
	elseif lead >= 0xE0 then
		need = 3
	elseif lead >= 0xC0 then
		need = 2
	end
	if #cut - i + 1 < need then
		cut = cut:sub(1, i - 1)
	end
	return cut
end

-- herdr's default selectors (lower priority wins an overlap)
local selectors = {
	{ label = "URL", priority = 10, kind = "url", find = find_url },
	{ label = "Path", priority = 20, find = find_path },
	{ label = "UUID", priority = 40, find = find_uuid },
	{ label = "Git SHA", priority = 50, find = find_sha },
	{ label = "IPv4", priority = 60, find = find_ipv4 },
	{ label = "Number", priority = 70, find = find_number },
}

local function extract(screen, opts)
	opts = opts or {}
	local cap = opts.cap
	if cap == nil then
		cap = MAX_CANDIDATES
	end
	local patterns = opts.patterns
	local list = { selectors[1] }
	if patterns and #patterns > 0 then
		list[#list + 1] = { label = "Link", priority = 15, kind = "url", find = make_find_patterns(patterns) }
	end
	for i = 2, #selectors do
		list[#list + 1] = selectors[i]
	end

	local lines = {}
	for line in (screen .. "\n"):gmatch("([^\n]*)\n") do
		lines[#lines + 1] = line
	end

	local items, seen = {}, {}
	-- newest first: bottom to top, so old duplicates do not fill the cap
	for li = #lines, 1, -1 do
		local line = lines[li]
		local subtitle = subtitle_of(line)
		local found = {}
		for _, selector in ipairs(list) do
			if opts.kind == nil or selector.kind == opts.kind then
				selector.find(line, function(start, stop, value, extra)
					found[#found + 1] = {
						start = start,
						stop = stop,
						value = value,
						label = selector.label,
						priority = selector.priority,
						kind = selector.kind,
						target = extra and extra.target,
						subtitle = subtitle,
					}
				end)
			end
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
		local claimed = {}
		local line_accepted = {}
		for _, m in ipairs(found) do
			local ok = true
			for i = m.start, m.stop - 1 do
				if claimed[i] then
					ok = false
					break
				end
			end
			if ok then
				for i = m.start, m.stop - 1 do
					claimed[i] = true
				end
				line_accepted[#line_accepted + 1] = m
			end
		end
		-- right to left within the line is newer
		table.sort(line_accepted, function(a, b)
			return a.start > b.start
		end)
		for _, m in ipairs(line_accepted) do
			if not seen[m.value] then
				seen[m.value] = true
				if cap and #items >= cap then
					return items
				end
				items[#items + 1] = {
					id = m.value,
					title = m.value,
					subtitle = m.subtitle,
					icon = icons[m.label],
					detail = m.label,
					target = m.target or m.value,
					kind = m.kind,
				}
			end
		end
	end
	return items
end

return { extract = extract, MAX_CANDIDATES = MAX_CANDIDATES }
