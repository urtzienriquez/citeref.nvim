--- citeref.nvim – integration with Neovim's own mechanisms:
---   'tagfunc'    <C-]> / :tag / <C-x><C-]> on a citation key → its .bib entry
---   'omnifunc'   <C-x><C-o> completes citation keys
---   'keywordprg' K on a citation shows its entry in a float
--- Each hook claims only citations; anywhere else it hands over to what the buffer had before
--- (an LSP client, an ftplugin's omnifunc, the old 'keywordprg').
local parse = require("citeref.parse")

local M = {}

local TAGFUNC = "v:lua.require'citeref.native'.tagfunc"
local OMNIFUNC = "v:lua.require'citeref.native'.omnifunc"
local KEYWORDPRG = ":Citeref show"

---@param buf integer
---@param method string
local function has_lsp(buf, method)
  return #vim.lsp.get_clients({ bufnr = buf, method = method }) > 0
end

--- The citation key under the cursor, when it names an entry of a .bib.
--- LaTeX matches are only taken from cite commands (not \ref{}, \label{}, …).
---@return string|nil key, CiterefEntry|nil entry
local function key_under_cursor()
  local info = parse.citation_under_cursor()
  if not info or (info.style == "latex" and not (info.cmd or ""):lower():find("cite", 1, true)) then
    return nil
  end
  return info.key, parse.find_entry(info.key)
end

-- ─────────────────────────────────────────────────────────────
-- 'tagfunc'
-- ─────────────────────────────────────────────────────────────

--- Tags for every .bib that defines `key`, nearest first: <C-]> takes the first, g] / :tselect
--- list them all, :tnext moves on.
---@param items table[]
---@param locations table<string, { path: string, lnum: integer }[]>
---@param key string
local function add_tags(items, locations, key)
  for _, loc in ipairs(locations[key] or {}) do
    items[#items + 1] = { name = key, filename = loc.path, cmd = tostring(loc.lnum), kind = "c" }
  end
end

function M.tagfunc(pattern, flags)
  local buf = vim.api.nvim_get_current_buf()
  local function fallback()
    if has_lsp(buf, "textDocument/definition") then
      return vim.lsp.tagfunc(pattern, flags)
    end
    return vim.NIL -- Vim's own tag search ('tags' files)
  end

  local items = {}
  if flags:find("c", 1, true) then -- <C-]>, CTRL-W ], …: the citation under the cursor
    local key, entry = key_under_cursor()
    if entry then
      add_tags(items, parse.entry_locations(), key)
    end
    return #items > 0 and items or fallback()
  end

  local locations = parse.entry_locations()
  local re = flags:find("r", 1, true) and vim.regex(pattern)
  local keys = vim.tbl_keys(locations)
  table.sort(keys)
  for _, key in ipairs(keys) do
    if (re and re:match_str(key)) or (not re and key == pattern) then
      add_tags(items, locations, key)
    end
  end
  if #items == 0 then
    return fallback()
  end
  return items
end

-- ─────────────────────────────────────────────────────────────
-- 'omnifunc'
-- ─────────────────────────────────────────────────────────────

--- 0-based column where the citation key being typed starts, or nil if the cursor is not in one.
---@param line string
---@param col integer  0-based cursor column (insert mode: between col-1 and col)
---@return integer|nil
function M.key_start(line, col)
  local before = line:sub(1, col)

  -- LaTeX: inside the braces of \cite{…}, \parencite[…]{…}, …
  local cite = require("citeref.latex_formats").enclosing_cite(line, col, true)
  if cite and col > cite.open_col then
    local s = before:find("[^,{%s]*$", cite.open_col + 2)
    return s - 1
  end

  -- MyST: {cite:p}`key1; key2`
  local myst = before:match("{cite:[pt]}`[^`]*$")
  if myst then
    local s = before:find("[^`;%s]*$")
    return s - 1
  end

  -- Pandoc: @key, not part of an e-mail address nor escaped
  local at = before:find("@[%w_:%.%-/]*$")
  if at then
    local prev = at > 1 and before:sub(at - 1, at - 1) or ""
    if not prev:match("[%w\\]") then
      return at -- the key starts after the "@"
    end
  end
end

---@param entries CiterefEntry[]
---@param base string
function M.complete_items(entries, base)
  local items = {}
  local b = base:lower()
  for _, e in ipairs(entries) do
    if e.key:lower():sub(1, #b) == b then
      local title = e.title
      if vim.fn.strchars(title) > 50 then
        title = vim.fn.strcharpart(title, 0, 49) .. "…"
      end
      items[#items + 1] = {
        word = e.key,
        menu = vim.trim((e.year ~= "" and e.year .. "  " or "") .. title),
        info = parse.entry_preview(e),
        icase = 1,
      }
    end
  end
  return items
end

--- Hand the call to whatever completed in this buffer before citeref.
local function omni_fallback(buf, findstart, base)
  local prev = vim.b[buf].citeref_prev_omnifunc or ""
  if prev ~= "" then
    local ok, res = pcall(function()
      if prev:sub(1, 6) == "v:lua." then
        return vim.fn.luaeval(prev:sub(7) .. "(_A[1], _A[2])", { findstart, base })
      end
      return vim.fn.call(prev, { findstart, base })
    end)
    if ok then
      return res
    end
  end
  -- Nothing before (or a Lua function value that cannot be called by name, as LSP sets)
  if has_lsp(buf, "textDocument/completion") then
    return vim.lsp.omnifunc(findstart, base)
  end
  return findstart == 1 and -3 or {}
end

local delegated = {}

function M.omnifunc(findstart, base)
  local buf = vim.api.nvim_get_current_buf()
  if findstart == 1 then
    local start = M.key_start(vim.api.nvim_get_current_line(), vim.api.nvim_win_get_cursor(0)[2])
    delegated[buf] = start == nil
    if start then
      return start
    end
    return omni_fallback(buf, findstart, base)
  end
  if delegated[buf] then
    return omni_fallback(buf, findstart, base)
  end
  return M.complete_items(parse.load_entries({ quiet = true }), base)
end

-- ─────────────────────────────────────────────────────────────
-- 'keywordprg' (K)
-- ─────────────────────────────────────────────────────────────

--- The key K / gK act on: the citation under the cursor; else `word` (what K passes, <cword>);
--- else the whole key-like token under the cursor (<cword> stops at "-").
---@param word? string
---@return string|nil key, CiterefEntry|nil entry
local function key_for_show(word)
  local key, entry = key_under_cursor()
  if entry then
    return key, entry
  end
  if word and word ~= "" then
    entry = parse.find_entry(word)
    if entry then
      return word, entry
    end
  end
  local line, col = vim.api.nvim_get_current_line(), vim.api.nvim_win_get_cursor(0)[2] + 1
  local pos = 1
  while true do
    local s, e = line:find("[%w_:%.%-/]+", pos)
    if not s or s > col then
      return nil
    end
    if e >= col then
      key = line:sub(s, e):gsub("[%.:]+$", "") -- (not a sentence's full stop)
      entry = parse.find_entry(key)
      return entry and key or nil, entry
    end
    pos = e + 1
  end
end

--- K: the entry of the citation under the cursor (or of the key `word`), without its abstract, in
--- a float that closes when the cursor moves, like LSP hover. Elsewhere, LSP hover or the old
--- 'keywordprg'. gK (M.entry) shows all of it.
---@param word? string
function M.show(word)
  local _, entry = key_for_show(word)
  if entry then
    local lines = parse.entry_preview_lines(entry, { abstract = false })
    local fbuf = vim.lsp.util.open_floating_preview(lines, "", {
      focus_id = "citeref",
      max_width = math.min(80, math.floor(vim.o.columns * 0.8)),
      wrap = true,
    })
    require("citeref.util").render_entry_preview(fbuf, entry, { abstract = false })
    return
  end

  local buf = vim.api.nvim_get_current_buf()
  if has_lsp(buf, "textDocument/hover") then
    return vim.lsp.buf.hover()
  end
  local prev = vim.b[buf].citeref_prev_keywordprg
  if prev == nil or prev == "" then
    prev = vim.go.keywordprg
  end
  word = word or vim.fn.expand("<cword>")
  if word == "" or prev == KEYWORDPRG then
    return
  end
  if prev:sub(1, 1) == ":" then
    vim.cmd(prev:sub(2) .. " " .. word)
  else
    vim.cmd("!" .. prev .. " " .. vim.fn.shellescape(word))
  end
end

-- ─────────────────────────────────────────────────────────────
-- gK: the whole entry, in a split
-- ─────────────────────────────────────────────────────────────

--- The one entry window's buffer (nil when none is open): gK reuses its window instead of
--- stacking splits.
local entry_buf = nil

--- gK: the entry of the citation under the cursor from the nearest .bib, every field, tidied by
--- parse.format_bib_entry (still BibTeX, with the bib syntax), in a split like fugitive's windows (and zotero.nvim's): across the whole width,
--- at the bottom or the top as 'splitbelow' says, the cursor in it. gq (or :q) closes it and goes
--- back. Its first line says where the entry comes from, as file:line (gF opens it there).
---@param word? string
function M.entry(word)
  local key = key_for_show(word)
  local loc = key and (parse.entry_locations()[key] or {})[1]
  local raw = loc and (require("citeref.bibwrite").read_bib_raw(loc.path) or {})[key]
  if not raw then
    vim.api.nvim_echo({ { "citeref: no .bib entry under the cursor", "WarningMsg" } }, false, {})
    return
  end
  local lines = { ("%% %s:%d"):format(vim.fn.fnamemodify(loc.path, ":~:."), loc.lnum) }
  local tidy, value_col = parse.format_bib_entry(raw)
  vim.list_extend(lines, tidy or vim.split(raw, "\n", { trimempty = true }))

  local set = require("citeref.util").set_win_option
  local prev_win = vim.api.nvim_get_current_win()
  local old = entry_buf and vim.api.nvim_buf_is_valid(entry_buf) and entry_buf or nil
  local win = old and vim.fn.win_findbuf(old)[1]
  if win then
    prev_win = vim.b[old].citeref_prev_win or prev_win
    vim.api.nvim_set_current_win(win)
  else
    vim.cmd((vim.o.splitbelow and "botright" or "topleft") .. " split")
    win = vim.api.nvim_get_current_win()
  end

  local buf = vim.api.nvim_create_buf(false, true)
  entry_buf = buf -- (before the swap: the old buffer's BufWipeout checks it)
  vim.api.nvim_win_set_buf(win, buf) -- the old entry (bufhidden=wipe) goes away
  pcall(vim.api.nvim_buf_set_name, buf, "citeref://" .. key)
  vim.bo[buf].bufhidden = "wipe"
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, lines)
  vim.bo[buf].modifiable = false
  vim.bo[buf].filetype = "bib"
  vim.b[buf].citeref_prev_win = prev_win

  -- :split copied the document window's options: plain reading ones here, and the user's own
  -- sign and number columns (as fugitive's windows have)
  set(win, "wrap", true)
  set(win, "linebreak", true)
  if value_col then -- a long value (the abstract) wraps under its first character, after the "{"
    set(win, "breakindent", true)
    set(win, "breakindentopt", "shift:" .. (value_col + 1 - 2))
  end
  set(win, "spell", false)
  set(win, "conceallevel", 0)
  for _, name in ipairs({ "signcolumn", "number", "relativenumber", "statuscolumn", "foldcolumn" }) do
    set(win, name, vim.api.nvim_get_option_value(name, { scope = "global" }))
  end
  local height = math.min(vim.api.nvim_win_text_height(win, {}).all + 1, 25)
  if vim.api.nvim_win_resize then -- (Neovim 0.13: nvim_win_set_height is deprecated)
    vim.api.nvim_win_resize(win, -1, height, {})
  else
    vim.api.nvim_win_set_height(win, height)
  end
  vim.api.nvim_win_set_cursor(win, { math.min(2, #lines), 0 })

  vim.keymap.set("n", "gq", "<Cmd>close<CR>", { buffer = buf, silent = true, nowait = true, desc = "citeref: close" })
  vim.api.nvim_create_autocmd("BufWipeout", {
    buffer = buf,
    once = true,
    callback = function()
      if entry_buf ~= buf then -- replaced by another entry: the cursor stays in the window
        return
      end
      entry_buf = nil
      vim.schedule(function()
        if vim.api.nvim_win_is_valid(prev_win) then
          vim.api.nvim_set_current_win(prev_win)
        end
      end)
    end,
  })
end

-- ─────────────────────────────────────────────────────────────
-- Attach
-- ─────────────────────────────────────────────────────────────

--- Set the hooks enabled in `native` on `buf`, remembering the values they replace.
---@param buf integer
function M.attach(buf)
  local cfg = require("citeref.config").get().native
  cfg = type(cfg) == "table" and cfg or {}
  local bo = vim.bo[buf]
  if cfg.tagfunc and bo.tagfunc ~= TAGFUNC then
    bo.tagfunc = TAGFUNC
  end
  if cfg.omnifunc and bo.omnifunc ~= OMNIFUNC then
    vim.b[buf].citeref_prev_omnifunc = bo.omnifunc
    bo.omnifunc = OMNIFUNC
  end
  if cfg.keywordprg and bo.keywordprg ~= KEYWORDPRG then
    vim.b[buf].citeref_prev_keywordprg = bo.keywordprg
    bo.keywordprg = KEYWORDPRG
  end
end

M.TAGFUNC, M.OMNIFUNC, M.KEYWORDPRG = TAGFUNC, OMNIFUNC, KEYWORDPRG

return M
