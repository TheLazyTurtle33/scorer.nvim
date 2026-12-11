-- Pure Lua rolling-window habit scorer. No vim.* calls.
--
-- Maintains a fixed-capacity weighted sliding window (total weight == window_size),
-- initialized with neutral prior mass `{ value = 0.5, weight = window_size }`.
--
--   1.0 — every scored keystroke in the window was clean (no better pattern)
--   0.0 — every scored keystroke in the window was penalized (all bad mass)
--   0.5 — fresh session starting baseline
--
-- Every clean editing keystroke pushes `{ value = 1.0, weight = 1.0 }`, always
-- pulling the score toward 1.0. Every detected suboptimal pattern pushes bad
-- mass (`value = 0.0`) weighted by how egregious the habit is, scaled by:
--   * `fall_multiplier` (> 0): makes falling easier than climbing (default 1.5)
--   * `streak_strength` (>= 0): escalates back-to-back bad habits (default 0.5)
--
-- Each pattern spec declares:
--   * `weight` > 0:      base bad mass applied to the window
--   * `undo_clean` >= 0: number of immediately preceding clean (`1.0`) slots
--                        that belonged to this pattern and should be flipped
--                        to `0.0` (0 for Insert/Cmdline/Terminal patterns
--                        whose constituent keys were not pushed as clean slots).

local M = {}

M.DEFAULT_WINDOW = 150
M.INITIAL_SCORE = 0.5
M.DEFAULT_PENALTY = { weight = 3.0, undo_clean = 1 }
M.DEFAULT_FALL_MULTIPLIER = 1.5
M.DEFAULT_STREAK_STRENGTH = 0.5
M.STREAK_DECAY_PER_CLEAN = 0.2
M.MAX_BAD_STREAK = 6.0

-- Per-pattern weights covering every pattern emitted by patterns*.lua.
-- Invariants enforced by unit tests:
--   * weight > 0, undo_clean >= 0, weight >= undo_clean
--   * Tier 1 (minor slips, e.g. f_repeat): small weight (~1.2–2.5)
--   * Tier 2 (moderate inefficiencies & short streaks): medium weight (~3.0–6.5)
--   * Tier 3 (egregious habits & long spam runs): large weight (~8.0–16.0)
M.WEIGHTS = {
  -- Tier 1: minor 1-keystroke micro-optimizations (small subtract)
  f_repeat = { weight = 1.2, undo_clean = 1 },
  y_dollar = { weight = 1.5, undo_clean = 1 },
  d_dollar = { weight = 1.5, undo_clean = 1 },
  c_dollar = { weight = 1.5, undo_clean = 1 },
  zero_then_w = { weight = 1.5, undo_clean = 1 },
  zero_col_then_insert = { weight = 1.5, undo_clean = 1 },
  zero_then_insert = { weight = 1.5, undo_clean = 1 },
  dollar_then_append = { weight = 1.5, undo_clean = 1 },
  k_then_o = { weight = 1.5, undo_clean = 1 },
  x_then_insert = { weight = 1.5, undo_clean = 1 },
  D_then_insert = { weight = 1.5, undo_clean = 1 },
  p_then_rightward = { weight = 1.5, undo_clean = 1 },
  P_then_rightward = { weight = 1.5, undo_clean = 1 },
  insert_co_oneshot = { weight = 1.8, undo_clean = 1 },
  yy_then_p = { weight = 2.0, undo_clean = 2 },
  dd_then_p = { weight = 2.0, undo_clean = 2 },
  gq_then_jumpback = { weight = 2.2, undo_clean = 2 },
  jump_back = { weight = 2.2, undo_clean = 2 },
  v_repeat = { weight = 2.5, undo_clean = 2 },

  -- Tier 2: moderate inefficiencies & short repeat streaks
  dw_then_insert = { weight = 3.0, undo_clean = 2 },
  dd_then_insert = { weight = 3.2, undo_clean = 2 },
  visual_textobj = { weight = 3.5, undo_clean = 3 },
  diw_then_insert = { weight = 3.8, undo_clean = 3 },
  diff_jump_then_insert_next = { weight = 3.5, undo_clean = 2 },
  diff_jump_then_insert_prev = { weight = 3.5, undo_clean = 2 },
  n_then_change = { weight = 4.0, undo_clean = 3 },
  u_repeat = { weight = 3.5, undo_clean = 2 },
  p_repeat = { weight = 3.5, undo_clean = 2 },
  P_repeat = { weight = 3.5, undo_clean = 2 },
  dot_repeat = { weight = 3.5, undo_clean = 2 },
  tilde_repeat = { weight = 3.8, undo_clean = 2 },
  J_repeat = { weight = 3.8, undo_clean = 2 },
  x_repeat = { weight = 4.0, undo_clean = 2 },
  n_repeat = { weight = 4.5, undo_clean = 3 },
  w_repeat = { weight = 5.0, undo_clean = 4 },
  b_repeat = { weight = 5.0, undo_clean = 4 },
  e_repeat = { weight = 5.0, undo_clean = 4 },
  j_repeat_wrapped = { weight = 5.5, undo_clean = 4 },
  k_repeat_wrapped = { weight = 5.5, undo_clean = 4 },
  j_repeat = { weight = 6.0, undo_clean = 4 },
  k_repeat = { weight = 6.0, undo_clean = 4 },
  l_repeat = { weight = 6.5, undo_clean = 4 },
  h_repeat = { weight = 6.5, undo_clean = 4 },
  cursor_center_repeat = { weight = 4.5, undo_clean = 3 },
  insert_bounce = { weight = 4.0, undo_clean = 0 },
  insert_completion_repeat = { weight = 4.0, undo_clean = 0 },
  insert_bs_repeat = { weight = 6.0, undo_clean = 0 },
  cmdline_history_recall = { weight = 4.5, undo_clean = 0 },
  substitute_repeat = { weight = 5.0, undo_clean = 0 },
  ex_file_pingpong = { weight = 6.0, undo_clean = 0 },

  -- Tier 3: egregious habits, long spam runs & heavy manual repetition
  r_run = { weight = 8.0, undo_clean = 5 },
  ca_run = { weight = 8.0, undo_clean = 5 },
  cx_run = { weight = 8.0, undo_clean = 5 },
  fold_open_repeat = { weight = 8.0, undo_clean = 5 },
  fold_close_repeat = { weight = 8.0, undo_clean = 5 },
  ctrl_w_close_repeat = { weight = 8.0, undo_clean = 5 },
  ctrl_w_resize_repeat = { weight = 8.0, undo_clean = 5 },
  ci_dquote_repeat = { weight = 8.5, undo_clean = 5 },
  ci_squote_repeat = { weight = 8.5, undo_clean = 5 },
  dd_run = { weight = 9.0, undo_clean = 5 },
  indent_run = { weight = 9.0, undo_clean = 5 },
  dedent_run = { weight = 9.0, undo_clean = 5 },
  tilde_word_repeat = { weight = 7.0, undo_clean = 0 },
  tilde_line_repeat = { weight = 12.0, undo_clean = 0 },
  manual_return = { weight = 9.0, undo_clean = 5 },
  changelist_return = { weight = 9.0, undo_clean = 5 },
  named_mark_opportunity = { weight = 10.0, undo_clean = 6 },
  insert_left_repeat = { weight = 9.0, undo_clean = 0 },
  insert_right_repeat = { weight = 9.0, undo_clean = 0 },
  tabnew_run = { weight = 9.0, undo_clean = 0 },
  substitute_repeat_wide = { weight = 10.0, undo_clean = 0 },
  terminal_esc_repeat = { weight = 8.0, undo_clean = 0 },
  visual_block_opportunity = { weight = 13.0, undo_clean = 8 },
  macro_opportunity = { weight = 14.0, undo_clean = 9 },
  -- j_many/k_many fire on press #10 (after j_repeat already applied at #5 and
  -- continuations applied on #6..#9), adding an egregious escalation burst.
  j_many = { weight = 10.0, undo_clean = 0 },
  k_many = { weight = 10.0, undo_clean = 0 },
  j_many_diff = { weight = 10.0, undo_clean = 0 },
  k_many_diff = { weight = 10.0, undo_clean = 0 },
}

-- Per-keystroke bad mass when continuing to mash a key PAST its trigger
-- threshold (patterns.lua fires run patterns with `==` so floats aren't
-- spammed). Ordered highest-threshold-first for each key.
local CONTINUATION_RULES = {
  j = {
    { threshold = 10, weight = 2.0, pattern = 'j_many' },
    { threshold = 5, weight = 1.2, pattern = 'j_repeat' },
  },
  k = {
    { threshold = 10, weight = 2.0, pattern = 'k_many' },
    { threshold = 5, weight = 1.2, pattern = 'k_repeat' },
  },
  l = { { threshold = 5, weight = 1.3, pattern = 'l_repeat' } },
  h = { { threshold = 5, weight = 1.3, pattern = 'h_repeat' } },
  w = { { threshold = 5, weight = 1.1, pattern = 'w_repeat' } },
  b = { { threshold = 5, weight = 1.1, pattern = 'b_repeat' } },
  e = { { threshold = 5, weight = 1.1, pattern = 'e_repeat' } },
  n = { { threshold = 4, weight = 1.1, pattern = 'n_repeat' } },
  x = { { threshold = 3, weight = 1.2, pattern = 'x_repeat' } },
  u = { { threshold = 3, weight = 1.0, pattern = 'u_repeat' } },
  p = { { threshold = 3, weight = 1.0, pattern = 'p_repeat' } },
  P = { { threshold = 3, weight = 1.0, pattern = 'P_repeat' } },
  ['.'] = { { threshold = 3, weight = 1.0, pattern = 'dot_repeat' } },
  J = { { threshold = 3, weight = 1.1, pattern = 'J_repeat' } },
  ['~'] = {
    { threshold = 12, weight = 2.0, pattern = 'tilde_line_repeat' },
    { threshold = 6, weight = 1.4, pattern = 'tilde_word_repeat' },
    { threshold = 3, weight = 1.1, pattern = 'tilde_repeat' },
  },
  terminal_esc = { { threshold = 2, weight = 1.8, pattern = 'terminal_esc_repeat' } },
}

local function compute_score(state)
  local weighted_sum = 0.0
  for i = state.head, state.tail do
    local e = state.queue[i]
    weighted_sum = weighted_sum + e.value * e.weight
  end
  return math.max(0.0, math.min(1.0, weighted_sum / state.window_size))
end

-- Computes the live bad-habit streak after accounting for genuine clean keys
-- since the last penalty (excluding `refund_clean` constituent keys that
-- belonged to the newly fired multi-key pattern).
local function effective_streak(state, refund_clean)
  local gap = math.max(0, state.clean_since_penalty - (refund_clean or 0))
  return math.max(0.0, state.bad_streak - gap * M.STREAK_DECAY_PER_CLEAN)
end

-- Pushes `{ value, weight }` into the fixed-capacity window, evicting exactly
-- `w` mass from the oldest entries so total window weight stays == window_size.
local function push_mass(state, value, weight)
  local w = math.min(weight, state.window_size)
  local remaining = w
  while remaining > 0 and state.head <= state.tail do
    local front = state.queue[state.head]
    if front.weight <= remaining + 1e-12 then
      remaining = remaining - front.weight
      state.queue[state.head] = nil
      state.head = state.head + 1
    else
      front.weight = front.weight - remaining
      remaining = 0
    end
  end
  state.tail = state.tail + 1
  state.queue[state.tail] = { value = value, weight = w }
  state.real_weight = math.min(state.window_size, state.real_weight + w)
end

-- Converts up to `max_count` consecutive trailing clean (`value == 1.0`)
-- entries into `value = 0.0`, returning how much weight was flipped. Stops at
-- the first non-clean entry so neutral priors or earlier penalties are never
-- altered.
local function flip_recent_clean(state, max_count)
  local flipped_count = 0
  local flipped_weight = 0.0
  local i = state.tail
  while flipped_count < max_count and i >= state.head do
    local e = state.queue[i]
    if e.value ~= 1.0 then
      break
    end
    e.value = 0.0
    flipped_count = flipped_count + 1
    flipped_weight = flipped_weight + e.weight
    i = i - 1
  end
  return flipped_weight
end

function M.resolve_weight(state, pattern)
  local base = M.WEIGHTS[pattern] or M.DEFAULT_PENALTY
  local override = state.overrides and state.overrides[pattern]
  if type(override) == 'number' then
    local w = math.max(0.1, override)
    return {
      weight = w,
      undo_clean = math.min(base.undo_clean, math.floor(w)),
    }
  end
  if type(override) == 'table' then
    local w = math.max(0.1, override.weight or base.weight)
    local uc = override.undo_clean ~= nil and override.undo_clean or base.undo_clean
    return {
      weight = w,
      undo_clean = math.min(math.max(0, math.floor(uc)), math.floor(w)),
    }
  end
  return base
end

function M.continuation_info(key, count)
  local rules = CONTINUATION_RULES[key]
  if not rules then
    return nil
  end
  for _, rule in ipairs(rules) do
    if count > rule.threshold then
      return rule.weight, rule.pattern
    end
  end
  return nil
end

function M.new(window_size, overrides, opts)
  local size = math.max(1, math.floor(window_size or M.DEFAULT_WINDOW))
  opts = opts or {}
  local fall_mult = opts.fall_multiplier ~= nil and math.max(0.1, opts.fall_multiplier) or M.DEFAULT_FALL_MULTIPLIER
  local streak_str = opts.streak_strength ~= nil and math.max(0.0, opts.streak_strength) or M.DEFAULT_STREAK_STRENGTH
  return {
    window_size = size,
    overrides = overrides or {},
    fall_multiplier = fall_mult,
    streak_strength = streak_str,
    queue = { { value = M.INITIAL_SCORE, weight = size } },
    head = 1,
    tail = 1,
    real_weight = 0.0,
    samples = 0,
    penalties = 0,
    bad_streak = 0.0,
    clean_since_penalty = 0,
    score = M.INITIAL_SCORE,
    last_pattern = nil,
    last_cmd = nil,
    last_delta = 0.0,
  }
end

function M.reset(state)
  state.queue = { { value = M.INITIAL_SCORE, weight = state.window_size } }
  state.head = 1
  state.tail = 1
  state.real_weight = 0.0
  state.samples = 0
  state.penalties = 0
  state.bad_streak = 0.0
  state.clean_since_penalty = 0
  state.score = M.INITIAL_SCORE
  state.last_pattern = nil
  state.last_cmd = nil
  state.last_delta = 0.0
end

local function finalize(state, prev_score, pattern, cmd)
  local next_score = compute_score(state)
  local delta = next_score - prev_score
  state.score = next_score
  state.last_delta = delta
  if pattern then
    state.last_pattern = pattern
    state.last_cmd = cmd
  end
  return {
    score = next_score,
    prev_score = prev_score,
    delta = delta,
    pattern = pattern,
    cmd = cmd,
    bad_streak = effective_streak(state, 0),
  }
end

function M.record_clean(state)
  local prev = state.score
  push_mass(state, 1.0, 1.0)
  state.samples = state.samples + 1
  state.clean_since_penalty = state.clean_since_penalty + 1
  return finalize(state, prev, nil, nil)
end

-- `pushed`: true when the pattern's preceding constituent keystrokes were
-- already pushed as clean slots (Normal/Visual mode); false when they were
-- not (Insert/Cmdline/Terminal mode).
function M.record_pattern(state, pattern, cmd, pushed)
  local prev = state.score
  local spec = M.resolve_weight(state, pattern)
  local streak_refund = pushed ~= false and math.min(spec.undo_clean, state.clean_since_penalty) or 0
  local active_streak = effective_streak(state, streak_refund)
  local streak_mult = 1.0 + active_streak * state.streak_strength
  local effective_weight = math.max(0.1, spec.weight * state.fall_multiplier * streak_mult)

  local max_flip = pushed ~= false and math.min(spec.undo_clean, math.floor(effective_weight)) or 0
  local flipped = max_flip > 0 and flip_recent_clean(state, max_flip) or 0.0
  local extra = effective_weight - flipped
  if extra > 0 then
    push_mass(state, 0.0, extra)
  end

  state.bad_streak = math.min(M.MAX_BAD_STREAK, active_streak + 1.0)
  state.clean_since_penalty = 0
  state.samples = state.samples + 1
  state.penalties = state.penalties + 1
  return finalize(state, prev, pattern, cmd)
end

function M.record_continuation(state, key, count)
  local weight, pattern = M.continuation_info(key, count)
  if not weight then
    return nil
  end
  local prev = state.score
  local active_streak = effective_streak(state, 0)
  local streak_mult = 1.0 + active_streak * state.streak_strength
  local effective_weight = math.max(0.1, weight * state.fall_multiplier * streak_mult)

  push_mass(state, 0.0, effective_weight)
  state.bad_streak = math.min(M.MAX_BAD_STREAK, active_streak + 0.25)
  state.clean_since_penalty = 0
  state.samples = state.samples + 1
  state.penalties = state.penalties + 1
  return finalize(state, prev, pattern, nil)
end

function M.feed_event(state, event)
  if event.kind == 'pattern' then
    return M.record_pattern(state, event.pattern, event.cmd, event.pushed)
  elseif event.kind == 'continuation' then
    return M.record_continuation(state, event.key, event.count)
  elseif event.kind == 'key' then
    local cont = event.run_key and M.record_continuation(state, event.run_key, event.run_count)
    if cont then
      return cont
    end
    return M.record_clean(state)
  elseif event.kind == 'clean' then
    return M.record_clean(state)
  end
  return nil
end

function M.get_score(state)
  return state.score
end

function M.get_details(state)
  return {
    score = state.score,
    window_size = state.window_size,
    samples = state.samples,
    window_fill = state.real_weight,
    penalties = state.penalties,
    bad_streak = effective_streak(state, 0),
    last_pattern = state.last_pattern,
    last_cmd = state.last_cmd,
    last_delta = state.last_delta,
  }
end

return M
