-- tests/parse_spec.lua
-- Tests for lua/citeref/parse.lua

local assert = require("luassert")
local parse = require("citeref.parse")

local FIXTURES = "tests/fixtures/"

-- ─────────────────────────────────────────────────────────────
-- parse_bib
-- ─────────────────────────────────────────────────────────────

describe("parse_bib", function()
  local entries

  before_each(function()
    entries = parse.parse_bib(FIXTURES .. "sample.bib")
  end)

  it("returns the correct number of entries", function()
    assert.equals(5, #entries)
  end)

  it("parses the citation key", function()
    assert.equals("smith2020", entries[1].key)
    assert.equals("jones2019", entries[2].key)
    assert.equals("wang2021", entries[3].key)
  end)

  it("parses the title field", function()
    assert.equals("A Great Paper About Things", entries[1].title)
    assert.equals("The Big Book", entries[2].title)
  end)

  it("converts 'and' separators in author to semicolons", function()
    -- "Smith, John and Doe, Jane and Brown, Alice" → "Smith, John; Doe, Jane; Brown, Alice"
    assert.equals("Smith, John; Doe, Jane; Brown, Alice", entries[1].author)
  end)

  it("parses single author without mangling", function()
    assert.equals("Jones, Bob", entries[2].author)
  end)

  it("parses the year field", function()
    assert.equals("2020", entries[1].year)
    assert.equals("2019", entries[2].year)
  end)

  it("falls back to the date field when year is absent", function()
    -- wang2021 has date = {2021-06-15}, no year
    assert.equals("2021-06-15", entries[3].year)
  end)

  it("parses journaltitle", function()
    assert.equals("Journal of Great Things", entries[1].journaltitle)
  end)

  it("stores empty string for missing optional fields", function()
    -- jones2019 has no journaltitle
    assert.equals("", entries[2].journaltitle)
    -- noauthor has no author
    assert.equals("", entries[4].author)
  end)

  it("parses abstract (may span multiple lines in the bib source)", function()
    -- Value parser captures up to the end of the first line;
    -- continuation is then appended. Just verify we got something.
    assert.is_true(entries[1].abstract ~= "")
    assert.matches("great things", entries[1].abstract)
  end)

  it("handles entries with only a title and key (minimal)", function()
    local minimal = entries[5]
    assert.equals("minimal", minimal.key)
    assert.equals("Minimal Entry", minimal.title)
    assert.equals("", minimal.author)
    assert.equals("", minimal.year)
  end)

  it("accepts a single path string (not a table)", function()
    local result = parse.parse_bib(FIXTURES .. "sample.bib")
    assert.is_true(#result > 0)
  end)

  it("returns an empty table for a nonexistent file (with a warning)", function()
    local result = parse.parse_bib("/nonexistent/path/to/file.bib")
    assert.equals(0, #result)
  end)
end)

-- ─────────────────────────────────────────────────────────────
-- entry_display
-- ─────────────────────────────────────────────────────────────

describe("entry_display", function()
  it("joins key, title, and author with │", function()
    local e = {
      key = "smith2020",
      title = "Great Paper",
      author = "Smith, John",
      year = "",
      journaltitle = "",
      abstract = "",
    }
    local d = parse.entry_display(e)
    assert.equals("smith2020 │ Great Paper │ Smith, John", d)
  end)

  it("omits title when empty", function()
    local e = { key = "k", title = "", author = "A", year = "", journaltitle = "", abstract = "" }
    local d = parse.entry_display(e)
    assert.equals("k │ A", d)
  end)

  it("omits author when empty", function()
    local e = { key = "k", title = "T", author = "", year = "", journaltitle = "", abstract = "" }
    local d = parse.entry_display(e)
    assert.equals("k │ T", d)
  end)

  it("returns just the key when title and author are both empty", function()
    local e = { key = "k", title = "", author = "", year = "", journaltitle = "", abstract = "" }
    local d = parse.entry_display(e)
    assert.equals("k", d)
  end)
end)

-- ─────────────────────────────────────────────────────────────
-- entry_preview
-- ─────────────────────────────────────────────────────────────

describe("entry_preview", function()
  it("includes non-empty fields in the preview string", function()
    local e = {
      key = "k",
      title = "My Title",
      author = "Me",
      year = "2022",
      journaltitle = "JoX",
      abstract = "Short abstract.",
    }
    local preview = parse.entry_preview(e)
    assert.matches("My Title", preview)
    assert.matches("Me", preview)
    assert.matches("2022", preview)
    assert.matches("JoX", preview)
    assert.matches("Short abstract.", preview)
  end)

  it("omits sections whose value is empty", function()
    local e = { key = "k", title = "T", author = "", year = "", journaltitle = "", abstract = "" }
    local preview = parse.entry_preview(e)
    assert.matches("Title:", preview)
    assert.is_false(preview:find("Author:") ~= nil)
  end)

  it("starts with the key as a header", function()
    local e = { key = "smith2020", title = "T", author = "", year = "", journaltitle = "", abstract = "" }
    local lines = parse.entry_preview_lines(e)
    assert.are.equal("@smith2020", lines[1])
  end)

  it("marks label and value columns with their highlight groups", function()
    local e = { key = "k", title = "My Title", author = "", year = "2022", journaltitle = "", abstract = "" }
    local lines, marks = parse.entry_preview_lines(e)
    local by_group = {}
    for _, m in ipairs(marks) do
      by_group[m[4]] = by_group[m[4]] or {}
      table.insert(by_group[m[4]], m)
    end
    assert.are.same({ 0, 0, 2, "CiterefPreviewKey" }, by_group.CiterefPreviewKey[1])
    local t = by_group.CiterefPreviewTitle[1]
    assert.are.equal("My Title", lines[t[1] + 1]:sub(t[2] + 1, t[3]))
    local y = by_group.CiterefPreviewYear[1]
    assert.are.equal("2022", lines[y[1] + 1]:sub(y[2] + 1, y[3]))
    assert.are.equal(2, #by_group.CiterefPreviewLabel)
    assert.is_nil(by_group.CiterefPreviewAuthor)
  end)

  it("renders into a buffer with extmark highlights", function()
    local util = require("citeref.util")
    local buf = vim.api.nvim_create_buf(false, true)
    util.render_entry_preview(buf, { key = "k", title = "T", author = "A", year = "", journaltitle = "", abstract = "" })
    local lines = vim.api.nvim_buf_get_lines(buf, 0, -1, false)
    assert.are.equal("@k", lines[1])
    local ns = vim.api.nvim_get_namespaces().citeref_preview
    local ext = vim.api.nvim_buf_get_extmarks(buf, ns, 0, -1, { details = true })
    assert.are.equal(5, #ext) -- key + 2 × (label, value)
    vim.api.nvim_buf_delete(buf, { force = true })
  end)
end)

-- ─────────────────────────────────────────────────────────────
-- format_citation
-- ─────────────────────────────────────────────────────────────

describe("format_citation", function()
  it("formats a single key as @key", function()
    assert.equals("@smith2020", parse.format_citation({ "smith2020" }))
  end)

  it("joins multiple keys with '; '", function()
    assert.equals("@a; @b; @c", parse.format_citation({ "a", "b", "c" }))
  end)
end)

-- ─────────────────────────────────────────────────────────────
-- format_crossref
-- ─────────────────────────────────────────────────────────────

describe("format_crossref", function()
  local qmd_buf, rmd_buf, md_buf, tex_buf, latex_buf, rnoweb_buf

  before_each(function()
    qmd_buf = vim.api.nvim_create_buf(false, true)
    rmd_buf = vim.api.nvim_create_buf(false, true)
    md_buf = vim.api.nvim_create_buf(false, true)
    tex_buf = vim.api.nvim_create_buf(false, true)
    latex_buf = vim.api.nvim_create_buf(false, true)
    rnoweb_buf = vim.api.nvim_create_buf(false, true)
    vim.bo[qmd_buf].filetype = "quarto"
    vim.bo[rmd_buf].filetype = "rmd"
    vim.bo[md_buf].filetype = "markdown"
    vim.bo[tex_buf].filetype = "tex"
    vim.bo[latex_buf].filetype = "latex"
    vim.bo[rnoweb_buf].filetype = "rnoweb"
  end)

  after_each(function()
    vim.api.nvim_buf_delete(qmd_buf, { force = true })
    vim.api.nvim_buf_delete(rmd_buf, { force = true })
    vim.api.nvim_buf_delete(md_buf, { force = true })
    vim.api.nvim_buf_delete(tex_buf, { force = true })
    vim.api.nvim_buf_delete(latex_buf, { force = true })
    vim.api.nvim_buf_delete(rnoweb_buf, { force = true })
  end)

  it("returns @label for quarto buffers (fig)", function()
    assert.equals("@myfig", parse.format_crossref("fig", "myfig", qmd_buf))
  end)

  it("returns @label for quarto buffers (tab)", function()
    assert.equals("@mytab", parse.format_crossref("tab", "mytab", qmd_buf))
  end)

  it("returns \\ref{label} for tex buffers", function()
    assert.equals("\\ref{myfig}", parse.format_crossref("fig", "myfig", tex_buf))
  end)

  it("returns \\ref{label} for latex buffers", function()
    assert.equals("\\ref{mytab}", parse.format_crossref("tab", "mytab", latex_buf))
  end)

  it("returns \\@ref(fig:label) for rmd buffers", function()
    assert.equals("\\@ref(fig:myfig)", parse.format_crossref("fig", "myfig", rmd_buf))
  end)

  it("returns \\@ref(tab:label) for rmd buffers", function()
    assert.equals("\\@ref(tab:mytab)", parse.format_crossref("tab", "mytab", rmd_buf))
  end)

  it("returns \\@ref() syntax for plain markdown buffers", function()
    assert.equals("\\@ref(fig:myfig)", parse.format_crossref("fig", "myfig", md_buf))
  end)

  it("preserves existing type prefix in \\@ref for rmd buffers", function()
    assert.equals("\\@ref(fig:myfig)", parse.format_crossref("fig", "fig:myfig", rmd_buf))
  end)

  it("uses bare \\@ref(label) for rmd when source is 'latex' (no prefix)", function()
    assert.equals("\\@ref(myfig)", parse.format_crossref("fig", "myfig", rmd_buf, "latex"))
  end)

  it("uses \\@ref(fig:label) for rmd when source is 'latex' with existing prefix", function()
    assert.equals("\\@ref(fig:myfig)", parse.format_crossref("fig", "fig:myfig", rmd_buf, "latex"))
  end)

  it("returns \\ref{label} for rnoweb buffers", function()
    assert.equals("\\ref{myfig}", parse.format_crossref("fig", "myfig", rnoweb_buf))
  end)
end)

-- ─────────────────────────────────────────────────────────────
-- citation_under_cursor
-- ─────────────────────────────────────────────────────────────

describe("citation_under_cursor", function()
  local buf

  before_each(function()
    buf = vim.api.nvim_create_buf(false, true)
    vim.api.nvim_set_current_buf(buf)
  end)

  after_each(function()
    vim.api.nvim_buf_delete(buf, { force = true })
  end)

  local function set_cursor_on(line_text, col)
    vim.api.nvim_buf_set_lines(buf, 0, -1, false, { line_text })
    vim.api.nvim_win_set_cursor(0, { 1, col })
  end

  local function set_cursor_on_needle(line_text, needle)
    local s = line_text:find(needle, 1, true)
    assert.is_not_nil(s)
    vim.api.nvim_buf_set_lines(buf, 0, -1, false, { line_text })
    vim.api.nvim_win_set_cursor(0, { 1, s - 1 })
  end

  it("detects a markdown @key citation when cursor is on the key", function()
    set_cursor_on("See @smith2020 for details.", 5)
    local info = parse.citation_under_cursor()
    assert.is_not_nil(info)
    assert.equals("smith2020", info.key)
    assert.equals("markdown", info.style)
  end)

  it("detects a markdown citation when cursor is on the @ symbol", function()
    set_cursor_on("See @smith2020.", 4)
    local info = parse.citation_under_cursor()
    assert.is_not_nil(info)
    assert.equals("smith2020", info.key)
  end)

  it("detects a MyST citation when cursor is on the key", function()
    set_cursor_on("See {cite:p}`smith2020`.", 14)
    local info = parse.citation_under_cursor()
    assert.is_not_nil(info)
    assert.equals("smith2020", info.key)
    assert.equals("myst", info.style)
    assert.equals("cite:p", info.cmd)
  end)

  it("detects MyST prefix and suffix wrappers", function()
    set_cursor_on("See {cite:t}`{see}smith2020{fig 1}`.", 20)
    local info = parse.citation_under_cursor()
    assert.is_not_nil(info)
    assert.equals("see", info.prefix)
    assert.equals("fig 1", info.suffix)
    assert.equals("cite:t", info.cmd)
  end)

  it("detects the exact MyST key under the cursor in multi-key citations", function()
    set_cursor_on_needle("See {cite:p}`abreu2020; ackerly2006`.", "ackerly2006")
    local info = parse.citation_under_cursor()
    assert.is_not_nil(info)
    assert.equals("ackerly2006", info.key)
    assert.same({ "abreu2020", "ackerly2006" }, info.all_keys)
  end)

  it("returns nil when cursor is not on any citation", function()
    set_cursor_on("No citation here.", 0)
    local info = parse.citation_under_cursor()
    assert.is_nil(info)
  end)

  it("detects a LaTeX \\cite{key} citation", function()
    set_cursor_on("As shown in \\cite{smith2020}.", 19)
    local info = parse.citation_under_cursor()
    assert.is_not_nil(info)
    assert.equals("smith2020", info.key)
    assert.equals("latex", info.style)
    assert.equals("cite", info.cmd)
  end)

  it("detects a LaTeX \\citep{key} variant", function()
    set_cursor_on("\\citep{jones2019}", 8)
    local info = parse.citation_under_cursor()
    assert.is_not_nil(info)
    assert.equals("jones2019", info.key)
    assert.equals("citep", info.cmd)
  end)

  it("does not match \\@ crossref syntax as a citation", function()
    -- \\@ref(fig:label) should NOT be detected as a citation key
    set_cursor_on("See \\@ref(fig:myplot).", 6)
    local info = parse.citation_under_cursor()
    assert.is_nil(info)
  end)
end)

-- ─────────────────────────────────────────────────────────────
-- chunk parsing (via load_chunks / chunks_from_file internals)
-- ─────────────────────────────────────────────────────────────

describe("chunk parsing from rmd file", function()
  local chunks

  before_each(function()
    local path = FIXTURES .. "sample.rmd"
    local buf = vim.api.nvim_create_buf(false, true)
    local lines = vim.fn.readfile(path)
    vim.api.nvim_buf_set_lines(buf, 0, -1, false, lines)
    vim.api.nvim_buf_set_name(buf, path)

    local save_ei = vim.o.eventignore
    vim.o.eventignore = "all"
    vim.bo[buf].filetype = "rmd"
    vim.api.nvim_set_current_buf(buf)
    vim.o.eventignore = save_ei

    local all = require("citeref.parse").load_chunks()
    chunks = {}
    for _, c in ipairs(all) do
      if c.is_current then
        chunks[#chunks + 1] = c
      end
    end
  end)

  after_each(function()
    local buf = vim.fn.bufnr(vim.fn.fnamemodify("tests/fixtures/sample.rmd", ":p"))
    if buf ~= -1 then
      vim.api.nvim_buf_delete(buf, { force = true })
    end
  end)

  it("finds the correct total number of chunks", function()
    -- setup, myplot, mytable, unnamed, second-figure = 5 chunks
    assert.equals(5, #chunks)
  end)

  it("parses inline chunk labels correctly", function()
    local labels = {}
    for _, c in ipairs(chunks) do
      labels[#labels + 1] = c.label
    end
    assert.truthy(vim.tbl_contains(labels, "setup"))
    assert.truthy(vim.tbl_contains(labels, "myplot"))
    assert.truthy(vim.tbl_contains(labels, "mytable"))
    assert.truthy(vim.tbl_contains(labels, "second-figure"))
  end)

  it("marks unnamed chunks with an empty label", function()
    local unnamed = vim.tbl_filter(function(c)
      return c.label == ""
    end, chunks)
    assert.equals(1, #unnamed)
  end)

  it("stores the correct file path", function()
    assert.matches("sample%.rmd", chunks[1].file)
  end)

  it("stores a positive line number", function()
    for _, c in ipairs(chunks) do
      assert.is_true(c.line > 0)
    end
  end)
end)

describe("chunk parsing from qmd file (YAML labels)", function()
  local chunks

  before_each(function()
    local path = FIXTURES .. "sample.qmd"
    local buf = vim.api.nvim_create_buf(false, true)
    local lines = vim.fn.readfile(path)
    vim.api.nvim_buf_set_lines(buf, 0, -1, false, lines)
    vim.api.nvim_buf_set_name(buf, path)

    local save_ei = vim.o.eventignore
    vim.o.eventignore = "all"
    vim.bo[buf].filetype = "quarto"
    vim.api.nvim_set_current_buf(buf)
    vim.o.eventignore = save_ei

    local all = require("citeref.parse").load_chunks()
    chunks = {}
    for _, c in ipairs(all) do
      if c.is_current then
        chunks[#chunks + 1] = c
      end
    end
  end)

  after_each(function()
    local buf = vim.fn.bufnr(vim.fn.fnamemodify("tests/fixtures/sample.qmd", ":p"))
    if buf ~= -1 then
      vim.api.nvim_buf_delete(buf, { force = true })
    end
  end)

  it("finds all chunks in the qmd file", function()
    -- fig-scatter, tbl-summary, unnamed, fig-hist = 4
    assert.equals(4, #chunks)
  end)

  it("reads YAML #| label: labels", function()
    local labels = {}
    for _, c in ipairs(chunks) do
      labels[#labels + 1] = c.label
    end
    assert.truthy(vim.tbl_contains(labels, "fig-scatter"))
    assert.truthy(vim.tbl_contains(labels, "tbl-summary"))
    assert.truthy(vim.tbl_contains(labels, "fig-hist"))
  end)

  it("marks the unlabelled chunk as unnamed", function()
    local unnamed = vim.tbl_filter(function(c)
      return c.label == ""
    end, chunks)
    assert.equals(1, #unnamed)
  end)
end)

-- ─────────────────────────────────────────────────────────────
-- load_labels (LaTeX labels)
-- ─────────────────────────────────────────────────────────────

describe("load_labels with tex/latex buffers", function()
  local tmpdir

  before_each(function()
    -- Create a temp directory so sibling file scanning doesn't pick up fixtures
    tmpdir = vim.fn.tempname()
    os.execute("mkdir -p " .. tmpdir)
  end)

  after_each(function()
    os.execute("rm -rf " .. tmpdir)
  end)

  it("finds labels inside figure environments", function()
    local buf = vim.api.nvim_create_buf(false, true)
    local path = tmpdir .. "/test.tex"
    vim.api.nvim_buf_set_name(buf, path)
    vim.bo[buf].filetype = "tex"
    vim.api.nvim_buf_set_lines(buf, 0, -1, false, {
      "\\begin{figure}",
      "\\label{myfig}",
      "\\end{figure}",
    })
    local save_ei = vim.o.eventignore
    vim.o.eventignore = "all"
    vim.api.nvim_set_current_buf(buf)
    vim.o.eventignore = save_ei

    local labels = parse.load_labels("fig")
    assert.equals(1, #labels)
    assert.equals("myfig", labels[1].label)
    assert.matches("test%.tex", labels[1].file)
  end)

  it("finds labels inside table environments", function()
    local buf = vim.api.nvim_create_buf(false, true)
    local path = tmpdir .. "/test.tex"
    vim.api.nvim_buf_set_name(buf, path)
    vim.bo[buf].filetype = "tex"
    vim.api.nvim_buf_set_lines(buf, 0, -1, false, {
      "\\begin{table}",
      "\\label{mytab}",
      "\\end{table}",
    })
    local save_ei = vim.o.eventignore
    vim.o.eventignore = "all"
    vim.api.nvim_set_current_buf(buf)
    vim.o.eventignore = save_ei

    local labels = parse.load_labels("tab")
    assert.equals(1, #labels)
    assert.equals("mytab", labels[1].label)
  end)

  it("finds labels inside starred environments (figure*)", function()
    local buf = vim.api.nvim_create_buf(false, true)
    local path = tmpdir .. "/test.tex"
    vim.api.nvim_buf_set_name(buf, path)
    vim.bo[buf].filetype = "tex"
    vim.api.nvim_buf_set_lines(buf, 0, -1, false, {
      "\\begin{figure*}",
      "\\label{widefig}",
      "\\end{figure*}",
    })
    local save_ei = vim.o.eventignore
    vim.o.eventignore = "all"
    vim.api.nvim_set_current_buf(buf)
    vim.o.eventignore = save_ei

    local labels = parse.load_labels("fig")
    assert.equals(1, #labels)
    assert.equals("widefig", labels[1].label)
  end)

  it("finds labels inside starred environments (table*)", function()
    local buf = vim.api.nvim_create_buf(false, true)
    local path = tmpdir .. "/test.tex"
    vim.api.nvim_buf_set_name(buf, path)
    vim.bo[buf].filetype = "latex"
    vim.api.nvim_buf_set_lines(buf, 0, -1, false, {
      "\\begin{table*}",
      "\\label{widetab}",
      "\\end{table*}",
    })
    local save_ei = vim.o.eventignore
    vim.o.eventignore = "all"
    vim.api.nvim_set_current_buf(buf)
    vim.o.eventignore = save_ei

    local labels = parse.load_labels("tab")
    assert.equals(1, #labels)
    assert.equals("widetab", labels[1].label)
  end)

  it("skips labels outside figure/table environments", function()
    local buf = vim.api.nvim_create_buf(false, true)
    local path = tmpdir .. "/test.tex"
    vim.api.nvim_buf_set_name(buf, path)
    vim.bo[buf].filetype = "tex"
    vim.api.nvim_buf_set_lines(buf, 0, -1, false, {
      "\\label{section-intro}",
      "\\begin{figure}",
      "\\label{myfig}",
      "\\end{figure}",
      "\\label{another-section}",
    })
    local save_ei = vim.o.eventignore
    vim.o.eventignore = "all"
    vim.api.nvim_set_current_buf(buf)
    vim.o.eventignore = save_ei

    local labels = parse.load_labels("fig")
    assert.equals(1, #labels)
    assert.equals("myfig", labels[1].label)
  end)

  it("preserves fig: prefix from labels inside figure environments", function()
    local buf = vim.api.nvim_create_buf(false, true)
    local path = tmpdir .. "/test.tex"
    vim.api.nvim_buf_set_name(buf, path)
    vim.bo[buf].filetype = "tex"
    vim.api.nvim_buf_set_lines(buf, 0, -1, false, {
      "\\begin{figure}",
      "\\label{fig:prefixed}",
      "\\end{figure}",
    })
    local save_ei = vim.o.eventignore
    vim.o.eventignore = "all"
    vim.api.nvim_set_current_buf(buf)
    vim.o.eventignore = save_ei

    local labels = parse.load_labels("fig")
    assert.equals(1, #labels)
    assert.equals("fig:prefixed", labels[1].label)
  end)

  it("preserves tab: prefix from labels inside table environments", function()
    local buf = vim.api.nvim_create_buf(false, true)
    local path = tmpdir .. "/test.tex"
    vim.api.nvim_buf_set_name(buf, path)
    vim.bo[buf].filetype = "tex"
    vim.api.nvim_buf_set_lines(buf, 0, -1, false, {
      "\\begin{table}",
      "\\label{tab:prefixed}",
      "\\end{table}",
    })
    local save_ei = vim.o.eventignore
    vim.o.eventignore = "all"
    vim.api.nvim_set_current_buf(buf)
    vim.o.eventignore = save_ei

    local labels = parse.load_labels("tab")
    assert.equals(1, #labels)
    assert.equals("tab:prefixed", labels[1].label)
  end)

  it("respects type filter: fig labels do not appear in tab picker", function()
    local buf = vim.api.nvim_create_buf(false, true)
    local path = tmpdir .. "/test.tex"
    vim.api.nvim_buf_set_name(buf, path)
    vim.bo[buf].filetype = "tex"
    vim.api.nvim_buf_set_lines(buf, 0, -1, false, {
      "\\begin{figure}",
      "\\label{myfig}",
      "\\end{figure}",
      "\\begin{table}",
      "\\label{mytab}",
      "\\end{table}",
    })
    local save_ei = vim.o.eventignore
    vim.o.eventignore = "all"
    vim.api.nvim_set_current_buf(buf)
    vim.o.eventignore = save_ei

    local fig_labels = parse.load_labels("fig")
    assert.equals(1, #fig_labels)
    assert.equals("myfig", fig_labels[1].label)

    local tab_labels = parse.load_labels("tab")
    assert.equals(1, #tab_labels)
    assert.equals("mytab", tab_labels[1].label)
  end)

  it("finds labels inside nested environments", function()
    local buf = vim.api.nvim_create_buf(false, true)
    local path = tmpdir .. "/test.tex"
    vim.api.nvim_buf_set_name(buf, path)
    vim.bo[buf].filetype = "tex"
    vim.api.nvim_buf_set_lines(buf, 0, -1, false, {
      "\\begin{figure}",
      "  \\begin{center}",
      "    \\includegraphics{img.png}",
      "    \\label{nestedfig}",
      "  \\end{center}",
      "\\end{figure}",
    })
    local save_ei = vim.o.eventignore
    vim.o.eventignore = "all"
    vim.api.nvim_set_current_buf(buf)
    vim.o.eventignore = save_ei

    local labels = parse.load_labels("fig")
    assert.equals(1, #labels)
    assert.equals("nestedfig", labels[1].label)
  end)

  it("skips commented lines with \\begin{figure}", function()
    local buf = vim.api.nvim_create_buf(false, true)
    local path = tmpdir .. "/test.tex"
    vim.api.nvim_buf_set_name(buf, path)
    vim.bo[buf].filetype = "tex"
    vim.api.nvim_buf_set_lines(buf, 0, -1, false, {
      "% \\begin{figure}",
      "% \\label{commented}",
      "% \\end{figure}",
      "\\begin{figure}",
      "\\label{real}",
      "\\end{figure}",
    })
    local save_ei = vim.o.eventignore
    vim.o.eventignore = "all"
    vim.api.nvim_set_current_buf(buf)
    vim.o.eventignore = save_ei

    local labels = parse.load_labels("fig")
    assert.equals(1, #labels)
    assert.equals("real", labels[1].label)
  end)

  it("handles \\label inside \\caption", function()
    local buf = vim.api.nvim_create_buf(false, true)
    local path = tmpdir .. "/test.tex"
    vim.api.nvim_buf_set_name(buf, path)
    vim.bo[buf].filetype = "tex"
    vim.api.nvim_buf_set_lines(buf, 0, -1, false, {
      "\\begin{figure}",
      "\\caption{My figure\\label{figincap}}",
      "\\end{figure}",
    })
    local save_ei = vim.o.eventignore
    vim.o.eventignore = "all"
    vim.api.nvim_set_current_buf(buf)
    vim.o.eventignore = save_ei

    local labels = parse.load_labels("fig")
    assert.equals(1, #labels)
    assert.equals("figincap", labels[1].label)
  end)
end)

-- ─────────────────────────────────────────────────────────────
-- rnoweb_labels = "tex_only"
-- ─────────────────────────────────────────────────────────────

describe("rnoweb_labels tex_only option", function()
  local tmpdir
  local orig_val

  before_each(function()
    tmpdir = vim.fn.tempname()
    os.execute("mkdir -p " .. tmpdir)
    orig_val = require("citeref.config").get().picker.rnoweb_labels
  end)

  after_each(function()
    os.execute("rm -rf " .. tmpdir)
    require("citeref.config").get().picker.rnoweb_labels = orig_val or "all"
  end)

  it("skips code chunks when tex_only is set and returns only LaTeX labels", function()
    local buf = vim.api.nvim_create_buf(false, true)
    local path = tmpdir .. "/test.rnw"
    vim.api.nvim_buf_set_name(buf, path)
    vim.bo[buf].filetype = "rnoweb"
    require("citeref.config").get().picker.rnoweb_labels = "tex_only"
    vim.api.nvim_buf_set_lines(buf, 0, -1, false, {
      "<<my-plot>>=",
      "plot(1:10)",
      "@",
      "",
      "\\begin{figure}",
      "\\label{rnwfig}",
      "\\end{figure}",
      "",
      "<<other-chunk>>=",
      "summary(x)",
      "@",
    })
    local save_ei = vim.o.eventignore
    vim.o.eventignore = "all"
    vim.api.nvim_set_current_buf(buf)
    vim.o.eventignore = save_ei

    local labels = parse.load_labels("fig")
    assert.equals(1, #labels)
    assert.equals("rnwfig", labels[1].label)
    assert.equals("latex", labels[1].source)
  end)

  it("includes code chunks with default 'all' setting", function()
    local buf = vim.api.nvim_create_buf(false, true)
    local path = tmpdir .. "/test.rnw"
    vim.api.nvim_buf_set_name(buf, path)
    vim.bo[buf].filetype = "rnoweb"
    require("citeref.config").get().picker.rnoweb_labels = "all"
    vim.api.nvim_buf_set_lines(buf, 0, -1, false, {
      "<<my-plot>>=",
      "plot(1:10)",
      "@",
      "",
      "\\begin{figure}",
      "\\label{rnwfig}",
      "\\end{figure}",
    })
    local save_ei = vim.o.eventignore
    vim.o.eventignore = "all"
    vim.api.nvim_set_current_buf(buf)
    vim.o.eventignore = save_ei

    local labels = parse.load_labels("fig")
    assert.equals(2, #labels)
  end)

  it("non-rnoweb filetypes are unaffected by tex_only", function()
    local buf = vim.api.nvim_create_buf(false, true)
    local path = tmpdir .. "/test.rmd"
    vim.api.nvim_buf_set_name(buf, path)
    vim.bo[buf].filetype = "rmd"
    require("citeref.config").get().picker.rnoweb_labels = "tex_only"
    vim.api.nvim_buf_set_lines(buf, 0, -1, false, {
      "```{r my-plot}",
      "plot(1:10)",
      "```",
      "",
      "\\begin{figure}",
      "\\label{rmdfig}",
      "\\end{figure}",
    })
    local save_ei = vim.o.eventignore
    vim.o.eventignore = "all"
    vim.api.nvim_set_current_buf(buf)
    vim.o.eventignore = save_ei

    local labels = parse.load_labels("fig")
    -- rmd is not rnoweb, so code chunks are still included
    assert.equals(2, #labels)
  end)
end)

-- ─────────────────────────────────────────────────────────────
-- chunk parsing from rnw file
-- ─────────────────────────────────────────────────────────────

describe("chunk parsing from rnw file", function()
  local chunks

  before_each(function()
    local path = FIXTURES .. "sample.rnw"
    local buf = vim.api.nvim_create_buf(false, true)
    local lines = vim.fn.readfile(path)
    vim.api.nvim_buf_set_lines(buf, 0, -1, false, lines)
    vim.api.nvim_buf_set_name(buf, path)

    local save_ei = vim.o.eventignore
    vim.o.eventignore = "all"
    vim.bo[buf].filetype = "rnoweb"
    vim.api.nvim_set_current_buf(buf)
    vim.o.eventignore = save_ei

    local all = require("citeref.parse").load_chunks()
    chunks = {}
    for _, c in ipairs(all) do
      if c.is_current then
        chunks[#chunks + 1] = c
      end
    end
  end)

  after_each(function()
    local buf = vim.fn.bufnr(vim.fn.fnamemodify("tests/fixtures/sample.rnw", ":p"))
    if buf ~= -1 then
      vim.api.nvim_buf_delete(buf, { force = true })
    end
  end)

  it("finds the correct total number of chunks", function()
    assert.equals(6, #chunks)
  end)

  it("parses standalone name labels (<<name>>=)", function()
    local labels = {}
    for _, c in ipairs(chunks) do
      labels[#labels + 1] = c.label
    end
    assert.truthy(vim.tbl_contains(labels, "setup"))
    assert.truthy(vim.tbl_contains(labels, "my-plot"))
  end)

  it("parses explicit label= option (<<label=name>>=)", function()
    local labels = {}
    for _, c in ipairs(chunks) do
      labels[#labels + 1] = c.label
    end
    assert.truthy(vim.tbl_contains(labels, "my-table"))
  end)

  it("parses label among other options (<<echo=TRUE, label=name>>=)", function()
    local labels = {}
    for _, c in ipairs(chunks) do
      labels[#labels + 1] = c.label
    end
    assert.truthy(vim.tbl_contains(labels, "fig-line"))
  end)

  it("marks empty-header chunks as unnamed (<<>>=)", function()
    local unnamed = vim.tbl_filter(function(c)
      return c.label == ""
    end, chunks)
    assert.equals(2, #unnamed)
  end)

  it("stores the correct file path", function()
    assert.matches("sample%.rnw", chunks[1].file)
  end)

  it("stores a positive line number", function()
    for _, c in ipairs(chunks) do
      assert.is_true(c.line > 0)
    end
  end)
end)

-- ─────────────────────────────────────────────────────────────
-- the same in every LaTeX-like file; .bib files beside the buffer; the library parsed once
-- ─────────────────────────────────────────────────────────────

describe("LaTeX-like filetypes", function()
  it("are TeX, Rnoweb and jnoweb (citations \\cite{}, references \\ref{})", function()
    for _, ft in ipairs({ "tex", "latex", "plaintex", "rnoweb", "jnoweb" }) do
      assert.is_true(parse.is_latex(ft), ft)
    end
    for _, ft in ipairs({ "rmd", "quarto", "markdown", "pandoc" }) do
      assert.is_false(parse.is_latex(ft), ft)
    end
    local buf = vim.api.nvim_create_buf(false, true)
    vim.bo[buf].filetype = "jnoweb"
    assert.equals("\\ref{fig:a}", parse.format_crossref("fig", "fig:a", buf))
    vim.api.nvim_buf_delete(buf, { force = true })
  end)
end)

describe("the .bib files", function()
  it("are found beside the buffer too, not only in the current directory", function()
    local dir = vim.fn.tempname()
    vim.fn.mkdir(dir, "p")
    vim.fn.writefile({ "@article{here2024, title={Here}, author={A, B}, year={2024}}" }, dir .. "/refs.bib")
    vim.cmd.edit(dir .. "/paper.tex")
    local files = parse.resolve_bib_files()
    assert.truthy(vim.tbl_contains(files, dir .. "/refs.bib"))
    assert.truthy(vim.iter(parse.load_entries()):any(function(e) return e.key == "here2024" end))
    vim.cmd("bwipeout!")
  end)

  it("are parsed again only when they change", function()
    require("citeref.config").set({ backend = "fzf" }) -- (no bib_files: only the one beside the buffer)
    local dir = vim.fn.tempname()
    vim.fn.mkdir(dir, "p")
    local bib = dir .. "/lib.bib"
    vim.fn.writefile({ "@article{one2020, title={One}, author={A}, year={2020}}" }, bib)
    vim.cmd.edit(dir .. "/paper.tex")
    local real, calls = parse.parse_bib, 0
    parse.parse_bib = function(...)
      calls = calls + 1
      return real(...)
    end
    parse.load_entries()
    parse.load_entries()
    assert.equals(1, calls)
    vim.uv.sleep(20)
    vim.fn.writefile({ "@article{two2021, title={Two}, author={B}, year={2021}}" }, bib)
    local keys = vim.tbl_map(function(e) return e.key end, parse.load_entries())
    assert.equals(2, calls)
    assert.same({ "two2021" }, keys)
    parse.parse_bib = real
    vim.cmd("bwipeout!")
  end)
end)

describe("citation_under_cursor with LaTeX optional arguments", function()
  after_each(function()
    vim.cmd("silent! %bwipeout!")
  end)

  local function at(line, needle)
    vim.cmd("enew")
    vim.api.nvim_buf_set_lines(0, 0, -1, false, { line })
    vim.api.nvim_win_set_cursor(0, { 1, line:find(needle, 1, true) - 1 })
    return parse.citation_under_cursor()
  end

  it("skips [..] arguments before the key list", function()
    local line = "x \\parencite[but see][]{kolbe2010,enriquez-urzelai2020,riddell2022} y"
    local info = at(line, "urzelai")
    assert.are.equal("enriquez-urzelai2020", info.key)
    assert.are.equal("parencite", info.cmd)
    assert.are.same({ "kolbe2010", "enriquez-urzelai2020", "riddell2022" }, info.all_keys)
    assert.are.equal(line:find("{", 1, true) - 1, info.brace_open)
  end)

  it("handles brace groups inside the optional argument", function()
    local info = at("\\parencite[\\qty{-2}{\\celsius};][]{enriquez-urzelai2024}", "enriquez")
    assert.are.equal("enriquez-urzelai2024", info.key)
  end)

  it("still finds the key in a plain cite", function()
    assert.are.equal("b", at("\\cite{a, b}", "b}").key)
  end)
end)

describe("format_bib_entry", function()
  local raw = table.concat({
    "@Article{doe2020,",
    "  abstract = {Many   spaces",
    "               and lines},",
    '  Title    = "A {DNA} Study",',
    "  month = jan,",
    "  year = 2020,",
    "  author={Doe, J. and {Smith and Sons}},",
    "  keywords = {a, b}",
    "}",
  }, "\n")

  it("orders the fields, the abstract last, and aligns the =", function()
    local lines, value_col = parse.format_bib_entry(raw)
    assert.are.same({
      "@article{doe2020,",
      "  title    = {A {DNA} Study},",
      "  author   = {Doe, J. and {Smith and Sons}},",
      "  year     = 2020,",
      "  month    = jan,",
      "  keywords = {a, b},",
      "  abstract = {Many spaces and lines}",
      "}",
    }, lines)
    assert.are.equal(13, value_col)
  end)

  it("keeps commas inside braces and quotes within one field", function()
    local e = parse.bib_fields('@misc{k, note = "x, y", title = {a, {b, c}}}')
    assert.are.same({ "x, y", "a, {b, c}" }, { e.fields[1].value, e.fields[2].value })
  end)

  it("returns nil for something that is not an entry", function()
    assert.is_nil(parse.format_bib_entry("not a bib entry"))
  end)
end)

describe("parse_bib whitespace", function()
  it("collapses runs of spaces and continuation indentation in the values", function()
    local bib = vim.fn.tempname() .. ".bib"
    vim.fn.writefile({
      "@article{ws2020,",
      "  title = {A    Title},",
      "  abstract = {Abstract                          The first line",
      "               and the   second.},",
      "}",
    }, bib)
    local e = parse.parse_bib(bib)[1]
    assert.are.equal("A Title", e.title)
    assert.are.equal("Abstract The first line and the second.", e.abstract)
    vim.fn.delete(bib)
  end)
end)
