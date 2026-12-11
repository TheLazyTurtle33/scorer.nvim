# Consuming the Habit Score from Another Plugin

`scorer.nvim` tracks a rolling session habit score in `[0.0, 1.0]` (starting at `0.5` each Neovim session) and exposes both **pull** and **push** APIs for other Neovim plugins.

- `0.0` — every scored keystroke in the rolling window was penalized
- `0.5` — fresh session baseline
- `1.0` — every scored keystroke in the rolling window was clean

---

## 1. Pull API (Read on Demand)

Always guard `require('scorer')` with `pcall` if `scorer.nvim` is an optional dependency. `get_score()` and `get_score_details()` are safe to call even before `scorer.setup()` runs.

```lua
local ok, scorer = pcall(require, 'scorer')
if not ok then
  return
end

-- Current rolling score (float in [0.0, 1.0])
local value = scorer.get_score()

-- Detailed snapshot table
local details = scorer.get_score_details()
-- {
--   score        = 0.74,       -- current score in [0.0, 1.0]
--   window_size  = 150,        -- configured rolling window capacity
--   samples      = 84,         -- total scored events this session
--   window_fill  = 91.5,       -- non-neutral mass currently in the window (0..window_size)
--   penalties    = 3,          -- penalty events recorded this session
--   bad_streak   = 1.0,        -- live back-to-back bad-habit streak (0.0..6.0)
--   last_pattern = 'f_repeat', -- most recent bad pattern name, or nil
--   last_cmd     = ';',        -- suggested better command for last_pattern, or nil
--   last_delta   = -0.012,     -- score change from the most recent event
-- }
```

To reset only the rolling score back to `0.5` (without touching persisted `usage.json`):

```lua
scorer.reset_score()
```

---

## 2. Push API (React to Score Changes)

Notifications are dispatched asynchronously via `vim.schedule`, so listener code never runs inside the `vim.on_key()` hot path. Both push mechanisms deliver the same payload table:

```lua
{
  score      = 0.74,       -- new score in [0.0, 1.0]
  prev_score = 0.752,      -- score before this event
  delta      = -0.012,     -- score - prev_score
  pattern    = 'f_repeat', -- bad pattern name, or nil on clean keystroke / reset
  cmd        = ';',        -- suggested better command, or nil
  bad_streak = 1.0,        -- live back-to-back bad-habit streak
}
```

### Option A: `User` Autocmd (`ScorerScoreChanged`) — Recommended for Loose Coupling

Your plugin does **not** need to `require('scorer')` or depend on load order:

```lua
local group = vim.api.nvim_create_augroup('MyPluginScorer', { clear = true })

vim.api.nvim_create_autocmd('User', {
  group = group,
  pattern = 'ScorerScoreChanged',
  callback = function(ev)
    local d = ev.data
    -- Example: react when falling on a bad-habit streak
    if d.delta < 0 and d.bad_streak >= 2.0 then
      -- d.score, d.pattern, d.cmd, d.bad_streak
    end
  end,
})
```

### Option B: Direct Lua Subscription (`on_score_change`)

Registers a callback and returns an `unsubscribe()` function. Listener errors are isolated with `pcall`.

```lua
local ok, scorer = pcall(require, 'scorer')
if ok then
  local unsubscribe = scorer.on_score_change(function(d)
    -- d = { score, prev_score, delta, pattern, cmd, bad_streak }
  end)

  -- Later, to stop listening:
  -- unsubscribe()
end
```

---

## 3. Quick Example: Statusline (`lualine.nvim`)

```lua
local function scorer_component()
  local ok, scorer = pcall(require, 'scorer')
  if not ok then
    return ''
  end
  return string.format('%.0f%%', scorer.get_score() * 100)
end
```
