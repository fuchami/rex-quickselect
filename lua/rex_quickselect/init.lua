-- quick select: extract candidates from the focused pane's screen text, then
-- pick one to copy to the clipboard or open in the browser.
-- Rex-facing helpers (read_screen, pick) live in picker.lua
---@diagnostic disable: undefined-global

local picker = require("rex_quickselect.picker")

local M = {}

---@param opts table
---@param ctx? AmberPluginContext
function M.setup(opts, ctx)
	opts = opts or {}
	-- must match the user's Rex prefix; Rex exposes no API to read it here
	local prefix = opts.prefix or "ctrl+q"
	local patterns = opts.patterns or {}
	for i, p in ipairs(patterns) do
		if type(p) ~= "table" or type(p.match) ~= "string" or type(p.url) ~= "string" then
			error("rex-quickselect: patterns[" .. i .. "] needs a string match and url", 0)
		end
		if not pcall(string.find, "a", p.match) then
			error("rex-quickselect: patterns[" .. i .. "] has an invalid Lua pattern: " .. p.match, 0)
		end
	end

	rex.action({
		name = "quick_select",
		title = "Quick Select: copy text from the screen",
		category = "Pane",
		run = function()
			local items = picker.extract(picker.read_screen(), { patterns = patterns })

			if #items == 0 then
				error("Quick Select: no candidates found", 0)
			end

			local sel = picker.pick("quick select>", items)
			if not sel then
				return true
			end

			local cp = rex.exec({ "pbcopy" }, { stdin = sel.title })
			if not (cp and cp.ok) then
				error("Copy failed: " .. tostring(cp and cp.stderr), 0)
			end

			return true
		end,
	})

	rex.action({
		name = "quick_select_open",
		title = "Quick Select: open the selected URL",
		category = "Pane",
		run = function()
			-- only URL and custom pattern items carry a target to open; filter
			-- before the cap so many other candidates cannot hide a URL
			local urls = picker.extract(picker.read_screen(), { patterns = patterns, kind = "url" })

			if #urls == 0 then
				error("Quick Select: no URLs found", 0)
			end

			local sel = picker.pick("open url>", urls)
			if not sel then
				return true
			end

			local op = rex.exec({ "open", sel.target })
			if not (op and op.ok) then
				error("Could not open: " .. tostring(op and op.stderr), 0)
			end

			return true
		end,
	})

	rex.bind(prefix .. ">space", "quick_select")
	rex.bind(prefix .. ">u", "quick_select_open")
end

return M
