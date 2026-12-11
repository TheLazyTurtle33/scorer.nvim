require('tests.isolate_data')

local score = require('scorer.core.score')

describe('core.score rolling habit score', function()
  it('starts at 0.5 with neutral window and empty counters', function()
    local s = score.new()
    assert.equals(0.5, score.get_score(s))
    assert.same({
      score = 0.5,
      window_size = score.DEFAULT_WINDOW,
      samples = 0,
      window_fill = 0.0,
      penalties = 0,
      bad_streak = 0.0,
      last_pattern = nil,
      last_cmd = nil,
      last_delta = 0.0,
    }, score.get_details(s))
  end)

  it('climbs smoothly to 1.0 over a full window of clean keystrokes and clamps at 1.0', function()
    local s = score.new(20)
    local prev = 0.5
    for _ = 1, 20 do
      local u = score.record_clean(s)
      assert.is_true(u.score > prev)
      assert.is_true(u.delta > 0)
      assert.is_nil(u.pattern)
      prev = u.score
    end
    assert.near(1.0, score.get_score(s), 1e-9)
    assert.near(20.0, score.get_details(s).window_fill, 1e-9)

    -- Additional clean keystrokes stay clamped at 1.0 with zero delta
    local extra = score.record_clean(s)
    assert.near(1.0, extra.score, 1e-9)
    assert.near(0.0, extra.delta, 1e-9)
  end)

  it('drops smoothly to 0.0 when every keystroke in the window is bad and clamps at 0.0', function()
    local s = score.new(20)
    score.record_pattern(s, 'j_many', '}', true)
    for count = 11, 25 do
      score.record_continuation(s, 'j', count)
    end
    assert.near(0.0, score.get_score(s), 1e-9)

    local extra = score.record_continuation(s, 'j', 26)
    assert.near(0.0, extra.score, 1e-9)
    assert.near(0.0, extra.delta, 1e-9)
  end)

  it('always lowers score on any bad pattern even when below 0.5, and always raises on clean keys', function()
    local s = score.new(50)
    -- Drive score down below 0.35
    score.record_pattern(s, 'j_many', '}', true)
    score.record_pattern(s, 'j_many', '}', true)
    assert.is_true(score.get_score(s) < 0.35)

    -- Even the mildest pattern (f_repeat) must still subtract (never raise)
    local before_f = score.get_score(s)
    local uf = score.record_pattern(s, 'f_repeat', ';', true)
    assert.is_true(uf.score < before_f)
    assert.is_true(uf.delta < 0)

    -- Clean keystroke must raise the score
    local uc = score.record_clean(s)
    assert.is_true(uc.score > uf.score)
    assert.is_true(uc.delta > 0)
  end)

  it('makes falling easier than climbing and lets fall_multiplier tune the asymmetry', function()
    local s_mild = score.new(100, {}, { fall_multiplier = 1.0, streak_strength = 0.0 })
    local s_default = score.new(100, {}, { fall_multiplier = 1.5, streak_strength = 0.0 })
    local s_steep = score.new(100, {}, { fall_multiplier = 2.5, streak_strength = 0.0 })

    local u_mild = score.record_pattern(s_mild, 'dd_then_insert', 'cc', false)
    local u_default = score.record_pattern(s_default, 'dd_then_insert', 'cc', false)
    local u_steep = score.record_pattern(s_steep, 'dd_then_insert', 'cc', false)

    assert.is_true(math.abs(u_mild.delta) < math.abs(u_default.delta))
    assert.is_true(math.abs(u_default.delta) < math.abs(u_steep.delta))

    -- Even 1 clean keystroke recovers far less than 1 default penalty took away
    local climb = score.record_clean(s_default)
    assert.is_true(climb.delta < math.abs(u_default.delta))
  end)

  it('accelerates drops on back-to-back bad habits from a high score, configurable via streak_strength', function()
    local function run_back_to_back(streak_strength)
      local s = score.new(150, {}, { fall_multiplier = 1.5, streak_strength = streak_strength })
      for _ = 1, 150 do
        score.record_clean(s)
      end
      assert.near(1.0, score.get_score(s), 1e-9)

      -- 3 identical moderate habits back-to-back, including their constituent clean keys
      local drops = {}
      for _ = 1, 3 do
        local before = score.get_score(s)
        -- dd_then_insert has undo_clean = 2 (the two `d` keys pushed right before `i`)
        score.record_clean(s)
        score.record_clean(s)
        score.record_pattern(s, 'dd_then_insert', 'cc', true)
        table.insert(drops, before - score.get_score(s))
      end
      return drops, score.get_score(s), score.get_details(s).bad_streak
    end

    local flat_drops, flat_final = run_back_to_back(0.0)
    local med_drops, med_final, med_streak = run_back_to_back(0.5)
    local steep_drops, steep_final = run_back_to_back(1.2)

    -- With streak_strength = 0, each identical back-to-back slip drops the exact same amount
    assert.near(flat_drops[1], flat_drops[2], 1e-9)
    assert.near(flat_drops[2], flat_drops[3], 1e-9)

    -- With streak_strength > 0, each consecutive back-to-back slip drops MORE than the last
    -- (and the constituent `d`,`d` keys did NOT break the streak!)
    assert.is_true(med_drops[2] > med_drops[1])
    assert.is_true(med_drops[3] > med_drops[2])
    assert.near(3.0, med_streak, 1e-9)

    -- Stronger streak_strength falls strictly faster
    assert.is_true(steep_final < med_final)
    assert.is_true(med_final < flat_final)
  end)

  it('cools down bad_streak during sustained clean editing and caps it at MAX_BAD_STREAK', function()
    local s = score.new(150, {}, { fall_multiplier = 1.5, streak_strength = 0.5 })
    for _ = 1, 10 do
      score.record_pattern(s, 'f_repeat', ';', false)
    end
    assert.equals(score.MAX_BAD_STREAK, score.get_details(s).bad_streak)

    -- Clean keys steadily cool the live bad_streak back down to 0
    for _ = 1, 10 do
      score.record_clean(s)
    end
    assert.is_true(score.get_details(s).bad_streak < score.MAX_BAD_STREAK)
    assert.is_true(score.get_details(s).bad_streak > 0)

    for _ = 1, 30 do
      score.record_clean(s)
    end
    assert.equals(0.0, score.get_details(s).bad_streak)
  end)

  it('weights minor slips like f_repeat much smaller than egregious habits like j_many and macro_opportunity', function()
    local function steady_state_drop(fn)
      local s = score.new(150)
      for _ = 1, 150 do
        score.record_clean(s)
      end
      assert.near(1.0, score.get_score(s), 1e-9)
      fn(s)
      return 1.0 - score.get_score(s)
    end

    local f_drop = steady_state_drop(function(s)
      score.record_clean(s)
      score.record_pattern(s, 'f_repeat', ';', true)
    end)
    local ddi_drop = steady_state_drop(function(s)
      score.record_clean(s)
      score.record_clean(s)
      score.record_pattern(s, 'dd_then_insert', 'cc', true)
    end)
    local j_rep_drop = steady_state_drop(function(s)
      for _ = 1, 4 do
        score.record_clean(s)
      end
      score.record_pattern(s, 'j_repeat', '{n}j', true)
    end)
    local j_many_full_drop = steady_state_drop(function(s)
      for _ = 1, 4 do
        score.record_clean(s)
      end
      score.record_pattern(s, 'j_repeat', '{n}j', true)
      for c = 6, 9 do
        score.record_continuation(s, 'j', c)
      end
      score.record_pattern(s, 'j_many', '}', true)
    end)
    local macro_drop = steady_state_drop(function(s)
      for _ = 1, 9 do
        score.record_clean(s)
      end
      score.record_pattern(s, 'macro_opportunity', '@q', true)
    end)

    -- Strict ordering: f_repeat < dd_then_insert < j_repeat < macro_opportunity < full j_many run
    assert.is_true(f_drop > 0 and f_drop < 0.02)
    assert.is_true(f_drop < ddi_drop)
    assert.is_true(ddi_drop < j_rep_drop)
    assert.is_true(j_rep_drop < macro_drop)
    assert.is_true(macro_drop < j_many_full_drop)
    -- Egregious run is > 10x larger than minor f_repeat without collapsing the whole window
    assert.is_true(j_many_full_drop > f_drop * 10)
    assert.is_true(j_many_full_drop < 0.45)
  end)

  it('flips recent clean keys without altering neutral prior or earlier penalties', function()
    local opts = { fall_multiplier = 1.0, streak_strength = 0.0 }
    local s = score.new(10, {}, opts)
    -- No clean keys yet: d_dollar (weight 1.5, undo_clean 1) pushes 1.5 of 0.0 replacing 1.5 of 0.5
    -- sum = 8.5 * 0.5 = 4.25 -> 0.425
    score.record_pattern(s, 'd_dollar', 'D', true)
    assert.near(0.425, score.get_score(s), 1e-9)

    -- Starting fresh: 1 clean key then d_dollar (weight 1.5, undo_clean 1)
    -- d pushes (1.0, 1.0); $ flips d to (0.0, 1.0) and pushes (0.0, 0.5)
    -- Total window: 8.5 of 0.5 + 1.5 of 0.0 = 4.25 -> 0.425 (strictly below 0.5!)
    local s2 = score.new(10, {}, opts)
    score.record_clean(s2)
    score.record_pattern(s2, 'd_dollar', 'D', true)
    assert.near(0.425, score.get_score(s2), 1e-9)

    -- Insert-mode pattern (pushed == false) does not flip preceding Normal clean key
    local s3 = score.new(10, {}, opts)
    score.record_clean(s3) -- (1.0, 1.0)
    score.record_pattern(s3, 'macro_opportunity', '@q', false) -- weight 14 clamped to 10 -> all 0.0
    assert.near(0.0, score.get_score(s3), 1e-9)
  end)

  it('preserves exact window weight conservation across mixed clean and weighted penalties', function()
    local s = score.new(25)
    for i = 1, 40 do
      if i % 7 == 0 then
        score.record_pattern(s, 'insert_bs_repeat', '<C-w>', false)
      elseif i % 5 == 0 then
        score.record_pattern(s, 'f_repeat', ';', true)
      else
        score.record_clean(s)
      end
      local total_w = 0.0
      for idx = s.head, s.tail do
        total_w = total_w + s.queue[idx].weight
      end
      assert.near(25.0, total_w, 1e-9)
    end
  end)

  it('supports numeric and table weight overrides, minimum clamping, exact flip (extra == 0), and unknown fallback', function()
    local s = score.new(10, {
      f_repeat = 2.0,
      y_dollar = -5.0, -- clamped to 0.1
      j_repeat = { weight = 4.0, undo_clean = 4 },
    }, { fall_multiplier = 1.0, streak_strength = 0.0 })
    assert.same({ weight = 2.0, undo_clean = 1 }, score.resolve_weight(s, 'f_repeat'))
    assert.same({ weight = 0.1, undo_clean = 0 }, score.resolve_weight(s, 'y_dollar'))
    assert.same({ weight = 4.0, undo_clean = 4 }, score.resolve_weight(s, 'j_repeat'))
    assert.same(score.DEFAULT_PENALTY, score.resolve_weight(s, 'nonexistent_pattern'))

    -- When effective_weight == undo_clean and 4 clean keys precede it, flipped == weight so extra == 0
    for _ = 1, 4 do
      score.record_clean(s)
    end
    score.record_pattern(s, 'j_repeat', '{n}j', true)
    -- 6 of 0.5 + 4 of 0.0 = 3.0 / 10 = 0.30
    assert.near(0.30, score.get_score(s), 1e-9)
  end)

  it('escalates continuation weights across thresholds and ignores non-exceeded runs', function()
    assert.is_nil(score.continuation_info('z', 99))
    assert.is_nil(score.continuation_info('j', 5))
    local w6, pat6 = score.continuation_info('j', 6)
    assert.equals(1.2, w6)
    assert.equals('j_repeat', pat6)
    local w11, pat11 = score.continuation_info('j', 11)
    assert.equals(2.0, w11)
    assert.equals('j_many', pat11)

    local tw4, tp4 = score.continuation_info('~', 4)
    assert.equals(1.1, tw4)
    assert.equals('tilde_repeat', tp4)
    local tw7, tp7 = score.continuation_info('~', 7)
    assert.equals(1.4, tw7)
    assert.equals('tilde_word_repeat', tp7)
    local tw13, tp13 = score.continuation_info('~', 13)
    assert.equals(2.0, tw13)
    assert.equals('tilde_line_repeat', tp13)

    local esc3, escp = score.continuation_info('terminal_esc', 3)
    assert.equals(1.8, esc3)
    assert.equals('terminal_esc_repeat', escp)

    local s = score.new(10)
    assert.is_nil(score.record_continuation(s, 'j', 3))
  end)

  it('routes all event kinds through feed_event and resets cleanly', function()
    local s = score.new(10)
    local u1 = score.feed_event(s, { kind = 'clean' })
    assert.is_true(u1.delta > 0)

    local u2 = score.feed_event(s, { kind = 'key', run_key = 'j', run_count = 3 })
    assert.is_true(u2.delta > 0)
    assert.is_nil(u2.pattern)

    local u3 = score.feed_event(s, { kind = 'key', run_key = 'j', run_count = 11 })
    assert.is_true(u3.delta < 0)
    assert.equals('j_many', u3.pattern)

    local u4 = score.feed_event(s, { kind = 'continuation', key = 'terminal_esc', count = 3 })
    assert.is_true(u4.delta < 0)
    assert.equals('terminal_esc_repeat', u4.pattern)

    local u5 = score.feed_event(s, { kind = 'pattern', pattern = 'f_repeat', cmd = ';', pushed = true })
    assert.equals('f_repeat', u5.pattern)
    assert.equals(';', u5.cmd)
    assert.is_true(u5.bad_streak > 0)

    assert.is_nil(score.feed_event(s, { kind = 'unknown' }))

    score.reset(s)
    assert.equals(0.5, score.get_score(s))
    assert.equals(0, score.get_details(s).samples)
    assert.equals(0, score.get_details(s).penalties)
    assert.equals(0.0, score.get_details(s).bad_streak)
    assert.is_nil(score.get_details(s).last_pattern)
  end)

  it('defines a valid weight for every pattern emitted by patterns*.lua', function()
    local files = {
      'lua/scorer/core/patterns.lua',
      'lua/scorer/core/patterns_insert.lua',
      'lua/scorer/core/patterns_cmdline.lua',
      'lua/scorer/core/patterns_terminal.lua',
    }
    local discovered = {}
    for _, path in ipairs(files) do
      local f = assert(io.open(path, 'r'))
      local content = f:read('*a')
      f:close()
      for name in content:gmatch("pattern%s*=%s*'([%w_]+)'") do
        discovered[name] = true
      end
    end

    local count = 0
    for name in pairs(discovered) do
      count = count + 1
      local w = score.WEIGHTS[name]
      assert.is_table(w, 'Missing weight in score.WEIGHTS for pattern: ' .. name)
      assert.is_true(w.weight > 0, 'Invalid weight for ' .. name)
      assert.is_true(w.undo_clean >= 0 and math.floor(w.undo_clean) == w.undo_clean, 'Invalid undo_clean for ' .. name)
      assert.is_true(
        w.weight >= w.undo_clean,
        string.format('%s: weight (%.2f) must be >= undo_clean (%d)', name, w.weight, w.undo_clean)
      )
    end
    assert.is_true(count >= 70)
  end)
end)
