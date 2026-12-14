-- tests/native_spec.lua
-- Native hooks: 'tagfunc', 'omnifunc', 'keywordprg' (K), and <Plug> default keymaps.

local assert = require("luassert")

local BIB = vim.fn.fnamemodify("tests/fixtures/sample.bib", ":p")

describe("native hooks", function()
  local native = require("citeref.native")

  before_each(function()
    require("citeref.config").set({ backend = "fzf", bib_files = { BIB } })
  end)

  after_each(function()
    vim.cmd("silent! %bwipeout!")
  end)

  local function in_buffer(ft, line, col)
    vim.cmd("enew")
    vim.bo.filetype = ft
    vim.api.nvim_buf_set_lines(0, 0, -1, false, { line })
    vim.api.nvim_win_set_cursor(0, { 1, col })
  end

  describe("key_start", function()
    it("finds a pandoc key after @", function()
      assert.are.equal(5, native.key_start("See @smi", 8))
      assert.are.equal(2, native.key_start("[@", 2))
    end)

    it("ignores e-mail addresses and escaped @", function()
      assert.is_nil(native.key_start("me@exa", 6))
      assert.is_nil(native.key_start("\\@ref", 5))
    end)

    it("finds a key inside \\cite{} after the brace or a comma", function()
      assert.are.equal(6, native.key_start("\\cite{smi", 9))
      assert.are.equal(10, native.key_start("\\cite{a1, jo}", 12))
      assert.are.equal(17, native.key_start("\\parencite[p. 5]{", 17))
    end)

    it("finds a key inside a MyST role", function()
      assert.are.equal(9, native.key_start("{cite:p}`sm", 11))
      assert.are.equal(12, native.key_start("{cite:p}`a; jo", 14))
    end)

    it("returns nil outside a citation", function()
      assert.is_nil(native.key_start("plain text", 5))
    end)
  end)

  describe("omnifunc", function()
    it("completes keys by prefix, with year and title", function()
      in_buffer("markdown", "See @smi", 8)
      assert.are.equal(5, native.omnifunc(1, ""))
      local items = native.omnifunc(0, "smi")
      assert.are.equal(1, #items)
      assert.are.equal("smith2020", items[1].word)
      assert.matches("2020", items[1].menu)
      assert.matches("Title:", items[1].info)
    end)

    it("hands over to the buffer's previous omnifunc outside citations", function()
      in_buffer("markdown", "plain", 5)
      vim.b.citeref_prev_omnifunc = "v:lua.CiterefTestOmni"
      _G.CiterefTestOmni = function(findstart)
        return findstart == 1 and 0 or { "from-prev" }
      end
      assert.are.equal(0, native.omnifunc(1, ""))
      assert.are.same({ "from-prev" }, native.omnifunc(0, ""))
      _G.CiterefTestOmni = nil
    end)

    it("cancels silently outside citations when nothing else completes", function()
      in_buffer("markdown", "plain", 5)
      assert.are.equal(-3, native.omnifunc(1, ""))
    end)
  end)

  describe("tagfunc", function()
    it("jumps from a citation under the cursor to its .bib line", function()
      in_buffer("markdown", "As @jones2019 says", 6)
      local tags = native.tagfunc("jones2019", "c")
      assert.are.equal(1, #tags)
      assert.are.equal(BIB, tags[1].filename)
      assert.are.equal("10", tags[1].cmd)
    end)

    it("works inside \\cite{} but not \\ref{}", function()
      in_buffer("tex", "\\cite{wang2021} \\ref{fig:a}", 8)
      assert.are.equal("16", native.tagfunc("wang2021", "c")[1].cmd)
      vim.api.nvim_win_set_cursor(0, { 1, 22 })
      assert.are.equal(vim.NIL, native.tagfunc("fig", "c"))
    end)

    it("works with optional arguments and hyphenated keys", function()
      local bib = vim.fn.tempname() .. ".bib"
      vim.fn.writefile({ "@article{enriquez-urzelai2020,", "  title = {Newts},", "}" }, bib)
      require("citeref.config").set({ backend = "fzf", bib_files = { bib } })
      local line = "a \\parencite[but see][]{kolbe2010,enriquez-urzelai2020} b"
      in_buffer("rnoweb", line, line:find("urzelai") - 1)
      local tags = native.tagfunc("urzelai2020", "c")
      assert.are.equal("enriquez-urzelai2020", tags[1].name)
      assert.are.equal("1", tags[1].cmd)
      vim.fn.delete(bib)
    end)

    it("answers :tag by name and by regex", function()
      in_buffer("markdown", "", 0)
      assert.are.equal(1, #native.tagfunc("smith2020", ""))
      assert.are.equal(2, #native.tagfunc("^\\(smith\\|jones\\)", "r"))
      assert.are.equal(vim.NIL, native.tagfunc("nope", ""))
    end)

    it("lists every .bib that has the key, nearest first", function()
      local dir = vim.fn.tempname()
      vim.fn.mkdir(dir, "p")
      vim.fn.writefile({ "", "@book{jones2019,", "  title = {Local}," , "}" }, dir .. "/local.bib")
      vim.fn.writefile({ require("citeref.bibwrite").MARKER, "@book{jones2019,", "}" }, dir .. "/references.bib")
      vim.cmd("edit " .. dir .. "/doc.md")
      vim.api.nvim_buf_set_lines(0, 0, -1, false, { "As @jones2019 says" })
      vim.api.nvim_win_set_cursor(0, { 1, 6 })
      local tags = native.tagfunc("jones2019", "c")
      local names = vim.tbl_map(function(t)
        return vim.fn.fnamemodify(t.filename, ":t")
      end, tags)
      assert.are.same({ "local.bib", "references.bib", "sample.bib" }, names)
      assert.are.equal("2", tags[1].cmd)
      vim.cmd("bwipeout!")
      vim.fn.delete(dir, "rf")
    end)

    it("is used by <C-]>", function()
      in_buffer("markdown", "As @jones2019 says", 6)
      vim.bo.tagfunc = native.TAGFUNC
      vim.cmd("tag jones2019")
      assert.are.equal(BIB, vim.api.nvim_buf_get_name(0))
      assert.are.equal(10, vim.api.nvim_win_get_cursor(0)[1])
    end)
  end)

  describe("show (K)", function()
    it("opens a float with the entry of the citation under the cursor", function()
      in_buffer("markdown", "As @smith2020 says", 6)
      native.show("smith2020")
      local float
      for _, w in ipairs(vim.api.nvim_list_wins()) do
        if vim.api.nvim_win_get_config(w).relative ~= "" then
          float = w
        end
      end
      assert.is_not_nil(float)
      local lines = vim.api.nvim_buf_get_lines(vim.api.nvim_win_get_buf(float), 0, -1, false)
      assert.are.equal("@smith2020", lines[1])
      assert.are_not.equal("", lines[#lines])
      assert.is_nil(table.concat(lines, "\n"):find("Abstract:", 1, true))
      vim.api.nvim_win_close(float, true)
    end)
  end)

  describe("entry (gK)", function()
    local function entry_win()
      for _, w in ipairs(vim.api.nvim_list_wins()) do
        if vim.api.nvim_buf_get_name(vim.api.nvim_win_get_buf(w)):match("^citeref://") then
          return w
        end
      end
    end

    it("opens the whole raw entry in a split, the cursor in it", function()
      in_buffer("markdown", "As @smith2020 says", 6)
      local doc_win = vim.api.nvim_get_current_win()
      native.entry()
      local win = entry_win()
      assert.are.equal(win, vim.api.nvim_get_current_win())
      local buf = vim.api.nvim_win_get_buf(win)
      assert.are.equal("bib", vim.bo[buf].filetype)
      local lines = vim.api.nvim_buf_get_lines(buf, 0, -1, false)
      assert.matches("sample%.bib:1$", lines[1])
      assert.are.equal("@article{smith2020,", lines[2])
      assert.truthy(table.concat(lines, "\n"):find("abstract", 1, true))
      assert.are.equal(vim.o.columns, vim.api.nvim_win_get_width(win)) -- across the whole width
      -- as high as the entry (and the line naming its file), at most 25 lines
      assert.are.equal(math.min(vim.api.nvim_win_text_height(win, {}).all + 1, 25), vim.api.nvim_win_get_height(win))

      -- another entry reuses the window
      vim.api.nvim_set_current_win(doc_win)
      vim.api.nvim_buf_set_lines(0, 0, -1, false, { "and @jones2019" })
      vim.api.nvim_win_set_cursor(0, { 1, 6 })
      local wins = #vim.api.nvim_list_wins()
      native.entry()
      assert.are.equal(wins, #vim.api.nvim_list_wins())
      assert.are.equal("citeref://jones2019", vim.api.nvim_buf_get_name(0))

      -- gq closes it and goes back to the document
      vim.cmd("normal gq")
      vim.wait(50)
      assert.is_nil(entry_win())
      assert.are.equal(doc_win, vim.api.nvim_get_current_win())
    end)
  end)

  describe("show (K) with hyphenated keys", function()
    it("finds the whole key when not inside a citation", function()
      local bib = vim.fn.tempname() .. ".bib"
      vim.fn.writefile({ "@article{enriquez-urzelai2020,", "  title = {Newts},", "}" }, bib)
      require("citeref.config").set({ backend = "fzf", bib_files = { bib } })
      in_buffer("markdown", "see enriquez-urzelai2020.", 15)
      native.show("urzelai2020")
      local found
      for _, w in ipairs(vim.api.nvim_list_wins()) do
        if vim.api.nvim_win_get_config(w).relative ~= "" then
          found = vim.api.nvim_buf_get_lines(vim.api.nvim_win_get_buf(w), 0, 1, false)[1]
          vim.api.nvim_win_close(w, true)
        end
      end
      assert.are.equal("@enriquez-urzelai2020", found)
      vim.fn.delete(bib)
    end)
  end)

  describe("attach", function()
    it("sets the hooks and remembers what they replace", function()
      in_buffer("markdown", "", 0)
      vim.bo.omnifunc = "htmlcomplete#CompleteTags"
      native.attach(0)
      assert.are.equal(native.TAGFUNC, vim.bo.tagfunc)
      assert.are.equal(native.OMNIFUNC, vim.bo.omnifunc)
      assert.are.equal(native.KEYWORDPRG, vim.bo.keywordprg)
      assert.are.equal("htmlcomplete#CompleteTags", vim.b.citeref_prev_omnifunc)
    end)

    it("leaves the options alone when disabled", function()
      require("citeref.config").set({
        backend = "fzf",
        native = { tagfunc = false, omnifunc = false, keywordprg = false },
      })
      in_buffer("markdown", "", 0)
      native.attach(0)
      assert.are.equal("", vim.bo.tagfunc)
      assert.are_not.equal(native.KEYWORDPRG, vim.bo.keywordprg)
    end)
  end)
end)

describe("default keymaps", function()
  after_each(function()
    vim.cmd("silent! %bwipeout!")
  end)

  it("map keys to the <Plug> mappings", function()
    require("citeref.config").set({ backend = "fzf" })
    vim.cmd("runtime plugin/citeref.lua")
    vim.cmd("enew")
    require("citeref").attach()
    local m = vim.fn.maparg("<C-a>m", "i", false, true)
    assert.are.equal("<Plug>(citeref-cite-markdown)", m.rhs)
    assert.are.equal(1, m.buffer)
    assert.are_not.equal("", vim.fn.maparg("<Plug>(citeref-cite-markdown)", "i"))
  end)

  it("skip a default when the user mapped that <Plug> themselves", function()
    require("citeref.config").set({ backend = "fzf" })
    vim.keymap.set("i", "<C-g>c", "<Plug>(citeref-cite)")
    vim.cmd("enew")
    require("citeref").attach()
    assert.are.equal("", vim.fn.maparg("<C-a>a", "i"))
    assert.are_not.equal("", vim.fn.maparg("<C-a>m", "i"))
    vim.keymap.del("i", "<C-g>c")
  end)
end)

describe(":Citeref", function()
  local command = require("citeref.command")

  before_each(function()
    require("citeref.config").set({ backend = "fzf", bib_files = { BIB } })
    vim.cmd("runtime plugin/citeref.lua")
  end)

  it("completes subcommands and their arguments", function()
    assert.are.same({ "bib", "cite", "entry", "format", "ref", "replace", "show" }, command.complete("", "Citeref "))
    assert.are.same({ "ref", "replace" }, command.complete("re", "Citeref re"))
    assert.are.same({ "latex", "markdown", "myst" }, command.complete("", "Citeref cite "))
    assert.are.same({ "fig", "tab" }, command.complete("", "Citeref ref "))
    assert.are.same({ "citealt", "citeauthor" }, command.complete("citea", "Citeref format latex citea"))
    assert.are.same({ "smith2020" }, command.complete("smi", "Citeref show smi"))
  end)

  it("dispatches to the API", function()
    local citeref = require("citeref")
    local real = { cite_latex = citeref.cite_latex, crossref_table = citeref.crossref_table, write_bib = citeref.write_bib }
    local called = {}
    citeref.cite_latex = function() called[#called + 1] = "cite_latex" end
    citeref.crossref_table = function() called[#called + 1] = "crossref_table" end
    citeref.write_bib = function(o) called[#called + 1] = "bib " .. tostring(o.output) .. " " .. tostring(o.force) end
    vim.cmd("Citeref cite latex")
    vim.cmd("Citeref ref tab")
    vim.cmd("Citeref! bib out.bib")
    vim.cmd("Citeref bib! out.bib")
    vim.cmd("Citeref bib")
    assert.are.same({ "cite_latex", "crossref_table", "bib out.bib true", "bib out.bib true", "bib nil false" }, called)
    for k, v in pairs(real) do citeref[k] = v end
  end)

  it("sets a format for the session", function()
    vim.cmd("Citeref format latex citep")
    assert.are.equal("citep", require("citeref.config").get().default_latex_format)
  end)
end)
