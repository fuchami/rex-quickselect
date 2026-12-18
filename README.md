# rex-quickselect

![demo](assets/demo.gif)

A Rex port of WezTerm's [Quick Select Mode](https://wezterm.org/quickselect.html) and [herdr-quickselect](https://github.com/choplin/herdr-quickselect): pick text (URLs, paths, git SHAs, IPs, UUIDs, and 6+ digit numbers) from the focused pane's text with a picker and copy or open it.

Two actions:

- `quick_select` — pick a candidate and copy it to the clipboard
- `quick_select_open` — pick a URL and open it in the browser

## Install

Requires Rex on macOS (uses `pbcopy` and `open`). 
You can install it with [Amber](https://github.com/rawnly/amber) or load it manually.

Declare the plugin in `~/.config/rex/init.lua`:

```lua
amber.setup({
  plugins = {
    { "fuchami/rex-quickselect", main = "rex_quickselect", opts = { prefix = "ctrl+q" } },
  },
})
```

Then install it:

```sh
amber install fuchami/rex-quickselect
```

`main = "rex_quickselect"` is required: the entry point is `lua/rex_quickselect/init.lua`, and the repository name (`rex-quickselect`) does not resolve to it.

For a local checkout during development, point at the directory instead (local `path` plugins are never installed or updated):

```lua
{ "fuchami/rex-quickselect", main = "rex_quickselect", path = "/absolute/path/to/rex-quickselect" }
```

### Without Amber

Clone the repository anywhere and load the module directly. In `~/.config/rex/init.lua`:

```lua
local dir = os.getenv("HOME") .. "/ghq/github.com/fuchami/rex-quickselect"
package.path = dir .. "/lua/?.lua;" .. dir .. "/lua/?/init.lua;" .. package.path
require("rex_quickselect").setup({ prefix = "ctrl+q" })
```

Adjust `dir` to the checkout location, then run `rex config check` and `rex config reload`.

The plugin searches the newest 512 KiB of the pane's scrollback (wrapped lines joined).
It lists each candidate once, newest first, showing the line it came from.

## Options

- `prefix` (default `"ctrl+q"`) — the Rex prefix used for the key bindings. Set it to the prefix configured in Rex.
- `patterns` (default `{}`) — custom link patterns. Each entry has a Lua `match` that must match a whole token (surrounding punctuation is stripped) and a `url` to open, where `%0` is the token, `%1`–`%9` its captures, and `%%` a literal `%`:
  ```lua
  patterns = {
    { match = "^(%u+%-%d+)$", url = "https://linear.app/your-team/issue/%1" },
    { match = "^#(%d+)$", url = "https://github.com/your-org/your-repo/issues/%1" },
  }
  ```
  Copy takes the token as shown (`ENG-123`); open uses the filled `url`.

## Keys

From a terminal pane, press the prefix, release it, then press:

- `space` — copy the selected text
- `u` — open the selected URL

The plugin registers these keys itself with `rex.bind`.

## Test

The tests use pure Lua (no Rex dependency). Run them with:

```sh
lua tests/extract_test.lua
lua tests/picker_test.lua
```

The candidate cap is `MAX_CANDIDATES` in `extract.lua` (default 2,000).
