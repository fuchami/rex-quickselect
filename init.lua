-- quick select: extract candidates from the focused pane's screen text, then
-- pick one to copy to the clipboard or open in the browser.
-- Rex-facing helpers (read_screen, pick) live in picker.lua
---@diagnostic disable: undefined-global

-- Resolve this file's directory, so the checkout can live anywhere.
-- Rex's chunkname is the bare path; standard Lua uses "@path" and some use "=name"
local src = debug.getinfo(1, "S").source or ""
local dir = src:match("^@(.*)[/\\]") or src:match("^=(.*)[/\\]") or src:match("^(.*)[/\\]") or "./"
local picker = dofile(dir .. "/picker.lua")

-- Rex's dofile does not forward arguments to the loaded chunk, so the prefix
-- is fixed here instead of being passed by the loader
local prefix = "ctrl+q"

rex.action({
	name = "quick_select",
	title = "Quick Select: copy text from the screen",
	category = "Pane",
	run = function()
		local items = picker.extract(picker.read_screen())

		if #items == 0 then
			error("Quick Select: no candidates found", 0)
		end

		local sel = picker.pick("quick select>", items)
		if not sel then
			return true
		end

		local cp = rex.exec({ "pbcopy" }, { stdin = sel })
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
		local all = picker.extract(picker.read_screen())

		-- URL candidates are already validated http/https/file, so no scheme
		-- check is needed here
		local urls = {}
		for _, it in ipairs(all) do
			if it.detail == "URL" then
				urls[#urls + 1] = it
			end
		end

		if #urls == 0 then
			if #all == 0 then
				error("Quick Select: no URLs found", 0)
			end

			local kinds = {}
			for i, it in ipairs(all) do
				if i > 10 then
					kinds[#kinds + 1] = ("…%d more"):format(#all - 10)
					break
				end
				kinds[#kinds + 1] = it.detail
			end
			error("Quick Select: no URLs found (other candidates: " .. table.concat(kinds, ", ") .. ")", 0)
		end

		local sel = picker.pick("open url>", urls)
		if not sel then
			return true
		end

		local op = rex.exec({ "open", sel })
		if not (op and op.ok) then
			error("Could not open: " .. tostring(op and op.stderr), 0)
		end

		return true
	end,
})

rex.bind(prefix .. ">space", "quick_select")
rex.bind(prefix .. ">u", "quick_select_open")
