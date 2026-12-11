<div align="center">

# scorer.nvim

**Habit-guidance and live rolling efficiency scoring for Neovim — forked from [kamegoro/tobira.nvim](https://github.com/kamegoro/tobira.nvim).**

`scorer.nvim` preserves all of `tobira.nvim`'s passive habit guidance (watching how you edit and quietly suggesting better Vim commands) while maintaining a live floating-point habit score in `[0.0, 1.0]` and exposing an inter-plugin API so other Neovim plugins can consume it.

<a href="./LICENSE"><img alt="License: MIT" src="https://img.shields.io/badge/license-MIT-blue?style=flat"></a>

[Features](#-features) • [Habit Score](#-habit-score) • [Plugin API](#-plugin-api) • [Usage](#-usage) • [Configuration](#-configuration)

</div>

---

## ✨ Features

- 👀 **Fully passive** — reads keystrokes via `vim.on_key()`; no config required, zero impact on your existing mappings
- 🎯 **78 detected patterns** across motion, edit, search, window, fold, mark, macro, diff, ex, and terminal — repeated `f` searches, `dw`→`i` instead of `cw`, retyping the same `:s///` substitution instead of `&`/`g&`, and more
- 📊 **Rolling floating-point habit score (`0.0` – `1.0`)** — starts at `0.5` each Neovim session, updates smoothly across a large weighted sliding window, and weights patterns by severity (minor slips like `fafa` subtract a tiny amount; egregious habits like `j`×10 or missed macros shift much more)
- 🔌 **Inter-plugin API** — Lua API (`get_score()`, `get_score_details()`, `on_score_change()`, `reset_score()`) plus a `User` autocmd (`ScorerScoreChanged`) for statuslines, widgets, or custom plugins
- 💬 **All tobira guidance intact** — ambient suggestions, `:ScorerGuide`, `:ScorerProgress`, `:ScorerStats`, `:ScorerReset`, mastery tracking, level progression, i18n, and keymap-override awareness

## 📊 Habit Score

`scorer.nvim` maintains a session-local floating-point score in `[0.0, 1.0]`:

- **`0.5`** — starting baseline at the beginning of each Neovim session
- **`1.0`** — every scored editing action in the rolling window was clean (no suboptimal pattern detected)
- **`0.0`** — every scored editing action in the rolling window belonged to suboptimal habits

How the window behaves:

- **Smooth, responsive window**: Default capacity is `150` weighted editing units (`score_window = 150`), large enough that a single slip never whipsaws the score while still moving noticeably during editing.
- **Easier to fall than to climb**: Bad-habit penalties are scaled by `score_fall_multiplier` (default `1.5`), so slipping costs more than a single clean keystroke recovers.
- **Back-to-back bad habit acceleration**: Committing bad habits consecutively escalates penalty weight via `score_streak_strength` (default `0.5`, adding `+50%` per back-to-back bad habit and cooling back down as you edit cleanly).
- **Weighted penalties**: Patterns are weighted across three tiers:
  - *Minor slips* (e.g. `fafa` instead of `fa;`, `d$` instead of `D`): small subtraction
  - *Moderate inefficiencies* (e.g. `dd`→`i` instead of `cc`, `viwd` instead of `diw`, 5× `j`/`<BS>`): medium shift
  - *Egregious habits* (e.g. 10+ `j`/`k`, missed macros, repeated `<Left>`/`<Right>` in Insert mode, repeated `<Esc>` in Terminal mode): large shift, plus ongoing penalties if you keep mashing past the threshold
- **Insert-mode prose excluded**: Plain typing in Insert mode (and normal shell input in Terminal mode) does not inflate the window; Insert-mode bad habits (`<BS>`, `<Left>`, `<Right>`, `<Esc>` bounce) are still penalized, while deliberate Insert shortcuts (`<C-w>`, `<C-n>`, `<C-o>`) earn clean credit.

## 🔌 Plugin API

Other Neovim plugins can pull the score on demand or subscribe to live updates:

### Pull API (Lua)

```lua
local scorer = require('scorer')

-- Current score as a number in [0.0, 1.0] (safe to call even before setup())
local s = scorer.get_score()

-- Detailed snapshot table
local details = scorer.get_score_details()
-- {
--   score        = 0.742,
--   window_size  = 150,
--   samples      = 84,
--   window_fill  = 84.0,
--   penalties    = 3,
--   bad_streak   = 1.0,
--   last_pattern = 'f_repeat',
--   last_cmd     = ';',
--   last_delta   = -0.008,
-- }

-- Reset only the rolling score back to 0.5 (preserves usage.json)
scorer.reset_score()
```

### Push API — `User` autocmd (`ScorerScoreChanged`)

Fired asynchronously (via `vim.schedule`, never blocking `vim.on_key()`) whenever the score changes:

```lua
vim.api.nvim_create_autocmd('User', {
  pattern = 'ScorerScoreChanged',
  callback = function(ev)
    local d = ev.data
    -- d = { score, prev_score, delta, pattern, cmd, bad_streak }
    -- e.g. refresh your statusline or plugin widget
  end,
})
```

### Push API — Lua callback

```lua
local unsubscribe = require('scorer').on_score_change(function(data)
  -- data = { score, prev_score, delta, pattern, cmd, bad_streak }
end)

-- Later, stop listening:
unsubscribe()
```

## ⚡️ Requirements

- Neovim 0.9+
- [nvim-notify](https://github.com/rcarriga/nvim-notify) _(optional — if installed, scorer's suggestion window matches its color scheme)_

## 🚀 Usage

| Command | Description |
|---|---|
| `:Scorer` | Show the next suggestion now (ignores cooldown). Press `q` / `Esc` to dismiss. |
| `:ScorerGuide` | Toggle the cheatsheet panel |
| `:ScorerProgress` | Show skill tree with mastery glyphs and a cursor-driven detail preview. `x` = suppress, `p` = pin, `g`/`s` = jump to guide/stats, `q`/`Esc`/`<C-c>` = close. |
| `:ScorerStats` | Show usage stats: command distribution (never/tried/familiar/mastered) and efficiency gap suggestions |
| `:ScorerReset` | Clear all usage data and reset the session score to `0.5` (asks for confirmation; `:ScorerReset!` skips it) |
| `:checkhealth scorer` | Diagnose your install — Neovim version, data directory, usage.json validity, `lang` config, and remapped keys |

Full documentation is available in Neovim via `:help scorer`.

## ⚙️ Configuration

All options are optional — the defaults work out of the box.

```lua
require('scorer').setup({
  lang                = 'en',    -- 'en' | 'ja' | 'zh' | 'es' | 'fr' | 'de'
  idle_delay          = 1500,    -- ms of inactivity before showing an ambient suggestion
  idle_suggestions    = true,    -- enable ambient idle suggestions
  suggestion_cooldown = 300,     -- s between automatic suggestions (default: 5 min)
  max_shown           = 2,       -- max times to suggest the same command per session
  integrations        = true,    -- boost suggestions when a known helper plugin is installed
  score_window          = 150,   -- rolling window capacity (positive integer)
  score_fall_multiplier = 1.5,   -- > 0: scales all penalties relative to clean keys (higher = easier to fall)
  score_streak_strength = 0.5,   -- >= 0: extra penalty multiplier per back-to-back bad habit (0 disables)
  score_weights         = {},    -- optional per-pattern weight overrides, e.g. { f_repeat = 1.0 }
})
```

## License

MIT — originally created by [kamegoro](https://github.com/kamegoro/tobira.nvim).
