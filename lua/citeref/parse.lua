--- citeref.nvim – shared parsers (bib entries + R/Quarto chunks)
--- No side effects, no vim.notify – callers handle errors.

local M = {}

local function trim(s)
  return (s:gsub("^%s+", ""):gsub("%s+$", ""))
end

local function parse_myst_body(body)
  local prefix, suffix = "", ""

  if body:sub(1, 1) == "{" then
    local close = body:find("}", 2, true)
    if close then
      prefix = body:sub(2, close - 1)
      body = body:sub(close + 1)
    end
  end

  local core, maybe_suffix = body:match("^(.-)%{(.-)%}$")
  if core and maybe_suffix then
    body = core
    suffix = maybe_suffix
  end

  return prefix, body, suffix
end

-- ─────────────────────────────────────────────────────────────
-- Bib file resolution
-- ─────────────────────────────────────────────────────────────

--- Resolve the list of .bib files to use, merging configured paths with any
--- *.bib files found beside the current buffer and in the current working directory.
local warned_missing = {} -- configured .bib files that do not exist: warned about once each

---@param opts? { quiet?: boolean }  quiet: no warnings (for tagfunc, omnifunc, K)
---@return string[]
function M.resolve_bib_files(opts)
  local quiet = opts and opts.quiet
  local cfg = require("citeref.config").get()
  local seen = {}
  local files = {}

  local function add(path)
    local expanded = vim.fs.normalize(vim.fn.fnamemodify(vim.fn.expand(path), ":p"))
    if seen[expanded] then
      return
    end
    seen[expanded] = true
    if vim.fn.filereadable(expanded) == 1 then
      files[#files + 1] = expanded
    elseif not quiet and not warned_missing[expanded] then
      warned_missing[expanded] = true
      vim.notify("citeref: bib file not found: " .. expanded, vim.log.levels.WARN)
    end
  end

  if cfg.bib_files then
    local configured = type(cfg.bib_files) == "function" and cfg.bib_files() or cfg.bib_files
    for _, f in ipairs(configured) do
      add(f)
    end
  end

  local here = vim.api.nvim_buf_get_name(0)
  local dirs = { here ~= "" and vim.fn.fnamemodify(here, ":p:h") or nil, vim.fn.getcwd() }
  for _, dir in ipairs(dirs) do
    for _, f in ipairs(vim.fn.globpath(dir, "*.bib", false, true)) do
      add(f)
    end
  end

  if #files == 0 and not quiet then
    vim.notify(
      "citeref: no .bib files found.\n" .. "  Put a .bib file in the current directory, or set bib_files in setup().",
      vim.log.levels.WARN
    )
  end

  return files
end

-- ─────────────────────────────────────────────────────────────
-- .bib parser
-- ─────────────────────────────────────────────────────────────

---@class CiterefEntry
---@field key          string
---@field title        string
---@field author       string
---@field year         string
---@field journaltitle string
---@field abstract     string

---@param file_paths string|string[]
---@return CiterefEntry[]
function M.parse_bib(file_paths)
  if type(file_paths) == "string" then
    file_paths = { file_paths }
  end

  local all = {}

  for _, path in ipairs(file_paths) do
    local file = io.open(path, "r")
    if not file then
      vim.notify("citeref: cannot open " .. path, vim.log.levels.WARN)
    else
      local current = {}
      local in_entry = false
      local cur_field = nil
      -- whether the last field's value goes on past its line (braces still open, or a quote)
      local field_open, open_depth, open_quote = false, 0, false

      for line in file:lines() do
        local _, key = line:match("^%s*@(%w+)%s*{%s*([^,%s]+)")
        if key then
          if current.key then
            table.insert(all, current)
          end
          current = { key = key, title = "", author = "", year = "", journaltitle = "", abstract = "" }
          in_entry = true
          cur_field = nil
          field_open, open_depth, open_quote = false, 0, false
        elseif in_entry then
          local field, value = line:match('%s*(%w+)%s*=%s*[{"](.-)[}",]*$')
          local bare_field, bare_value = line:match("^%s*(%w+)%s*=%s*([%w%-/]+)%s*,?%s*$")
          if field and value then
            field = field:lower()
            value = value:gsub("[{}]", ""):gsub("^%s+", ""):gsub("%s+$", "")
            if field == "title" then
              current.title = value
              cur_field = "title"
            elseif field == "author" then
              current.author = value:gsub("%s+and%s+", "; ")
              cur_field = "author"
            elseif field == "year" then
              current.year = value
              cur_field = "year"
            elseif field == "date" and current.year == "" then
              current.year = value
              cur_field = "year"
            elseif field == "journaltitle" then
              current.journaltitle = value
              cur_field = "journaltitle"
            elseif field == "abstract" then
              current.abstract = value
              cur_field = "abstract"
            else
              cur_field = nil
            end
            -- A value that ends on this line ({…} balanced, or "…" closed): later lines are not
            -- part of it
            local rhs = line:match("=%s*(.*)$") or ""
            local depth = select(2, rhs:gsub("{", "")) - select(2, rhs:gsub("}", ""))
            open_quote = rhs:sub(1, 1) == '"' and not rhs:match('^".*"%s*,?%s*$')
            open_depth = depth
            field_open = open_quote or depth > 0
            if not field_open then
              cur_field = nil
            end
          elseif bare_field and not field_open then
            -- year = 2020, month = jan, volume = 3, …: no braces nor quotes
            bare_field = bare_field:lower()
            if bare_field == "year" or (bare_field == "date" and current.year == "") then
              current.year = bare_value
            end
            cur_field = nil
          else
            if cur_field and not line:match("^[^%s]+") then
              local cont = line:gsub("[{}]", ""):gsub("^%s+", ""):gsub("%s+$", "")
              if line:match('[}"]%s*,%s*$') then -- (the field's last line: not its comma)
                cont = cont:gsub("%s*,$", "")
              end
              if open_quote then -- (a "…" value's closing quote)
                cont = cont:gsub('"$', "")
              end
              if cur_field == "author" then
                cont = cont:gsub("%s+and%s+", "; ")
              end
              current[cur_field] = current[cur_field] .. " " .. cont
            end
            if field_open then
              open_depth = open_depth + select(2, line:gsub("{", "")) - select(2, line:gsub("}", ""))
              local closed
              if open_quote then
                closed = line:match('"%s*,?%s*$') ~= nil
              else
                closed = open_depth <= 0
              end
              if closed then
                field_open, open_quote = false, false
                cur_field = nil
              end
            end
          end

          if line:match("^%s*}%s*$") then
            in_entry = false
            cur_field = nil
          end
        end
      end

      if current.key then
        table.insert(all, current)
      end
      file:close()
    end
  end

  -- One space between words: abstracts (e.g. Zotero's exports) come with runs of spaces and the
  -- indentation of their continuation lines
  local TEXT_FIELDS = { "title", "author", "year", "journaltitle", "abstract" }
  for _, e in ipairs(all) do
    for _, f in ipairs(TEXT_FIELDS) do
      e[f] = vim.trim((e[f]:gsub("%s+", " ")))
    end
  end

  return all
end

--- Convenience: resolve + parse in one call.
--- Duplicate keys are dropped; configured bib_files come first, so the
--- global library wins over local copies (e.g. a file from write_bib()).
---@return CiterefEntry[]
local parsed = {} -- [path] = { stamp, entries }: each .bib parsed again only when it changes

local function entries_of(path)
  local st = vim.uv.fs_stat(path)
  local stamp = st and (st.size .. ":" .. st.mtime.sec .. ":" .. st.mtime.nsec) or ""
  local hit = parsed[path]
  if not hit or hit.stamp ~= stamp then
    hit = { stamp = stamp, entries = M.parse_bib(path) }
    parsed[path] = hit
  end
  return hit.entries
end

---@param opts? { quiet?: boolean }
function M.load_entries(opts)
  local files = M.resolve_bib_files(opts)
  if #files == 0 then
    return {}
  end
  local entries = {}
  local seen = {}
  for _, f in ipairs(files) do
    for _, e in ipairs(entries_of(f)) do
      if not seen[e.key] then
        seen[e.key] = true
        entries[#entries + 1] = e
      end
    end
  end
  if #entries == 0 and not (opts and opts.quiet) then
    vim.notify("citeref: bib files found but no entries could be parsed", vim.log.levels.WARN)
  end
  return entries
end

--- The entry for `key`, without warnings; nil when no .bib has it.
---@param key string
---@return CiterefEntry|nil
function M.find_entry(key)
  for _, e in ipairs(M.load_entries({ quiet = true })) do
    if e.key == key then
      return e
    end
  end
end

--- The .bib files nearest the current buffer first: its folder, then the cwd, then the rest
--- (bib_files).
---@return string[]
function M.bib_files_nearest_first()
  local here = vim.api.nvim_buf_get_name(0)
  local buf_dir = here ~= "" and vim.fs.normalize(vim.fn.fnamemodify(here, ":p:h")) or nil
  local cwd = vim.fs.normalize(vim.fn.getcwd())
  local ranked = {}
  for i, path in ipairs(M.resolve_bib_files({ quiet = true })) do
    local dir = vim.fs.dirname(path)
    local rank = dir == buf_dir and 1 or dir == cwd and 2 or 3
    ranked[#ranked + 1] = { path = path, rank = rank, i = i }
  end
  table.sort(ranked, function(a, b)
    if a.rank ~= b.rank then
      return a.rank < b.rank
    end
    return a.i < b.i
  end)
  return vim.tbl_map(function(r)
    return r.path
  end, ranked)
end

--- Every place each key is defined, nearest file first (see bib_files_nearest_first).
---@return table<string, { path: string, lnum: integer }[]>
local key_lines = {} -- [path] = { stamp, keys = { { key, lnum }, … } }: read again only when it changes

--- The entry keys of the .bib at `path` with their line numbers.
---@param path string
---@return { [1]: string, [2]: integer }[]
local function keys_of(path)
  local st = vim.uv.fs_stat(path)
  local stamp = st and (st.size .. ":" .. st.mtime.sec .. ":" .. st.mtime.nsec) or ""
  local hit = key_lines[path]
  if hit and hit.stamp == stamp then
    return hit.keys
  end
  local keys = {}
  local f = io.open(path, "r")
  if f then
    local lnum = 0
    for line in f:lines() do
      lnum = lnum + 1
      local key = line:match("^%s*@%w+%s*{%s*([^,%s]+)")
      if key then
        keys[#keys + 1] = { key, lnum }
      end
    end
    f:close()
  end
  key_lines[path] = { stamp = stamp, keys = keys }
  return keys
end

function M.entry_locations()
  local locations = {}
  for _, path in ipairs(M.bib_files_nearest_first()) do
    for _, kl in ipairs(keys_of(path)) do
      local key = kl[1]
      locations[key] = locations[key] or {}
      table.insert(locations[key], { path = path, lnum = kl[2] })
    end
  end
  return locations
end

-- ─────────────────────────────────────────────────────────────
-- A raw .bib entry, tidied (gK)
-- ─────────────────────────────────────────────────────────────

--- Split `s` at the commas that are outside braces and quotes.
---@param s string
---@return string[]
local function split_top_level(s)
  local parts, depth, in_quote, start = {}, 0, false, 1
  for i = 1, #s do
    local c = s:sub(i, i)
    if c == "{" then
      depth = depth + 1
    elseif c == "}" then
      depth = depth - 1
    elseif c == '"' and depth == 0 and s:sub(i - 1, i - 1) ~= "\\" then
      in_quote = not in_quote
    elseif c == "," and depth == 0 and not in_quote then
      parts[#parts + 1] = s:sub(start, i - 1)
      start = i + 1
    end
  end
  parts[#parts + 1] = s:sub(start)
  return parts
end

--- Whether `v` is one balanced {...} group from its first character to its last.
local function one_group(v)
  if v:sub(1, 1) ~= "{" or v:sub(-1) ~= "}" then
    return false
  end
  local depth = 0
  for i = 1, #v do
    local c = v:sub(i, i)
    depth = depth + (c == "{" and 1 or c == "}" and -1 or 0)
    if depth == 0 and i < #v then
      return false
    end
  end
  return true
end

--- The type, key and fields of a raw .bib entry, values with their whitespace collapsed.
--- A field's `bare` is true for values written without braces or quotes (numbers, @string macros,
--- concatenations with #): they are kept that way.
---@param raw string
---@return { type: string, key: string, fields: { name: string, value: string, bare: boolean }[] }|nil
function M.bib_fields(raw)
  local typ, key, rest = raw:match("^%s*@(%w+)%s*[{(]%s*([^,%s]+)%s*,(.*)$")
  if not typ then
    return nil
  end
  rest = rest:gsub("%s*[})]%s*$", "") -- (the entry's closing brace)
  local fields = {}
  for _, part in ipairs(split_top_level(rest)) do
    local name, value = part:match("^%s*([%w_%-%.:+]+)%s*=%s*(.-)%s*$")
    if name and value ~= "" then
      local bare = true
      if one_group(value) then
        value, bare = value:sub(2, -2), false
      elseif #value >= 2 and value:match('^".*"$') and not (" " .. value:sub(2, -2)):find('[^\\]"') then
        -- one quoted string (not "a" # "b", which stays bare)
        value, bare = value:sub(2, -2), false
      end
      fields[#fields + 1] = { name = name:lower(), value = vim.trim((value:gsub("%s+", " "))), bare = bare }
    end
  end
  return { type = typ:lower(), key = key, fields = fields }
end

--- The order fields are shown in: what the work is, who wrote it, when, where it appeared, how to
--- find it; anything else after those, in the order of the file; the abstract last.
local FIELD_ORDER = {
  "title", "subtitle", "titleaddon", "shorttitle", "author", "editor", "translator",
  "date", "year", "month", "origdate",
  "journaltitle", "journal", "shortjournal", "booktitle", "maintitle", "series", "eventtitle",
  "volume", "number", "issue", "pages", "eid", "pagetotal", "chapter", "edition",
  "publisher", "institution", "school", "organization", "location", "address",
  "doi", "isbn", "issn", "url", "urldate", "eprint", "eprinttype", "eprintclass",
}
local FIELD_RANK = {}
for i, f in ipairs(FIELD_ORDER) do
  FIELD_RANK[f] = i
end

--- A raw .bib entry as tidy BibTeX: fields in a reading order (FIELD_ORDER, the abstract last),
--- names padded so every "=" lines up, whitespace collapsed. Still valid BibTeX.
---@param raw string
---@return string[]|nil lines, integer|nil value_col  (0-based column where the values start)
function M.format_bib_entry(raw)
  local e = M.bib_fields(raw)
  if not e or #e.fields == 0 then
    return nil
  end
  local fields = {}
  for i, f in ipairs(e.fields) do
    local rank = FIELD_RANK[f.name] or (f.name == "abstract" and math.huge or #FIELD_ORDER + 1)
    fields[#fields + 1] = { f = f, rank = rank, i = i }
  end
  table.sort(fields, function(a, b)
    if a.rank ~= b.rank then
      return a.rank < b.rank
    end
    return a.i < b.i
  end)
  local width = 0
  for _, x in ipairs(fields) do
    width = math.max(width, #x.f.name)
  end
  local lines = { ("@%s{%s,"):format(e.type, e.key) }
  for i, x in ipairs(fields) do
    local f = x.f
    local value = f.bare and f.value or ("{" .. f.value .. "}")
    lines[#lines + 1] = ("  %s%s = %s%s"):format(f.name, (" "):rep(width - #f.name), value, i < #fields and "," or "")
  end
  lines[#lines + 1] = "}"
  return lines, 2 + width + 3
end

-- ─────────────────────────────────────────────────────────────
-- Entry display helpers (shared by all picker backends)
-- ─────────────────────────────────────────────────────────────

---@param entry CiterefEntry
---@return string
function M.entry_display(entry)
  local parts = { entry.key }
  if entry.title ~= "" then
    parts[#parts + 1] = entry.title
  end
  if entry.author ~= "" then
    parts[#parts + 1] = entry.author
  end
  return table.concat(parts, " │ ")
end

--- Width of the label column in the entry preview ("Abstract: " → 10).
M.PREVIEW_LABEL_WIDTH = 10

--- The entry preview as lines, plus the highlights to lay over them.
--- Each mark is { row (0-based), col_start, col_end (byte, exclusive), hl_group }.
---@param entry CiterefEntry
---@param opts? { abstract?: boolean }  abstract = false leaves it out (K's float)
---@return string[] lines, table[] marks
function M.entry_preview_lines(entry, opts)
  local lines, marks = {}, {}
  if entry.key and entry.key ~= "" then
    local head = "@" .. entry.key
    marks[#marks + 1] = { #lines, 0, #head, "CiterefPreviewKey" }
    lines[#lines + 1] = head
    lines[#lines + 1] = ""
  end
  local function add(label, val, hl)
    if val and val ~= "" then
      val = val:gsub("%s*\n%s*", " ") -- one buffer line per field
      local text = label .. string.rep(" ", M.PREVIEW_LABEL_WIDTH - #label)
      local row = #lines
      marks[#marks + 1] = { row, 0, #label, "CiterefPreviewLabel" }
      marks[#marks + 1] = { row, #text, #text + #val, hl }
      lines[#lines + 1] = text .. val
      lines[#lines + 1] = ""
    end
  end
  add("Title:", entry.title, "CiterefPreviewTitle")
  add("Author:", entry.author, "CiterefPreviewAuthor")
  add("Year:", entry.year, "CiterefPreviewYear")
  add("Journal:", entry.journaltitle, "CiterefPreviewJournal")
  if not (opts and opts.abstract == false) then
    add("Abstract:", entry.abstract, "CiterefPreviewAbstract")
  end
  if lines[#lines] == "" then
    lines[#lines] = nil
  end
  return lines, marks
end

---@param entry CiterefEntry
---@return string
function M.entry_preview(entry)
  local lines = M.entry_preview_lines(entry)
  return table.concat(lines, "\n")
end

--- Build the markdown citation string from a list of keys → "@key1; @key2".
--- For LaTeX citations, backends use format_latex() with a specific cite command.
---@param keys string[]
---@return string
function M.format_citation(keys)
  local parts = {}
  for _, k in ipairs(keys) do
    parts[#parts + 1] = "@" .. k
  end
  return table.concat(parts, "; ")
end

-- ─────────────────────────────────────────────────────────────
-- Crossref format helper
-- ─────────────────────────────────────────────────────────────

--- Whether a filetype writes LaTeX (citations as \\cite{}, references as \\ref{}): TeX, and the
--- Noweb files of R (rnoweb) and Julia (jnoweb).
---@param ft string
---@return boolean
function M.is_latex(ft)
  return ft == "tex" or ft == "latex" or ft == "plaintex" or ft == "rnoweb" or ft == "jnoweb"
end

--- Return the correct crossref insertion string for the current buffer's filetype.
--- Quarto uses native @label syntax; R Markdown uses \@ref(fig:label) / \@ref(tab:label);
--- LaTeX uses \ref{label} (label is echoed as-is, no prefix added).
---@param ref_type "fig"|"tab"
---@param label string
---@param bufnr? integer  defaults to current buffer
---@param source? string  "latex" for LaTeX \label sources (no ref_type prefix added in rmd)
---@return string
function M.format_crossref(ref_type, label, bufnr, source)
  local ft = vim.bo[bufnr or vim.api.nvim_get_current_buf()].filetype
  if ft == "quarto" then
    return "@" .. label
  end
  if M.is_latex(ft) then
    return string.format("\\ref{%s}", label)
  end
  if source == "latex" then
    return string.format("\\@ref(%s)", label)
  end
  -- R Markdown / markdown: if label already has a type prefix (e.g. fig:), use it directly
  if label:match("^[a-z]+:") then
    return string.format("\\@ref(%s)", label)
  end
  return string.format("\\@ref(%s:%s)", ref_type, label)
end

-- ─────────────────────────────────────────────────────────────
-- Citation-under-cursor detection
-- ─────────────────────────────────────────────────────────────

---@return table|nil
function M.citation_under_cursor()
  local line = vim.api.nvim_get_current_line()
  local col = vim.api.nvim_win_get_cursor(0)[2]

  -- Markdown @key
  local pos = 1
  while true do
    local s, e = line:find("@[%w_:%-]+", pos)
    if not s then
      break
    end
    if s > 1 and line:sub(s - 1, s - 1) == "\\" then
      pos = e + 1
    elseif col >= s - 1 and col <= e - 1 then
      return { key = line:sub(s + 1, e), start_col = s - 1, end_col = e - 1, style = "markdown" }
    end
    pos = e + 1
  end

  -- MyST {cite:p}`key` / {cite:t}`key`
  local mp = 1
  while true do
    local s, e, role, body = line:find("(%{cite:[pt]%})`([^`]*)`", mp)
    if not s then
      break
    end
    if col >= s - 1 and col <= e - 1 then
      local prefix_raw, core, suffix_raw = parse_myst_body(body)
      local prefix = trim(prefix_raw)
      local suffix = trim(suffix_raw)
      local all_keys = {}
      local key_at_cursor = nil
      local body_start = s + #role + 1
      local core_start = body_start
      if prefix_raw ~= "" then
        core_start = core_start + #prefix_raw + 2
      end

      local kp = 1
      while true do
        local ks, ke = core:find("[^;%s]+", kp)
        if not ks then
          break
        end
        local key = core:sub(ks, ke)
        all_keys[#all_keys + 1] = key
        local abs_s = core_start + ks - 1
        local abs_e = core_start + ke - 1
        if col >= abs_s - 1 and col <= abs_e - 1 then
          key_at_cursor = key
        end
        kp = ke + 1
      end
      if #all_keys > 0 then
        return {
          key = key_at_cursor or all_keys[1],
          start_col = s - 1,
          end_col = e - 1,
          style = "myst",
          cmd = role:sub(2, -2),
          prefix = prefix,
          suffix = suffix,
          all_keys = all_keys,
        }
      end
    end
    mp = e + 1
  end

  -- LaTeX \cmd{...}, also with optional arguments: \parencite[see][p. 5]{key}
  local sp = 1
  while true do
    local s, e, cmd = line:find("\\(%a+)", sp)
    if not s then
      break
    end
    sp = e + 1
    -- Skip whitespace and [...] arguments to the key list's "{"
    local p = e + 1
    while true do
      p = p + #line:match("^%s*", p)
      if line:sub(p, p) ~= "[" then
        break
      end
      local close = line:find("]", p, true)
      if not close then
        break
      end
      p = close + 1
    end
    local bo = line:sub(p, p) == "{" and p or nil
    local bc = bo and line:find("[{}]", bo + 1)
    if bc and line:sub(bc, bc) == "}" then
      local inside = line:sub(bo + 1, bc - 1)
      local isp = 1
      while true do
        local ks, ke = inside:find("[^,%s]+", isp)
        if not ks then
          break
        end
        local abs_s = bo + ks
        local abs_e = bo + ke
        if col >= abs_s - 1 and col <= abs_e - 1 then
          local all_keys = {}
          for k in inside:gmatch("[^,%s]+") do
            all_keys[#all_keys + 1] = k
          end
          return {
            key = inside:sub(ks, ke),
            start_col = abs_s - 1,
            end_col = abs_e - 1,
            style = "latex",
            cmd = cmd,
            all_keys = all_keys,
            cmd_start = s - 1,
            cmd_end = bc - 1,
            brace_open = bo - 1,
            brace_close = bc - 1,
          }
        end
        isp = ke + 1
      end
      sp = bc + 1
    end
  end

  return nil
end

-- ─────────────────────────────────────────────────────────────
-- Chunk parser
-- ─────────────────────────────────────────────────────────────

---@class CiterefChunk
---@field label      string
---@field display    string
---@field line       integer
---@field file       string
---@field is_current boolean
---@field header     string

local CHUNK_LANGS = { r = true, python = true, julia = true, ojs = true, observable = true }

--- Check if a line is a chunk fence opener for Rmd/Quarto (```{r ...}) or Rnw (<<...>>=).
--- Returns true if so, along with any inline label found on that line.
---@param line string
---@return boolean is_fence
---@return string inline_label  empty string if none on this line
local function is_chunk_fence(line)
  -- Rnw chunk: <<name>>=, <<label=name>>=, <<opt, label=name, ...>>=
  -- The first token before any comma is the chunk name (acts as label) if it
  -- contains no `=`. An explicit `label=name` option overrides this.
  local rnw_content = line:match("^%s*<<(.-)>>=%s*$")
  if rnw_content then
    rnw_content = rnw_content:gsub("^%s+", ""):gsub("%s+$", "")
    local explicit_label = rnw_content:match("label%s*=%s*([^,%s]+)")
    if explicit_label then
      return true, explicit_label
    end
    local first_token = rnw_content:match("^([^,]+)")
    if first_token and not first_token:find("=") then
      first_token = first_token:gsub("^%s+", ""):gsub("%s+$", "")
      return true, first_token
    end
    return true, ""
  end

  -- R Markdown / Quarto fence: ```{r ...} etc.
  local lang = line:match("^```{(%a+)")
  if not lang or not CHUNK_LANGS[lang:lower()] then
    return false, ""
  end
  -- R supports an optional inline label: ```{r label} or ```{r label, ...}
  -- All other languages (python, julia, …) use #| label: only.
  if lang:lower() == "r" then
    if line:match("^```{r%s*[,}]") then
      return true, ""
    end
    local label = line:match("^```{r%s+([^%s,}]+)")
    return true, label or ""
  end
  return true, ""
end

--- Scan lines after a fence opener for a `#| label: name` YAML option.
--- `all_lines` is a list; `start` is the 1-based index of the line *after* the fence.
---@param all_lines string[]
---@param start integer
---@return string  label (empty string if not found)
local function find_yaml_label(all_lines, start)
  for i = start, math.min(start + 20, #all_lines) do
    local l = all_lines[i]
    -- Stop at the closing fence or a non-option line (no leading #|)
    if l:match("^```") then
      break
    end
    local yaml_label = l:match("^#|%s*label:%s*([%w_%-%.]+)")
    if yaml_label then
      return yaml_label
    end
    -- A non-comment, non-blank line inside the chunk means no more YAML options
    if not l:match("^%s*$") and not l:match("^#|") then
      break
    end
  end
  return ""
end

---@param bufnr integer
---@return CiterefChunk[]
local function chunks_from_buf(bufnr)
  local chunks = {}
  local lines = vim.api.nvim_buf_get_lines(bufnr, 0, -1, false)
  local path = vim.api.nvim_buf_get_name(bufnr)
  local fname = vim.fn.fnamemodify(path, ":t")
  local unnamed_count = 0

  local i = 1
  while i <= #lines do
    local line = lines[i]
    local is_fence, inline_label = is_chunk_fence(line)
    if is_fence then
      local label = inline_label
      -- If no inline label, look for #| label: on subsequent lines
      if label == "" then
        label = find_yaml_label(lines, i + 1)
      end

      local display
      if label == "" then
        unnamed_count = unnamed_count + 1
        display = string.format("[unnamed #%d] line %d  (%s)", unnamed_count, i, fname)
      else
        display = string.format("%s  line %d  (%s)", label, i, fname)
      end
      chunks[#chunks + 1] = {
        label = label,
        display = display,
        line = i,
        file = path,
        is_current = true,
        header = line,
      }
    end
    i = i + 1
  end
  return chunks
end

---@param filepath string
---@return CiterefChunk[]
local function chunks_from_file(filepath)
  local chunks = {}
  local file = io.open(filepath, "r")
  if not file then
    return chunks
  end

  -- Read all lines so we can look ahead for #| label:
  local all_lines = {}
  for l in file:lines() do
    all_lines[#all_lines + 1] = l
  end
  file:close()

  local fname = vim.fn.fnamemodify(filepath, ":t")
  local unnamed_count = 0

  for i, line in ipairs(all_lines) do
    local is_fence, inline_label = is_chunk_fence(line)
    if is_fence then
      local label = inline_label
      if label == "" then
        label = find_yaml_label(all_lines, i + 1)
      end

      local display
      if label == "" then
        unnamed_count = unnamed_count + 1
        display = string.format("[unnamed #%d] line %d  (%s)", unnamed_count, i, fname)
      else
        display = string.format("%s  line %d  (%s)", label, i, fname)
      end
      chunks[#chunks + 1] = {
        label = label,
        display = display,
        line = i,
        file = filepath,
        is_current = false,
        header = line,
      }
    end
  end
  return chunks
end

--- Return all chunks from the current buffer + sibling rmd/qmd/rnw files.
---@return CiterefChunk[]
function M.load_chunks()
  local bufnr = vim.api.nvim_get_current_buf()
  local cur_file = vim.api.nvim_buf_get_name(bufnr)
  local cur_dir = vim.fn.fnamemodify(cur_file, ":h")

  local result = chunks_from_buf(bufnr)
  local rmd_files = vim.fn.globpath(cur_dir, "*.{rmd,Rmd,qmd,Qmd,rnw,Rnw}", false, true)
  for _, f in ipairs(rmd_files) do
    if f ~= cur_file then
      vim.list_extend(result, chunks_from_file(f))
    end
  end
  return result
end

-- ─────────────────────────────────────────────────────────────
-- LaTeX label parser
-- ─────────────────────────────────────────────────────────────

--- Map of LaTeX environments to crossref types.
local ENV_TYPE_MAP = {
  figure = "fig",
  ["figure*"] = "fig",
  table = "tab",
  ["table*"] = "tab",
}

--- Scan a list of lines for \label{...} inside figure/table environments.
--- Labels that are not inside a recognised environment are skipped.
--- The label is stored as-is (any fig:/tab: prefix is preserved).
---@param lines string[]
---@param filepath string
---@param is_current boolean
---@param type_filter? "fig"|"tab"  if set, only return labels of this type
---@return CiterefChunk[]
local function labels_from_lines(lines, filepath, is_current, type_filter)
  local labels = {}
  local fname = filepath ~= "" and vim.fn.fnamemodify(filepath, ":t") or "[No Name]"

  local env_stack = {}

  for i, line in ipairs(lines) do
    -- Strip full-line comments (lines starting with % after optional whitespace)
    if line:match("^%s*%%") then
      goto continue
    end

    -- Process \begin{env} and \end{env} in text order on this line
    local pos = 1
    while pos <= #line do
      local bs = line:find("\\begin{", pos)
      local es = line:find("\\end{", pos)
      if not bs and not es then
        break
      end
      if bs and (not es or bs < es) then
        local _, be, env = line:find("\\begin{(%*?%a+%*?)}", bs)
        if env then
          env_stack[#env_stack + 1] = env
          pos = be + 1
        else
          pos = bs + 1
        end
      else
        local _, ee, env = line:find("\\end{(%*?%a+%*?)}", es)
        if env then
          for j = #env_stack, 1, -1 do
            if env_stack[j] == env then
              table.remove(env_stack, j)
              break
            end
          end
          pos = ee + 1
        else
          pos = es + 1
        end
      end
    end

    -- Determine current type from environment stack (innermost match)
    local cur_type = nil
    for j = #env_stack, 1, -1 do
      local t = ENV_TYPE_MAP[env_stack[j]]
      if t then
        cur_type = t
        break
      end
    end

    -- Find \label{...} on this line
    for raw_label in line:gmatch("\\label{([^}]+)}") do
      if cur_type and (type_filter == nil or cur_type == type_filter) then
        labels[#labels + 1] = {
          label = raw_label,
          display = string.format("%s  line %d  (%s)", raw_label, i, fname),
          line = i,
          file = filepath,
          is_current = is_current,
          header = line,
          source = "latex",
        }
      end
    end

    ::continue::
  end

  return labels
end

---@param filepath string
---@param type_filter? "fig"|"tab"
---@return CiterefChunk[]
local function labels_from_file(filepath, type_filter)
  local file = io.open(filepath, "r")
  if not file then
    return {}
  end
  local all_lines = {}
  for l in file:lines() do
    all_lines[#all_lines + 1] = l
  end
  file:close()
  return labels_from_lines(all_lines, filepath, false, type_filter)
end

--- Return all cross-reference targets (code chunks + LaTeX labels) for the
--- current buffer and sibling files, optionally filtered by type.
--- For tex/latex buffers only LaTeX labels are scanned; for other filetypes
--- code chunks are included as well (existing behaviour).
---@param ref_type? "fig"|"tab"  if set, only return labels of this type
---@return CiterefChunk[]
function M.load_labels(ref_type)
  local bufnr = vim.api.nvim_get_current_buf()
  local cur_file = vim.api.nvim_buf_get_name(bufnr)
  local cur_dir = vim.fn.fnamemodify(cur_file, ":h")
  local ft = vim.bo[bufnr].filetype
  local is_tex = ft == "tex" or ft == "latex"

  local result = {}

  if is_tex then
    -- LaTeX buffers: only scan for LaTeX labels, no code chunks
    local lines = vim.api.nvim_buf_get_lines(bufnr, 0, -1, false)
    vim.list_extend(result, labels_from_lines(lines, cur_file, true, ref_type))

    local tex_files = vim.fn.globpath(cur_dir, "*.{tex,TEX}", false, true)
    for _, f in ipairs(tex_files) do
      if f ~= cur_file then
        vim.list_extend(result, labels_from_file(f, ref_type))
      end
    end
  else
    -- R Markdown / Quarto / Markdown / Rnoweb: code chunks + LaTeX labels
    -- For rnoweb with tex_only, skip code chunks and only show LaTeX \label{}
    local cfg = require("citeref.config").get()
    local skip_chunks = (ft == "rnoweb" or ft == "jnoweb") and cfg.picker.rnoweb_labels == "tex_only"

    if not skip_chunks then
      result = M.load_chunks()
    end

    local lines = vim.api.nvim_buf_get_lines(bufnr, 0, -1, false)
    vim.list_extend(result, labels_from_lines(lines, cur_file, true, ref_type))

    local rmd_files = vim.fn.globpath(cur_dir, "*.{rmd,Rmd,qmd,Qmd,rnw,Rnw,jnw,Jnw}", false, true)
    for _, f in ipairs(rmd_files) do
      if f ~= cur_file then
        vim.list_extend(result, labels_from_file(f, ref_type))
      end
    end
  end

  return result
end

return M
