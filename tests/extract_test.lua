-- Verify the extraction logic in lua/rex_quickselect/extract.lua against
-- fixtures, matching herdr-quickselect's matcher (internal/matcher/matcher_test.go)
-- Run: lua tests/extract_test.lua

local here = (arg and arg[0] and arg[0]:match("^(.*)/")) or "."
local root = here .. "/.."
package.path = root .. "/lua/?.lua;" .. root .. "/lua/?/init.lua;" .. package.path
local qs = require("rex_quickselect.extract")

local function has(list, value)
	for _, v in ipairs(list or {}) do
		if v == value then
			return true
		end
	end
	return false
end

-- Group candidate titles by kind. QS_DEBUG=1 prints them
local function kinds(screen)
	local out = {}
	for _, it in ipairs(qs.extract(screen)) do
		if os.getenv("QS_DEBUG") then
			print(it.detail, it.title)
		end
		local list = out[it.detail]
		if list == nil then
			list = {}
			out[it.detail] = list
		end
		list[#list + 1] = it.title
	end
	return out
end

-- the higher-priority selector wins an overlap, values deduplicate
local items = qs.extract("https://example.com/a then https://example.com/a")
assert(#items == 1 and items[1].title == "https://example.com/a", "URL wins the overlap, values dedupe: " .. #items)

-- the URL stops at markdown prose and Japanese text
local md = kinds("参考: (https://github.com/rmarganti/herdr-pluck)、WezTerm")
assert(#(md.URL or {}) == 1, "1 URL: " .. #(md.URL or {}))
assert(md.URL[1] == "https://github.com/rmarganti/herdr-pluck", "stops before ) and 、")
assert(next(md, "URL") == nil, "the overlapping path candidate loses")

-- reserved characters stay in the URL
local reserved = qs.extract("https://example.com/a_(b)?q=a,b&x=(y)#part")
assert(
	#reserved == 1 and reserved[1].title == "https://example.com/a_(b)?q=a,b&x=(y)#part",
	"reserved characters are kept"
)

-- sentence punctuation is trimmed, malformed URLs are rejected
local trimmed = kinds("see https://example.com/path., bad https:///path and https://example.com/%ZZ")
assert(#(trimmed.URL or {}) == 1 and trimmed.URL[1] == "https://example.com/path", "trims ., and rejects bad URLs")
assert(has(kinds("pct https://example.com/a%20b end").URL, "https://example.com/a%20b"), "valid %XX escapes are kept")

-- the scheme is case-insensitive
assert(has(kinds("open HTTPS://EXAMPLE.COM/X now").URL, "HTTPS://EXAMPLE.COM/X"), "scheme is case-insensitive")
-- a file URL needs a path or host
assert(has(kinds("open file:///etc/hosts now").URL, "file:///etc/hosts"), "file URL with a path")
assert(#qs.extract("open file:// now") == 0, "bare file:// is rejected")
assert(#qs.extract("open file://?x now") == 0, "file URL with only a query is rejected")
assert(#qs.extract("open file://#f now") == 0, "file URL with only a fragment is rejected")

local screen = table.concat({
	"┃  docs: [README](https://example.com/docs?a=1)",
	"┃  clone git@github.com:org/repo.git and /Users/fuchami/code/app",
	"--- a/src/foo.rs",
	"+++ b/src/foo.rs",
	"┃  image sha256:" .. string.rep("ab", 32),
	"┃  bg #deadbe id 123e4567-e89b-12d3-a456-426614174000",
	"┃  ipfs Qm" .. string.rep("ab", 22),
	"┃  commit a1b2c3d4e5f67 host 10.0.0.5 port :8080 pid 123456 time 14:52 10:30:45",
}, "\n")

local by = kinds(screen)

assert(has(by.URL, "https://example.com/docs?a=1"), "markdown URL via the ) trim")
assert(#(by.URL or {}) == 1, "1 URL")
assert(has(by.Path, "org/repo.git"), "path inside git@ (herdr's path regex)")
assert(has(by.Path, "/Users/fuchami/code/app"), "absolute path with leading /")
assert(has(by.Path, "a/src/foo.rs"), "diff a/ path")
assert(has(by.Path, "b/src/foo.rs"), "diff b/ path")
assert(#(by.Path or {}) == 4, "4 paths: " .. #(by.Path or {}))
assert(has(by.UUID, "123e4567-e89b-12d3-a456-426614174000"), "uuid with version and variant")
assert(not has(by["Git SHA"], "123e4567"), "sha inside the uuid loses the overlap")
assert(has(by["Git SHA"], "a1b2c3d4e5f67"), "git sha")
assert(not has(by["Git SHA"], "deadbeef"), "hex inside 0x has no word boundary")
assert(has(by.IPv4, "10.0.0.5"), "ipv4")
assert(has(by.Number, "123456"), "6-digit number")
assert(#(by.Number or {}) == 1, "1 number")

-- herdr has no selectors for these; they yield nothing
assert(#qs.extract("id 0xdeadbeef and #deadbe x") == 0, "no 0x or color candidates")

-- uuid: version and variant are part of the pattern
assert(kinds("bad 123e4567-e89b-c2d3-a456-426614174000 end").UUID == nil, "uuid version must be [1-5]")
assert(kinds("bad 123e4567-e89b-12d3-c456-426614174000 end").UUID == nil, "uuid variant must be [89abAB]")

-- newest first (bottom to top), newest occurrence wins dedupe, line as subtitle
local ordered = qs.extract("https://example.com/z first\nplain 123456 middle\nhttps://example.com/z last")
assert(#ordered == 2, "2 unique candidates: " .. #ordered)
assert(ordered[1].title == "https://example.com/z", "newest first: bottom URL")
assert(ordered[1].subtitle == "https://example.com/z last", "subtitle is the newest line")
assert(ordered[2].title == "123456", "upper line after")

-- paths drop a :line[:col] suffix
local path_items = qs.extract("/Users/x/app/main.go:42:10 and src/foo.rs:7")
assert(#path_items == 2, "2 paths: " .. #path_items)
assert(path_items[1].title == "src/foo.rs", "drops :line")
assert(path_items[2].title == "/Users/x/app/main.go", "drops :line:col")

-- custom patterns: whole token (punctuation trimmed), fill captures, openable url
local pats = {
	{ match = "^(%u+%-%d+)$", url = "https://linear.app/t/issue/%1" },
	{ match = "^#(%d+)$", url = "https://github.com/o/r/issues/%1" },
	{ match = "^RFC(%d+)$", url = "https://www.rfc-editor.org/rfc/rfc%1?q=100%%" },
}
local links = qs.extract("see ENG-123, (ENG-456) and #42. mail RFC9110", { patterns = pats })
local by_title = {}
for _, it in ipairs(links) do
	by_title[it.title] = it
end
assert(by_title["ENG-123"] and by_title["ENG-123"].target == "https://linear.app/t/issue/ENG-123", "capture fills url")
assert(by_title["ENG-456"] and by_title["ENG-456"].detail == "Link", "punctuation around a token is trimmed")
assert(by_title["#42"] and by_title["#42"].target == "https://github.com/o/r/issues/42", "hash pattern")
assert(by_title["RFC9110"] and by_title["RFC9110"].target == "https://www.rfc-editor.org/rfc/rfc9110?q=100%", "%% is a literal %")
assert(by_title["ENG-123"].kind == "url", "pattern links are openable")
assert(#qs.extract("ENG-123", { patterns = { { match = "^(%u+%-%d+)$", url = "%0" } } }) == 1, "pattern %0 is the token")

-- candidate cap: the default is MAX_CANDIDATES, an explicit cap wins, newest first
local flood = {}
for i = 100000, 105000 do
	flood[i - 99999] = i
end
local flood_text = table.concat(flood, " ")
assert(#qs.extract(flood_text) == qs.MAX_CANDIDATES, "the default cap is MAX_CANDIDATES")
local capped = qs.extract(flood_text, { cap = 5 })
assert(#capped == 5, "an explicit cap is honored")
assert(capped[1].title == "105000", "the cap keeps the newest candidates")
assert(qs.extract(flood_text, { cap = false })[1].title == "105000", "cap = false keeps all")
assert(#qs.extract(flood_text, nil) == #qs.extract(flood_text), "nil opts uses the default")

-- kind filter applies before the cap: newer numbers cannot hide an older URL
local mixed = "https://example.com/old\n" .. flood_text
assert(#qs.extract(mixed) == qs.MAX_CANDIDATES, "the mixed pane fills the cap with newer numbers")
local only_urls = qs.extract(mixed, { kind = "url" })
assert(#only_urls == 1 and only_urls[1].title == "https://example.com/old", "kind = url finds the older URL")

-- subtitle is capped at 200 bytes without cutting a UTF-8 character
local long_line = "https://example.com/xx " .. string.rep("é", 300)
local long_item = qs.extract(long_line)[1]
assert(long_item and #long_item.subtitle == 199, "subtitle stops before the split character: " .. tostring(long_item and #long_item.subtitle))

print("OK")
