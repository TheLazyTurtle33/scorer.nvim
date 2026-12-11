require('tests.isolate_data')

local config = require('scorer.core.config')

describe('the config values available to the rest of the plugin after setup or reset', function()
  before_each(function()
    config.reset()
  end)

  it('has correct defaults', function()
    assert.equals(1500, config.values.idle_delay)
    assert.equals(2, config.values.max_shown)
    assert.equals('en', config.values.lang)
    assert.is_true(config.values.integrations)
    assert.equals(150, config.values.score_window)
    assert.equals(1.5, config.values.score_fall_multiplier)
    assert.equals(0.5, config.values.score_streak_strength)
    assert.same({}, config.values.score_weights)
  end)

  it('setup overrides individual values', function()
    config.setup({
      idle_delay = 800,
      score_window = 200,
      score_fall_multiplier = 2.0,
      score_streak_strength = 0.0,
      score_weights = { f_repeat = 0.4 },
    })
    assert.equals(800, config.values.idle_delay)
    assert.equals(2, config.values.max_shown)
    assert.equals(200, config.values.score_window)
    assert.equals(2.0, config.values.score_fall_multiplier)
    assert.equals(0.0, config.values.score_streak_strength)
    assert.same({ f_repeat = 0.4 }, config.values.score_weights)
  end)

  it('setup merges without losing unspecified defaults', function()
    config.setup({ max_shown = 5 })
    assert.equals(1500, config.values.idle_delay)
    assert.equals(5, config.values.max_shown)
    assert.equals(150, config.values.score_window)
    assert.equals(1.5, config.values.score_fall_multiplier)
    assert.equals(0.5, config.values.score_streak_strength)
  end)

  it('reset restores defaults', function()
    config.setup({
      idle_delay = 999,
      max_shown = 10,
      score_window = 50,
      score_fall_multiplier = 3.0,
      score_streak_strength = 1.2,
      score_weights = { j_many = 0.9 },
    })
    config.reset()
    assert.equals(1500, config.values.idle_delay)
    assert.equals(2, config.values.max_shown)
    assert.equals(150, config.values.score_window)
    assert.equals(1.5, config.values.score_fall_multiplier)
    assert.equals(0.5, config.values.score_streak_strength)
    assert.same({}, config.values.score_weights)
  end)

  it('setup allows disabling integrations (#63)', function()
    config.setup({ integrations = false })
    assert.is_false(config.values.integrations)
  end)
end)

describe('when setup is called with an invalid config value', function()
  before_each(function()
    config.reset()
  end)

  it('rejects non-number idle_delay and keeps previous values', function()
    local notified = false
    local orig = vim.notify
    vim.notify = function(msg, _)
      if msg:find('invalid config') then
        notified = true
      end
    end
    local ok, err = pcall(config.setup, { idle_delay = 'fast' })
    vim.notify = orig
    assert.is_true(ok, err)
    assert.is_true(notified)
    assert.equals(1500, config.values.idle_delay)
  end)

  it('rejects invalid score_window, score_weights, score_fall_multiplier, and score_streak_strength', function()
    local orig = vim.notify
    local notifications = 0
    vim.notify = function(msg, _)
      if msg:find('invalid config') then
        notifications = notifications + 1
      end
    end
    config.setup({ score_window = 0 })
    config.setup({ score_window = -10 })
    config.setup({ score_window = 12.5 })
    config.setup({ score_window = 'large' })
    config.setup({ score_weights = 'bad' })
    config.setup({ score_fall_multiplier = 0 })
    config.setup({ score_fall_multiplier = -1.5 })
    config.setup({ score_fall_multiplier = 'steep' })
    config.setup({ score_streak_strength = -0.1 })
    config.setup({ score_streak_strength = 'fast' })
    vim.notify = orig
    assert.equals(10, notifications)
    assert.equals(150, config.values.score_window)
    assert.equals(1.5, config.values.score_fall_multiplier)
    assert.equals(0.5, config.values.score_streak_strength)
    assert.same({}, config.values.score_weights)
  end)
end)
