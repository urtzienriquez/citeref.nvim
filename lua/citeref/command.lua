--- citeref.nvim – :Citeref {subcommand} [args]; :Citeref alone lists the actions to pick from.
local M = {}

local function citeref()
  return require("citeref")
end

local CITE = {
  [""] = "cite",
  markdown = "cite_markdown",
  latex = "cite_latex",
  myst = "cite_myst",
}
local REF = { fig = "crossref_figure", tab = "crossref_table" }

local function err(msg)
  vim.notify("citeref: " .. msg, vim.log.levels.ERROR)
end

local function sorted_keys(t)
  local out = vim.tbl_keys(t)
  table.sort(out)
  return out
end

--- subcommand → { run(args, bang), complete(lead, args) → string[], desc }
M.SUBCOMMANDS = {
  cite = {
    desc = "insert a citation (in the file's syntax, or markdown / latex / myst)",
    run = function(args)
      local fn = CITE[args[1] or ""]
      if not fn then
        return err("usage: :Citeref cite [markdown|latex|myst]")
      end
      citeref()[fn]()
    end,
    complete = function(_, args)
      return #args == 0 and { "latex", "markdown", "myst" } or {}
    end,
  },
  replace = {
    desc = "replace the citation under the cursor",
    run = function()
      citeref().cite_replace()
    end,
  },
  ref = {
    desc = "insert a cross-reference to a figure or a table",
    run = function(args)
      local fn = REF[args[1] or ""]
      if not fn then
        return err("usage: :Citeref ref fig|tab")
      end
      citeref()[fn]()
    end,
    complete = function(_, args)
      return #args == 0 and { "fig", "tab" } or {}
    end,
  },
  show = {
    desc = "show the .bib entry of the citation under the cursor (what K does)",
    run = function(args)
      require("citeref.native").show(args[1])
    end,
    complete = function(lead, args)
      if #args > 0 then
        return {}
      end
      local keys = {}
      for _, e in ipairs(require("citeref.parse").load_entries({ quiet = true })) do
        if vim.startswith(e.key, lead) then
          keys[#keys + 1] = e.key
        end
      end
      table.sort(keys)
      return keys
    end,
  },
  entry = {
    desc = "the whole .bib entry of the citation under the cursor, in a split (gK)",
    run = function(args)
      require("citeref.native").entry(args[1])
    end,
  },
  bib = {
    desc = "write a .bib with the cited entries ([!] overwrites a file citeref did not write)",
    run = function(args, bang)
      -- the whole rest is the file name, spaces and all (as with nargs=? before)
      local output = #args > 0 and table.concat(args, " ") or nil
      citeref().write_bib({ output = output, force = bang })
    end,
    complete = function(lead, args)
      return #args == 0 and vim.fn.getcompletion(lead, "file") or {}
    end,
  },
  format = {
    desc = "set the default LaTeX or MyST citation format for this session (no value: show it)",
    run = function(args)
      local kind, value = args[1], args[2]
      local cfg = require("citeref.config").get()
      if kind ~= "latex" and kind ~= "myst" then
        return err("usage: :Citeref format latex|myst [format]")
      end
      if not value then
        local current = kind == "latex" and cfg.default_latex_format or cfg.default_myst_format
        return vim.api.nvim_echo({ { current } }, false, {})
      end
      if kind == "latex" then
        citeref().set_latex_format(value)
      else
        citeref().set_myst_format(value)
      end
    end,
    complete = function(_, args)
      local config = require("citeref.config")
      if #args == 0 then
        return { "latex", "myst" }
      elseif #args == 1 and args[1] == "latex" then
        return sorted_keys(config.valid_latex_formats)
      elseif #args == 1 and args[1] == "myst" then
        return sorted_keys(config.valid_myst_formats)
      end
      return {}
    end,
  },
}

--- :Citeref alone: the actions to pick from.
function M.palette()
  local items = {
    { "cite", {} },
    { "cite", { "markdown" } },
    { "cite", { "latex" } },
    { "cite", { "myst" } },
    { "replace", {} },
    { "ref", { "fig" } },
    { "ref", { "tab" } },
    { "show", {} },
    { "entry", {} },
    { "bib", {} },
  }
  vim.ui.select(items, {
    prompt = "Citeref",
    format_item = function(item)
      return vim.trim(item[1] .. " " .. table.concat(item[2], " "))
    end,
  }, function(item)
    if item then
      M.SUBCOMMANDS[item[1]].run(item[2], false)
    end
  end)
end

---@param o table  the user command's arguments (nvim_create_user_command)
function M.run(o)
  -- fargs: "\ " keeps a space inside an argument (a file name)
  local args = vim.deepcopy(o.fargs or vim.split(vim.trim(o.args), "%s+", { trimempty = true }))
  local name = table.remove(args, 1)
  if not name then
    return M.palette()
  end
  local bang = o.bang
  if name:sub(-1) == "!" then -- :Citeref bib! as well as :Citeref! bib
    name, bang = name:sub(1, -2), true
  end
  local sub = M.SUBCOMMANDS[name]
  if not sub then
    return err("unknown subcommand '" .. name .. "' (:Citeref alone lists the actions)")
  end
  sub.run(args, bang)
end

---@param lead string
---@param cmdline string
---@return string[]
function M.complete(lead, cmdline)
  local words = vim.split(cmdline:sub(1, #cmdline - #lead), "%s+", { trimempty = true })
  table.remove(words, 1) -- (the command's name)
  if #words == 0 then
    return vim.tbl_filter(function(n)
      return vim.startswith(n, lead)
    end, sorted_keys(M.SUBCOMMANDS))
  end
  local sub = M.SUBCOMMANDS[words[1]]
  if not (sub and sub.complete) then
    return {}
  end
  table.remove(words, 1)
  return vim.tbl_filter(function(c)
    return vim.startswith(c, lead)
  end, sub.complete(lead, words))
end

M.SUBCOMMANDS.entry.complete = M.SUBCOMMANDS.show.complete

return M
