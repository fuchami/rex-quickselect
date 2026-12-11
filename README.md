# rex-quickselect

![demo](assets/demo.gif)

A Rex port of WezTerm's [Quick Select Mode](https://wezterm.org/quickselect.html) and [herdr-quickselect](https://github.com/choplin/herdr-quickselect): pick text (URLs, paths, git SHAs, IPs, UUIDs, and 6+ digit numbers) from the focused pane's screen with a picker and copy or open it.

Two actions:

- `quick_select` — pick a candidate and copy it to the clipboard
- `quick_select_open` — pick a URL and open it in the browser

## Setup

Requires Rex on macOS (uses `pbcopy` and `open`). 
Place this checkout at `~/ghq/github.com/fuchami/rex-quickselect`, or adjust the path below. Load the plugin in `~/.config/rex/init.lua`:

```lua
dofile(os.getenv("HOME") .. "/ghq/github.com/fuchami/rex-quickselect/init.lua")
```

Run `rex config check` and `rex config reload`. 
From a terminal pane, press the prefix (`Ctrl+Q` by default), release it, then press:

- `space` — copy the selected text
- `u` — open the selected URL

The plugin registers these keys itself with `rex.bind` (the prefix is fixed to `ctrl+q` in `init.lua`; Rex's `dofile` does not forward arguments to the loaded chunk, so it cannot be passed here).

## Test

`extract.lua` is pure Lua with no Rex dependency. Run the fixture test with:

```sh
lua extract_test.lua
```

The candidate cap is `MAX_CANDIDATES` in `extract.lua` (default 2,000).

