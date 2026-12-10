--- citeref.nvim – configuration defaults and merging
---@class CiterefConfig
---@field backend? "fzf"|"telescope"|"snacks"|"minipick"|"blink"|"cmp"  Required – no auto-detection
---@field filetypes string[]
---@field bib_files? string[]|fun():string[]
---@field keymaps CiterefKeymapConfig
---@field picker CiterefPickerConfig
---@field default_latex_format string  Default LaTeX cite command (e.g. "cite", "citep", "citet")
---@field default_myst_format string   Default MyST cite role (e.g. "cite:p", "cite:t")
---@field write_bib CiterefWriteBibConfig
---@field native CiterefNativeConfig

---@class CiterefNativeConfig
---@field tagfunc    boolean  <C-]> / :tag on a citation key jumps to its .bib entry
---@field omnifunc   boolean  <C-x><C-o> completes citation keys
---@field keywordprg boolean  K on a citation shows its entry

---@class CiterefWriteBibConfig
---@field output  string    file name (relative to the documents) or absolute path
---@field exclude string[]  Lua patterns for document names to skip
---@field sync    boolean   update the file on save, in folders where it already exists

---@class CiterefKeymapConfig
---@field enabled           boolean
---@field cite_i            string|false   a citation in the buffer's syntax (LaTeX or Markdown)
---@field cite_n            string|false
---@field cite_markdown_i   string|false
---@field cite_markdown_n   string|false
---@field cite_latex_i      string|false
---@field cite_latex_n      string|false
---@field cite_myst_i       string|false
---@field cite_myst_n       string|false
---@field cite_replace_n    string|false
---@field show_entry_n      string|false   the whole .bib entry, in a split
---@field crossref_figure_i string|false
---@field crossref_figure_n string|false
---@field crossref_table_i  string|false
---@field crossref_table_n  string|false

---@class CiterefPickerConfig
---@field layout string
---   fzf / telescope: "vertical" | "horizontal"
---   snacks:          any preset name — "default" | "vertical" | "horizontal" |
---                    "telescope" | "ivy" | "ivy_split" | "select" | "sidebar" | "vscode"
---   minipick:        not used (mini.pick uses its own global config)
---@field preview_size string   (fzf / telescope only)
---@field rnoweb_labels "all"|"tex_only"   what crossref targets to show for .Rnw buffers

local M = {}

---@type CiterefConfig
M.defaults = {
  -- Backend is REQUIRED. Set one of:
  --   "fzf"       → fzf-lua: full picker with preview, insert + normal mode
  --   "telescope" → telescope.nvim: full picker with preview, insert + normal mode
  --   "snacks"    → snacks.nvim: full picker with preview, insert + normal mode
  --   "minipick"  → mini.pick: full picker with preview, insert + normal mode
  --   "blink"     → blink.cmp: completion menu, insert mode only
  --   "cmp"       → nvim-cmp: completion menu, insert mode only
  backend = nil,

  filetypes = {
    "markdown",
    "rmd",
    "quarto",
    "rnoweb",
    "jnoweb",
    "pandoc",
    "tex",
    "latex",
    "plaintex",
    "neoffice", -- (Word and LibreOffice documents, through neoffice.nvim: citations as in R Markdown)
  },

  bib_files = nil,

  -- Default LaTeX citation command used when opening the LaTeX picker.
  -- The picker always allows cycling through all formats with <C-l>.
  -- Valid values: "cite" | "citep" | "citet" | "citeauthor" | "citeyear" | "citealt"
  default_latex_format = "cite",

  -- Default MyST citation role used when opening the MyST picker.
  -- The picker always allows cycling through all formats with <C-l>.
  -- Valid values: "cite:p" | "cite:t"
  default_myst_format = "cite:p",

  keymaps = {
    enabled = true,
    cite_i = "<C-a>a",
    cite_n = "<leader>ac",
    cite_markdown_i = "<C-a>m",
    cite_markdown_n = "<leader>am",
    cite_latex_i = "<C-a>l",
    cite_latex_n = "<leader>al",
    cite_myst_i = "<C-a>s",
    cite_myst_n = "<leader>as",
    cite_replace_n = "<leader>ar",
    show_entry_n = "gK", -- the whole .bib entry under the cursor, in a split
    crossref_figure_i = "<C-a>f",
    crossref_figure_n = "<leader>af",
    crossref_table_i = "<C-a>t",
    crossref_table_n = "<leader>at",
  },

  -- Hooks into Neovim's own mechanisms, set per buffer. Each claims only citations and hands
  -- everything else to what the buffer had before (LSP, the ftplugin, the old 'keywordprg').
  native = {
    tagfunc = true, -- <C-]>, :tag, <C-x><C-]> on a citation key → its .bib entry
    omnifunc = true, -- <C-x><C-o> completes citation keys
    keywordprg = true, -- K on a citation shows its entry in a float
  },

  -- write_bib(): .bib with only the cited entries, written next to the documents
  write_bib = {
    output = "references.bib",
    exclude = {}, -- Lua patterns for document names to skip, e.g. { "_diff%.tex$" }
    sync = true, -- update it on save, in folders where it already exists
  },

  picker = {
    -- fzf / telescope: "vertical" | "horizontal"
    -- snacks: any preset name — "default" | "vertical" | "horizontal" |
    --         "telescope" | "ivy" | "ivy_split" | "select" | "sidebar" | "vscode"
    -- minipick: not used (mini.pick layout is controlled via MiniPick.config)
    layout = "vertical",
    preview_size = "50%", -- fzf / telescope only
    rnoweb_labels = "all", -- "all" or "tex_only" (only \label{} in figure/table envs)
  },
}

---@type CiterefConfig?
M.options = nil
local _initialized = false

local VALID_BACKENDS = { fzf = true, telescope = true, snacks = true, minipick = true, blink = true, cmp = true }

local VALID_LATEX_FORMATS = {
  cite = true,
  citep = true,
  citet = true,
  citeauthor = true,
  citeyear = true,
  citealt = true,
  textcite = true,
  parencite = true,
  footcite = true,
  autocite = true,
  nocite = true,
}

local VALID_MYST_FORMATS = {
  ["cite:p"] = true,
  ["cite:t"] = true,
}

M.valid_latex_formats = VALID_LATEX_FORMATS
M.valid_myst_formats = VALID_MYST_FORMATS

---@param opts? table
function M.set(opts)
  M.options = vim.tbl_deep_extend("force", M.defaults, opts or {})
  _initialized = true

  if M.options.backend == nil then
    vim.notify(
      "citeref: backend is not set.\n"
        .. "  Add backend = 'fzf', 'telescope', 'snacks', 'minipick', 'blink', or 'cmp' to your setup() call.",
      vim.log.levels.WARN
    )
  elseif not VALID_BACKENDS[M.options.backend] then
    vim.notify(
      "citeref: unknown backend '"
        .. tostring(M.options.backend)
        .. "'.\n"
        .. "  Valid values: 'fzf', 'telescope', 'snacks', 'minipick', 'blink', 'cmp'.",
      vim.log.levels.ERROR
    )
  end

  if M.options.default_latex_format and not VALID_LATEX_FORMATS[M.options.default_latex_format] then
    local keys = vim.tbl_keys(VALID_LATEX_FORMATS)
    table.sort(keys)
    vim.notify(
      "citeref: unknown default_latex_format '"
        .. tostring(M.options.default_latex_format)
        .. "'.\n"
        .. "  Valid values: " .. table.concat(keys, ", ") .. ".",
      vim.log.levels.WARN
    )
    M.options.default_latex_format = "cite"
  end

  if M.options.picker.rnoweb_labels ~= "all" and M.options.picker.rnoweb_labels ~= "tex_only" then
    vim.notify(
      "citeref: unknown picker.rnoweb_labels '"
        .. tostring(M.options.picker.rnoweb_labels)
        .. "'.\n"
        .. "  Valid values: 'all', 'tex_only'.",
      vim.log.levels.WARN
    )
    M.options.picker.rnoweb_labels = "all"
  end

  if M.options.default_myst_format and not VALID_MYST_FORMATS[M.options.default_myst_format] then
    local keys = vim.tbl_keys(VALID_MYST_FORMATS)
    table.sort(keys)
    vim.notify(
      "citeref: unknown default_myst_format '"
        .. tostring(M.options.default_myst_format)
        .. "'.\n"
        .. "  Valid values: " .. table.concat(keys, ", ") .. ".",
      vim.log.levels.WARN
    )
    M.options.default_myst_format = "cite:p"
  end
end

---@return CiterefConfig
function M.get()
  if not _initialized then
    M.options = vim.deepcopy(M.defaults)
    _initialized = true
    vim.schedule(function()
      vim.notify(
        "citeref: setup() was not called – backend is not set.\n"
          .. "  Add require('citeref').setup({ backend = 'fzf' }) to your config.",
        vim.log.levels.WARN
      )
    end)
  end
  return M.options
end

return M
