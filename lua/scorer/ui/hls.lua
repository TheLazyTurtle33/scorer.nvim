local M = {}

-- Re-runs every nvim_set_hl() call on every invocation -- never cache/early-return.
-- In a lazy-loaded setup, nvim-notify may not be loaded yet when scorer's first panel
-- opens; skipping re-evaluation on later calls would permanently lock the Guide
-- highlight groups onto the FloatBorder/NormalFloat/Title fallback even after
-- nvim-notify becomes available. Cheap (just nvim_set_hl() calls), so re-running on
-- every panel open is worth it to always pick up the current nvim-notify state, at
-- the cost of overwriting any manual user customization of these groups on reopen.
function M.setup()
  local has_notify_hl = pcall(require, 'notify') and vim.fn.hlexists('NotifyINFOBorder') == 1
  if has_notify_hl then
    vim.api.nvim_set_hl(0, 'ScorerGuideBorder', { link = 'NotifyINFOBorder' })
    vim.api.nvim_set_hl(0, 'ScorerGuideNormal', { link = 'NotifyINFOBody' })
    vim.api.nvim_set_hl(0, 'ScorerGuideSection', { link = 'NotifyINFOTitle' })
  else
    vim.api.nvim_set_hl(0, 'ScorerGuideBorder', { link = 'FloatBorder' })
    vim.api.nvim_set_hl(0, 'ScorerGuideNormal', { link = 'NormalFloat' })
    vim.api.nvim_set_hl(0, 'ScorerGuideSection', { link = 'Title' })
  end
  vim.api.nvim_set_hl(0, 'ScorerGuideKey', { link = 'Special' })
  vim.api.nvim_set_hl(0, 'ScorerGuideMastered', { link = 'DiagnosticOk' })
  vim.api.nvim_set_hl(0, 'ScorerGuideLearning', { link = 'DiagnosticWarn' })
  vim.api.nvim_set_hl(0, 'ScorerGuideHint', { link = 'Comment' })
  vim.api.nvim_set_hl(0, 'ScorerGuideSuppressed', { link = 'Comment' })
  vim.api.nvim_set_hl(0, 'ScorerGuidePinned', { link = 'DiagnosticInfo' })
  -- Guide: "used to know this, gone quiet" signal. Deliberately not
  -- DiagnosticWarn — ScorerGuideLearning already owns that, see ui/CLAUDE.md.
  vim.api.nvim_set_hl(0, 'ScorerGuideForgotten', { link = 'DiagnosticHint' })

  -- Suggestion float: category-colored border so a returning user can recognize
  -- motion / edit / search / … at a glance without reading the title.
  vim.api.nvim_set_hl(0, 'ScorerSuggestMotion', { link = 'Special' })
  vim.api.nvim_set_hl(0, 'ScorerSuggestEdit', { link = 'Function' })
  vim.api.nvim_set_hl(0, 'ScorerSuggestSearch', { link = 'String' })
  vim.api.nvim_set_hl(0, 'ScorerSuggestWindow', { link = 'Type' })
  vim.api.nvim_set_hl(0, 'ScorerSuggestFold', { link = 'Constant' })
  vim.api.nvim_set_hl(0, 'ScorerSuggestMark', { link = 'Identifier' })
  vim.api.nvim_set_hl(0, 'ScorerSuggestMacro', { link = 'PreProc' })
  -- diff: DiffChange rather than a syntax group like the other
  -- categories — unlike "motion is keyword-ish, edit is function-ish", there
  -- is no syntax group that reads as "diff-ish"; Neovim's own DiffChange
  -- highlight IS the concept this category is about, so it is a more
  -- meaningful link than picking an arbitrary syntax color by loose analogy.
  -- See ui/CLAUDE.md.
  vim.api.nvim_set_hl(0, 'ScorerSuggestDiff', { link = 'DiffChange' })
  -- Ex commands (:g, :norm, ...) are statement-like — the nearest syntax
  -- group to a colon command, matching the other categories' "what kind of
  -- thing is this" intuition (see ui/CLAUDE.md's category table).
  vim.api.nvim_set_hl(0, 'ScorerSuggestEx', { link = 'Statement' })
  vim.api.nvim_set_hl(0, 'ScorerSuggestTerminal', { link = 'Statement' })
  vim.api.nvim_set_hl(0, 'ScorerSuggestKey', { link = 'Special' })
  vim.api.nvim_set_hl(0, 'ScorerSuggestReason', { link = 'Comment' })

  -- Adoption celebration: distinct success styling so it never reads as a new suggestion.
  vim.api.nvim_set_hl(0, 'ScorerCelebrate', { link = 'DiagnosticOk' })

  -- Shared foundation for the Progress/Guide/Stats panel redesigns:
  -- ScorerDim for never-tried / de-emphasized text, ScorerH1 for section/status headings.
  -- See ui/CLAUDE.md for the full color-language reference before adding another state color.
  vim.api.nvim_set_hl(0, 'ScorerDim', { link = 'Comment' })
  vim.api.nvim_set_hl(0, 'ScorerH1', { link = 'Title' })
end

-- Applies `group` to a byte range on one buffer line, reproducing
-- nvim_buf_add_highlight()'s legacy col_end == -1 / out-of-range-tolerant
-- semantics via nvim_buf_set_extmark(strict = false) rather than
-- vim.hl.range(). See
-- docs/adr/0105-hls-set-range-legacy-highlight-semantics.md for why.
function M.set_range(buf, ns, group, lnum, col_start, col_end)
  if col_end == -1 then
    col_end = #vim.api.nvim_buf_get_lines(buf, lnum, lnum + 1, true)[1]
  end
  vim.api.nvim_buf_set_extmark(buf, ns, lnum, col_start, {
    end_col = col_end,
    hl_group = group,
    strict = false,
  })
end

return M
