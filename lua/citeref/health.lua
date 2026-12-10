--- citeref.nvim – :checkhealth citeref
local M = {}

local BACKEND_MODULES = {
  fzf = "fzf-lua",
  telescope = "telescope",
  snacks = "snacks",
  minipick = "mini.pick",
  blink = "blink.cmp",
  cmp = "cmp",
}

local function check_backend(cfg)
  vim.health.start("citeref: backend")
  local name = cfg.backend
  if not name then
    vim.health.error("backend is not set", { "require('citeref').setup({ backend = 'fzf' })" })
    return
  end
  local mod = BACKEND_MODULES[name]
  if not mod then
    vim.health.warn(("backend '%s' is not built in; it must be registered with register_backend()"):format(name))
  elseif pcall(require, mod) then
    vim.health.ok(("%s (%s)"):format(name, mod))
  else
    vim.health.error(("backend '%s' is set, but %s is not installed"):format(name, mod))
  end
end

local function describe(value, ours, what)
  if value == ours then
    return true, what .. ": citeref"
  end
  return false, ("%s: %s (not citeref's)"):format(what, value == "" and "empty" or value)
end

local function check_buffer(buf, cfg)
  local name = vim.api.nvim_buf_get_name(buf)
  vim.health.start(("citeref: %s [%s]"):format(name ~= "" and vim.fn.fnamemodify(name, ":~:.") or "[No Name]", vim.bo[buf].filetype))
  vim.api.nvim_buf_call(buf, function()
    local parse = require("citeref.parse")
    local files = parse.resolve_bib_files({ quiet = true })
    if #files == 0 then
      vim.health.warn("no .bib files found", { "put a .bib beside the document or in the cwd, or set bib_files" })
    end
    for _, f in ipairs(files) do
      local n = #parse.parse_bib(f)
      local msg = ("%s: %d entries"):format(vim.fn.fnamemodify(f, ":~:."), n)
      if n > 0 then
        vim.health.ok(msg)
      else
        vim.health.warn(msg)
      end
    end
  end)

  local native = require("citeref.native")
  local ncfg = type(cfg.native) == "table" and cfg.native or {}
  local checks = {
    { ncfg.tagfunc, vim.bo[buf].tagfunc, native.TAGFUNC, "'tagfunc'" },
    { ncfg.omnifunc, vim.bo[buf].omnifunc, native.OMNIFUNC, "'omnifunc'" },
    { ncfg.keywordprg, vim.bo[buf].keywordprg, native.KEYWORDPRG, "'keywordprg'" },
  }
  for _, c in ipairs(checks) do
    if c[1] then
      local ok, msg = describe(c[2], c[3], c[4])
      if ok then
        vim.health.ok(msg)
      else
        vim.health.warn(msg, { "something set it after citeref attached (an ftplugin in after/, a plugin)" })
      end
    end
  end
end

function M.check()
  local cfg = require("citeref.config").options
  if not cfg then
    vim.health.start("citeref")
    vim.health.error("setup() was not called", { "require('citeref').setup({ backend = 'fzf' })" })
    return
  end
  check_backend(cfg)

  local bufs = require("citeref").attached_buffers()
  if #bufs == 0 then
    vim.health.start("citeref: buffers")
    vim.health.info("no buffer attached yet (filetypes: " .. table.concat(cfg.filetypes, ", ") .. ")")
  end
  for _, buf in ipairs(bufs) do
    check_buffer(buf, cfg)
  end
end

return M
