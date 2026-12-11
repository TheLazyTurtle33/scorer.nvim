require('tests.isolate_data')

local scorer = require('scorer')
local logger = require('scorer.core.logger')

local function feed(keys)
  local raw = vim.api.nvim_replace_termcodes(keys, true, false, true)
  vim.api.nvim_feedkeys(raw, 'tx', false)
end

local function make_buf(lines)
  local buf = vim.api.nvim_create_buf(false, true)
  vim.api.nvim_set_current_buf(buf)
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, lines)
  vim.api.nvim_win_set_cursor(0, { 1, 0 })
  return buf
end

describe('scorer rolling score integration & inter-plugin API', function()
  local augroup
  local autocmd_events

  before_each(function()
    autocmd_events = {}
    augroup = vim.api.nvim_create_augroup('test_scorer_events', { clear = true })
    vim.api.nvim_create_autocmd('User', {
      group = augroup,
      pattern = 'ScorerScoreChanged',
      callback = function(ev)
        table.insert(autocmd_events, ev.data)
      end,
    })
  end)

  after_each(function()
    vim.api.nvim_del_augroup_by_id(augroup)
    feed('<Esc>')
  end)

  it('starts at 0.5 before setup(), wires up cleanly on setup(), and exposes get_score / get_score_details', function()
    assert.equals(0.5, scorer.get_score())
    assert.equals(0.5, scorer.get_score_details().score)

    scorer.setup({ score_window = 60 })
    assert.equals(0.5, scorer.get_score())
    assert.equals(60, scorer.get_score_details().window_size)
  end)

  it('raises the score on clean Normal-mode editing and emits ScorerScoreChanged + Lua listeners', function()
    scorer.setup({ score_window = 60 })
    scorer.reset_score()
    vim.wait(20, function()
      return false
    end)
    autocmd_events = {}

    local listener_events = {}
    local unsub = scorer.on_score_change(function(data)
      table.insert(listener_events, data)
    end)
    -- Broken external listener must not break scorer or other listeners
    local unsub_bad = scorer.on_score_change(function()
      error('boom from consumer plugin')
    end)

    make_buf({ 'alpha beta gamma delta epsilon', 'one two three four five' })
    feed('wwbb0$')

    assert.is_true(scorer.get_score() > 0.5)
    assert.is_true(scorer.get_score_details().samples >= 6)

    vim.wait(100, function()
      return #autocmd_events >= 6 and #listener_events >= 6
    end)
    assert.is_true(#autocmd_events >= 6)
    assert.is_true(#listener_events >= 6)
    assert.equals(scorer.get_score(), autocmd_events[#autocmd_events].score)
    assert.is_true(autocmd_events[#autocmd_events].delta > 0)

    -- Unsubscribe stops further Lua listener calls
    local count_before = #listener_events
    unsub()
    unsub_bad()
    feed('w')
    vim.wait(30, function()
      return false
    end)
    assert.equals(count_before, #listener_events)
  end)

  it('excludes plain Insert-mode prose typing from window credit while still penalizing Insert bad habits', function()
    scorer.setup({ score_window = 60 })
    scorer.reset_score()
    make_buf({ 'hello world' })

    -- Note: feedkeys(..., 'tx') exits Insert mode at the end of a call, so keep
    -- each Insert session inside a single feed() invocation.
    -- Entering Insert mode ('i') is 1 Normal-mode keystroke; the 44 prose chars
    -- plus <Esc> inside Insert mode must add ZERO extra scored samples.
    feed('ityping a whole paragraph of plain prose here<Esc>')
    assert.equals(1, scorer.get_score_details().samples)
    local after_prose = scorer.get_score()

    -- Deliberate Insert-mode shortcut (<C-w>) earns clean credit (+1 for 'i', +1 for <C-w>)
    feed('iword<C-w><Esc>')
    assert.equals(3, scorer.get_score_details().samples)
    assert.is_true(scorer.get_score() > after_prose)

    -- Spamming 5x <BS> triggers insert_bs_repeat and lowers the score
    local before_bs = scorer.get_score()
    feed('iabcdef<BS><BS><BS><BS><BS><Esc>')
    assert.is_true(scorer.get_score() < before_bs)
    assert.equals('insert_bs_repeat', scorer.get_score_details().last_pattern)

    -- Spamming 5x <Left> triggers insert_left_repeat and lowers the score further
    local before_left = scorer.get_score()
    feed('iabcdef<Left><Left><Left><Left><Left><Esc>')
    assert.is_true(scorer.get_score() < before_left)
    assert.equals('insert_left_repeat', scorer.get_score_details().last_pattern)
  end)

  it('penalizes egregious j-spam far more than minor f_repeat and keeps dropping past j #10', function()
    scorer.setup({ score_window = 60 })
    local lines = {}
    for i = 1, 50 do
      lines[i] = 'alpha beta gamma alpha beta gamma ' .. i
    end
    make_buf(lines)

    -- Measure f_repeat impact from neutral
    scorer.reset_score()
    feed('fafa')
    local after_fafa = scorer.get_score()
    assert.equals('f_repeat', scorer.get_score_details().last_pattern)

    -- Measure j_many impact from neutral
    scorer.reset_score()
    vim.api.nvim_win_set_cursor(0, { 1, 0 })
    feed('jjjjjjjjjj')
    local after_j10 = scorer.get_score()
    assert.equals('j_many', scorer.get_score_details().last_pattern)
    assert.is_true(after_j10 < after_fafa)

    -- Continuing to mash j past #10 must keep driving score DOWN (never recovering)
    feed('jjjjjjjjjjjjjjjjjjjj')
    local after_j30 = scorer.get_score()
    assert.is_true(after_j30 < after_j10)
    assert.is_true(after_j30 < 0.2)
  end)

  it('scores Visual mode keys and Cmdline commands', function()
    scorer.setup({ score_window = 60 })
    scorer.reset_score()
    make_buf({ 'alpha beta gamma', 'delta epsilon zeta' })

    -- Visual mode clean motion raises score
    feed('vw<Esc>')
    assert.is_true(scorer.get_score() > 0.5)

    -- Visual mode bad habit (viw + d -> visual_textobj) lowers score
    local before_v = scorer.get_score()
    feed('viwd')
    assert.equals('visual_textobj', scorer.get_score_details().last_pattern)
    assert.is_true(scorer.get_score() < before_v)

    -- Clean Ex command (:silent) raises score
    scorer.reset_score()
    feed(':silent<CR>')
    assert.is_true(scorer.get_score() > 0.5)
  end)

  it('ignores normal Terminal typing while penalizing Terminal <Esc> spam and continuations', function()
    scorer.setup({ score_window = 60 })
    scorer.reset_score()
    make_buf({ 'terminal test' })

    local function set_mode(m)
      local real_mode = vim.fn.mode
      vim.fn.mode = function()
        return m
      end
      vim.api.nvim_exec_autocmds('ModeChanged', { modeline = false })
      vim.fn.mode = real_mode
    end

    set_mode('t')
    feed('jklh')
    assert.equals(0.5, scorer.get_score())
    assert.equals(0, scorer.get_score_details().samples)

    feed('<Esc><Esc>')
    local after_two = scorer.get_score()
    assert.is_true(after_two < 0.5)
    assert.equals('terminal_esc_repeat', scorer.get_score_details().last_pattern)

    feed('<Esc>')
    assert.is_true(scorer.get_score() < after_two)
    set_mode('n')
  end)

  it('escalates back-to-back bad habits faster from a high score and exposes bad_streak in events', function()
    scorer.setup({ score_window = 60 })
    scorer.reset_score()
    make_buf({
      'alpha beta gamma delta epsilon',
      'alpha beta gamma delta epsilon',
      'alpha beta gamma delta epsilon',
      'alpha beta gamma delta epsilon',
    })

    -- Climb up with clean editing
    for _ = 1, 20 do
      feed('wb')
    end
    local high = scorer.get_score()
    assert.is_true(high > 0.75)

    -- Trigger back-to-back f_repeat habits: 2nd drop must be steeper than 1st
    autocmd_events = {}
    feed('0fafa')
    local after_1 = scorer.get_score()
    local drop_1 = high - after_1
    assert.equals(1.0, scorer.get_score_details().bad_streak)

    feed('0fafa')
    local after_2 = scorer.get_score()
    local drop_2 = after_1 - after_2
    assert.is_true(drop_2 > drop_1)
    assert.is_true(scorer.get_score_details().bad_streak > 1.5)

    vim.wait(100, function()
      return #autocmd_events >= 2
    end)
    assert.is_true(autocmd_events[#autocmd_events].bad_streak > 1.5)
  end)

  it('reset_score() resets score to 0.5 without erasing logger usage, while reset(true) resets both', function()
    scorer.setup({ score_window = 60 })
    scorer.reset_score()
    make_buf({ 'alpha beta gamma' })
    logger.mark_shown('j')
    feed('wwbb')
    assert.is_true(scorer.get_score() > 0.5)

    scorer.reset_score()
    assert.equals(0.5, scorer.get_score())
    assert.equals(1, logger.get('j').shown)

    -- Calling reset_score() when already at 0.5 is a clean no-op (no event emitted)
    vim.wait(30, function()
      return false
    end)
    autocmd_events = {}
    scorer.reset_score()
    vim.wait(30, function()
      return false
    end)
    assert.equals(0, #autocmd_events)

    -- Full reset(true) wipes usage AND resets score
    feed('wwbb')
    assert.is_true(scorer.get_score() > 0.5)
    local orig_notify = vim.notify
    vim.notify = function() end
    scorer.reset(true)
    vim.notify = orig_notify
    assert.equals(0.5, scorer.get_score())
    assert.same({}, logger.get_all())
  end)
end)
