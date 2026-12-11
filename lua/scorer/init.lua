local M = {}

local score = require('scorer.core.score')

local _initialized = false
local _score_state = score.new()
local _score_listeners = {}

local function dispatch_score_change(update)
  if not update or update.score == update.prev_score then
    return
  end
  local payload = {
    score = update.score,
    prev_score = update.prev_score,
    delta = update.delta,
    pattern = update.pattern,
    cmd = update.cmd,
    bad_streak = update.bad_streak,
  }
  -- Deferred off the vim.on_key() hot path so external plugin listeners and
  -- autocmds can never block keystroke handling or hit on_key API limits.
  vim.schedule(function()
    vim.api.nvim_exec_autocmds('User', {
      pattern = 'ScorerScoreChanged',
      modeline = false,
      data = payload,
    })
    for _, cb in ipairs(_score_listeners) do
      pcall(cb, payload)
    end
  end)
end

function M.setup(opts)
  if _initialized then
    return
  end
  _initialized = true

  local cfg = require('scorer.core.config')
  local logger = require('scorer.core.logger')
  local suggest = require('scorer.core.suggest')
  local integrations = require('scorer.core.integrations')

  cfg.setup(opts)
  _score_state = score.new(cfg.values.score_window, cfg.values.score_weights, {
    fall_multiplier = cfg.values.score_fall_multiplier,
    streak_strength = cfg.values.score_streak_strength,
  })
  -- Wired before logger.setup(): its initial load can already find an
  -- unparsable usage.json and move it aside.
  logger.on_corrupt = function(path)
    vim.notify(require('scorer.i18n').load().notifications.usage_corrupt:format(path), vim.log.levels.WARN)
  end
  logger.setup()
  -- Populates the keymap-override / plugin-detection cache immediately,
  -- then keeps it fresh on VimEnter (late-loaded plugins) and SourcePost
  -- (lazy-loaded plugin scripts sourced after startup). Self-contained here,
  -- same as logger.setup() registering its own autocmds -- init.lua stays a
  -- pure wiring layer, it does not register autocmds itself.
  integrations.setup()

  -- Wire cross-layer callbacks here (the only place any module knows about
  -- the others' roles).
  --   logger fires patterns → suggest handles them.
  --   logger emits score events → rolling habit score updates & broadcasts.
  --   suggest wants to display → ui.float renders.
  logger.on_pattern = suggest.queue
  logger.on_score_event = function(event)
    dispatch_score_change(score.feed_event(_score_state, event))
  end
  suggest.on_show = function(suggestion, focused, pattern)
    require('scorer.ui.float').show(suggestion, focused, pattern)
  end
  suggest.on_adopt = function(cmd)
    require('scorer.ui.float').celebrate(cmd)
  end
  suggest.setup_idle()

  if not logger.is_guide_seen() then
    logger.mark_guide_seen()
    vim.defer_fn(function()
      require('scorer.ui.guide').open()
    end, 300)
  end
end

-- Returns the current rolling habit score in [0.0, 1.0]. Starts at 0.5 each
-- Neovim session and is safe to call even before setup().
function M.get_score()
  return score.get_score(_score_state)
end

-- Returns a snapshot table with score, window_size, samples, window_fill,
-- penalties, bad_streak, last_pattern, last_cmd, and last_delta.
function M.get_score_details()
  return score.get_details(_score_state)
end

-- Subscribes a Lua callback to score changes. Returns an unsubscribe function.
-- Plugins can alternatively listen for the `User` autocmd `ScorerScoreChanged`.
function M.on_score_change(cb)
  vim.validate('cb', cb, 'function')
  table.insert(_score_listeners, cb)
  return function()
    for i = #_score_listeners, 1, -1 do
      if _score_listeners[i] == cb then
        table.remove(_score_listeners, i)
        break
      end
    end
  end
end

-- Resets the session's rolling habit score back to 0.5 without touching
-- persisted usage.json data.
function M.reset_score()
  local prev = score.get_score(_score_state)
  score.reset(_score_state)
  dispatch_score_change({
    score = score.get_score(_score_state),
    prev_score = prev,
    delta = score.get_score(_score_state) - prev,
    pattern = nil,
    cmd = nil,
    bad_streak = 0.0,
  })
end

-- :ScorerReset entry point; `force` is the bang, which skips the prompt.
function M.reset(force)
  local logger = require('scorer.core.logger')
  local str = require('scorer.i18n').load().notifications
  if not force and vim.fn.confirm(str.reset_confirm, str.reset_choices, 2) ~= 1 then
    vim.notify(str.reset_cancelled, vim.log.levels.INFO)
    return
  end
  logger.reset()
  logger.clear_disk()
  M.reset_score()
  vim.notify(str.reset, vim.log.levels.INFO)
end

return M
