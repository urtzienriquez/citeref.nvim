--- plugin/citeref.lua
if vim.g.loaded_citeref == 1 then
  return
end
vim.g.loaded_citeref = 1

vim.api.nvim_create_user_command("Citeref", function(o)
  require("citeref.command").run(o)
end, {
  nargs = "*",
  bang = true,
  complete = function(lead, cmdline)
    return require("citeref.command").complete(lead, cmdline)
  end,
  desc = "citeref: alone, the actions to pick from; or cite, replace, ref, show, entry, bib, format",
})

-- <Plug> mappings: map your own keys to these, e.g.
--   vim.keymap.set("i", "<C-g>c", "<Plug>(citeref-cite)")
local function plug(name, modes, fn, desc)
  vim.keymap.set(modes, "<Plug>(citeref-" .. name .. ")", function()
    require("citeref")[fn]()
  end, { silent = true, desc = "citeref: " .. desc })
end
plug("cite", { "n", "i" }, "cite", "insert citation (in this file's syntax)")
plug("cite-markdown", { "n", "i" }, "cite_markdown", "insert citation (markdown)")
plug("cite-latex", { "n", "i" }, "cite_latex", "insert citation (LaTeX)")
plug("cite-myst", { "n", "i" }, "cite_myst", "insert citation (MyST)")
plug("replace", "n", "cite_replace", "replace citation under cursor")
vim.keymap.set("n", "<Plug>(citeref-entry)", function()
  require("citeref.native").entry()
end, { silent = true, desc = "citeref: the whole .bib entry, in a split" })
plug("ref-figure", { "n", "i" }, "crossref_figure", "insert figure crossref")
plug("ref-table", { "n", "i" }, "crossref_table", "insert table crossref")

vim.schedule(function()
  local group = vim.api.nvim_create_augroup("citeref", { clear = true })

  vim.api.nvim_create_autocmd("FileType", {
    pattern = "*",
    group = group,
    callback = function(ev)
      local ok_cfg, cfg_mod = pcall(require, "citeref.config")
      if not ok_cfg then
        return
      end

      local cfg = cfg_mod.get()
      local ft_set = {}
      for _, ft in ipairs(cfg.filetypes) do
        ft_set[ft] = true
      end
      if not ft_set[ev.match] then
        return
      end

      local ok, err = pcall(require("citeref").attach)
      if not ok then
        vim.notify("citeref: attach error – " .. tostring(err), vim.log.levels.ERROR)
      end
    end,
  })

  for _, buf in ipairs(vim.api.nvim_list_bufs()) do
    if vim.api.nvim_buf_is_loaded(buf) then
      local ft = vim.bo[buf].filetype
      if ft and ft ~= "" then
        vim.api.nvim_exec_autocmds("FileType", {
          group = group,
          buffer = buf,
          data = { match = ft },
          modeline = false,
        })
      end
    end
  end
end)
