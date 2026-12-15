---@meta

-- Rex APIs used by this plugin that Amber's partial rex.lua does not declare.
-- Kept in sync with https://www.superlogical.com/rex/docs/reference/lua

---@class RexUiPickItem
---@field id? string
---@field title? string
---@field subtitle? string
---@field icon? string
---@field detail? string
---@field selected? boolean

---@class RexUiPickOptions
---@field title? string
---@field placeholder? string
---@field items (string|RexUiPickItem)[]
---@field multiple? boolean
---@field allow_other? boolean

---@class RexUi
---@field pick fun(opts: RexUiPickOptions): string?, string?

---@class RexBlock
---@field call fun(creator: string, method: string, args?: table): table?, string?

---@class RexApi
---@field bind fun(key: string, target: string|fun(ctx: table, ev: table), args?: table)
---@field ui RexUi
---@field block RexBlock

-- Rex documents `run` as returning the action's result, which is any value;
-- Amber's rex.lua narrows it to table.
---@class RexAction
---@field run fun(ctx: table, args: RexActionArgs): any
