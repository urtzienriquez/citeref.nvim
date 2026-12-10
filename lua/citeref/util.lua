--- citeref.nvim – shared utilities
local M = {}

-- ─────────────────────────────────────────────────────────────
-- Entry preview rendering (shared by all picker backends)
-- ─────────────────────────────────────────────────────────────

local PREVIEW_NS = vim.api.nvim_create_namespace("citeref_preview")

--- Set a window option like :setlocal. (`vim.wo[win].x = v` is :set: it also changes the global
--- value, so windows the user opens afterwards would inherit it.)
function M.set_win_option(win, name, value)
  vim.api.nvim_set_option_value(name, value, { win = win, scope = "local" })
end

M.PREVIEW_HIGHLIGHTS = {
  CiterefPreviewKey = "Special",
  CiterefPreviewLabel = "Label",
  CiterefPreviewTitle = "Title",
  CiterefPreviewAuthor = "Identifier",
  CiterefPreviewYear = "Number",
  CiterefPreviewJournal = "String",
  CiterefPreviewAbstract = "Normal",
}

--- Define the preview highlight groups as default links; a user's own definition wins.
--- Called on every render, so a :colorscheme that clears them does not leave them blank.
function M.define_preview_highlights()
  for group, link in pairs(M.PREVIEW_HIGHLIGHTS) do
    vim.api.nvim_set_hl(0, group, { link = link, default = true })
  end
end

--- Write a highlighted CiterefEntry preview into `buf`, and make the windows that show it wrap
--- long fields under the value column.
---@param buf integer
---@param entry CiterefEntry
---@param opts? { abstract?: boolean }  see parse.entry_preview_lines
function M.render_entry_preview(buf, entry, opts)
  if not (buf and vim.api.nvim_buf_is_valid(buf)) then
    return
  end
  M.define_preview_highlights()
  local parse = require("citeref.parse")
  local lines, marks = parse.entry_preview_lines(entry, opts)
  local ma = vim.bo[buf].modifiable
  vim.bo[buf].modifiable = true
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, lines)
  vim.bo[buf].modifiable = ma
  vim.api.nvim_buf_clear_namespace(buf, PREVIEW_NS, 0, -1)
  for _, m in ipairs(marks) do
    pcall(vim.api.nvim_buf_set_extmark, buf, PREVIEW_NS, m[1], m[2], { end_col = m[3], hl_group = m[4] })
  end
  for _, win in ipairs(vim.fn.win_findbuf(buf)) do
    M.set_win_option(win, "wrap", true)
    M.set_win_option(win, "linebreak", true)
    M.set_win_option(win, "breakindent", true)
    M.set_win_option(win, "breakindentopt", "shift:" .. parse.PREVIEW_LABEL_WIDTH)
  end
end

function M.save_context()
  local win = vim.api.nvim_get_current_win()
  local buf = vim.api.nvim_get_current_buf()
  local row, col = unpack(vim.api.nvim_win_get_cursor(0))
  local mode = vim.api.nvim_get_mode().mode
  return {
    win = win,
    buf = buf,
    row = row,
    col = col,
    was_insert_mode = mode:find("i") ~= nil,
  }
end

function M.set_cursor_after(buf, win, row, start_col, inserted_text)
  if not vim.api.nvim_buf_is_valid(buf) then
    return
  end
  local winid = (win and vim.api.nvim_win_is_valid(win)) and win or 0
  local target_col = start_col + #inserted_text
  pcall(vim.api.nvim_set_current_win, winid)
  pcall(vim.api.nvim_set_current_buf, buf)
  pcall(vim.api.nvim_win_set_cursor, winid, { row, target_col })
end

function M.reenter_insert(buf, win, row, col, inserted_len)
  local winid = (win and vim.api.nvim_win_is_valid(win)) and win or 0
  pcall(vim.api.nvim_set_current_win, winid)
  pcall(vim.api.nvim_set_current_buf, buf)

  local line = vim.api.nvim_buf_get_lines(buf, row - 1, row, false)[1] or ""
  local target_col = col + inserted_len
  pcall(vim.api.nvim_win_set_cursor, winid, { row, target_col })

  local key = target_col >= #line and vim.api.nvim_replace_termcodes("a", true, false, true)
    or vim.api.nvim_replace_termcodes("i", true, false, true)

  vim.cmd("set eventignore+=InsertEnter")
  vim.api.nvim_feedkeys(key, "n", true)
  local restore = vim.api.nvim_replace_termcodes(
    "<C-o>:set eventignore-=InsertEnter<CR>",
    true, false, true
  )
  vim.api.nvim_feedkeys(restore, "n", true)
end

function M.insert_at_context(ctx, text)
  if not ctx or not text or text == "" then
    return
  end
  if not vim.api.nvim_buf_is_valid(ctx.buf) then
    return
  end
  if ctx.win and vim.api.nvim_win_is_valid(ctx.win) then
    pcall(vim.api.nvim_set_current_win, ctx.win)
  end
  pcall(vim.api.nvim_set_current_buf, ctx.buf)

  local row = ctx.row
  local col = ctx.was_insert_mode and ctx.col or ctx.col + 1

  local ok = pcall(function()
    vim.api.nvim_buf_set_text(ctx.buf, row - 1, col, row - 1, col, { text })
  end)
  if not ok then
    pcall(vim.api.nvim_put, { text }, "c", false, true)
    return
  end

  M.set_cursor_after(ctx.buf, ctx.win, row, col, text)
  if ctx.was_insert_mode then
    M.reenter_insert(ctx.buf, ctx.win, row, col, #text)
  end
end

--- Append keys to the LaTeX cite command enclosing the saved cursor position,
--- rewriting its key list without spaces, e.g. \citep{a, b} → \citep{a,b,c}.
---@param ctx table  context from save_context()
---@param keys string[]
---@return string|nil new key list, nil if nothing was inserted
function M.append_to_latex_cite(ctx, keys)
  if not ctx or not vim.api.nvim_buf_is_valid(ctx.buf) then
    return nil
  end
  local LATEX_FORMATS = require("citeref.latex_formats")
  if ctx.win and vim.api.nvim_win_is_valid(ctx.win) then
    pcall(vim.api.nvim_set_current_win, ctx.win)
  end
  pcall(vim.api.nvim_set_current_buf, ctx.buf)

  local row = ctx.row
  local line = vim.api.nvim_buf_get_lines(ctx.buf, row - 1, row, false)[1] or ""
  local cite = LATEX_FORMATS.enclosing_cite(line, ctx.col, ctx.was_insert_mode)
  if not cite then
    return nil
  end

  local col = cite.close_col
  if not col then
    col = ctx.was_insert_mode and ctx.col or ctx.col + 1
    col = math.max(col, cite.open_col + 1)
  end
  local existing = cite.keys
  if not cite.close_col then
    existing = vim.split(line:sub(cite.open_col + 2, col), ",", { trimempty = true })
    existing = vim.tbl_filter(function(k)
      return k ~= ""
    end, vim.tbl_map(vim.trim, existing))
  end
  local merged = LATEX_FORMATS.merge_keys(existing, keys)
  if not merged then
    return nil
  end
  local text = LATEX_FORMATS.join(merged)
  local inserted = cite.close_col and text or (text .. "}")

  -- Replace everything between "{" and "}" (or the cursor, if unclosed)
  local start = cite.open_col + 1
  local ok = pcall(vim.api.nvim_buf_set_text, ctx.buf, row - 1, start, row - 1, col, { inserted })
  if not ok then
    return nil
  end

  -- Leave the cursor right after the last key (before "}")
  M.set_cursor_after(ctx.buf, ctx.win, row, start, text)
  if ctx.was_insert_mode then
    M.reenter_insert(ctx.buf, ctx.win, row, start, #text)
  end
  return text
end

return M
