-- tests/cite_spec.lua
-- cite() (<C-a>a, <leader>ac): a citation in the file's syntax. In LaTeX-like files, as cite_latex:
-- the format asked for first (inside a \cite{...}, its keys added to it, nothing asked).

local assert = require("luassert")

describe("cite()", function()
  local citeref = require("citeref")
  local parse = require("citeref.parse")
  local registry = require("citeref.backends")
  local real = { load = parse.load_entries, call = registry.call, select = vim.ui.select }
  local asked, picked

  before_each(function()
    require("citeref.config").set({ backend = "fzf" })
    asked, picked = {}, {}
    parse.load_entries = function() return { { key = "smith2020" } } end
    registry.call = function(fn, format, _, ctx, cmd)
      picked[#picked + 1] = { fn = fn, format = format, cmd = cmd, append = ctx and ctx.latex_append }
    end
    vim.ui.select = function(items, opts, on_choice)
      asked[#asked + 1] = opts.prompt
      on_choice(items[3]) -- (a format other than the default)
    end
  end)

  after_each(function()
    parse.load_entries, registry.call, vim.ui.select = real.load, real.call, real.select
    vim.cmd("silent! %bwipeout!")
  end)

  local function in_buffer(ft, line, col)
    vim.cmd("enew")
    vim.bo.filetype = ft
    vim.api.nvim_buf_set_lines(0, 0, -1, false, { line or "" })
    vim.api.nvim_win_set_cursor(0, { 1, col or 0 })
  end

  it("asks for the LaTeX format first in LaTeX-like files, as cite_latex", function()
    for _, ft in ipairs({ "tex", "rnoweb", "jnoweb" }) do
      asked, picked = {}, {}
      in_buffer(ft, "See ")
      citeref.cite()
      assert.same({ "LaTeX format: " }, asked, ft)
      assert.equals(1, #picked, ft)
      assert.equals("latex", picked[1].format, ft)
      assert.equals(require("citeref.latex_formats")[2].cmd, picked[1].cmd, ft) -- (the one chosen)
    end
  end)

  it("inside a \\cite{...}: adds to it, nothing asked", function()
    in_buffer("tex", "See \\citep{jones2019}.", 12)
    citeref.cite()
    assert.same({}, asked)
    assert.equals("citep", picked[1].cmd)
    assert.is_true(picked[1].append)
  end)

  it("in Markdown: a Markdown citation, nothing asked", function()
    in_buffer("markdown", "See ")
    citeref.cite()
    assert.same({}, asked)
    assert.equals("markdown", picked[1].format)
  end)
end)
