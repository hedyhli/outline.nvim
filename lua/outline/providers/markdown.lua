-- NOTE
-- Our own markdown provider is used because legacy symbols-outline considered
-- the case where markdown does not have an LSP. However, it does, so as of now
-- this module is kept for use when user opens symbols outline before the
-- markdown LSP is ready.
--
-- On buffer open the LSP may not be attached immediately. Before the LSP is
-- ready if the user opens the outline, our own markdown provider will be used.
-- After refreshing/reopening, the provider will then switch to the LSP (if the
-- user has a markdown LSP). That is, if the user has an applicable markdown LSP.
--
-- If they don't this provider will always work as usual.

local M = {
  name = 'markdown',
}

local utils = require('outline.utils')

---@param bufnr integer
---@param config table?
---@return boolean ft_is_markdown
function M.supports_buffer(bufnr, config)
  local ft = utils.buf_get_option(bufnr, 'ft')
  if config and config.filetypes then
    for _, ft_check in ipairs(config.filetypes) do
      if ft_check == ft then
        return true
      end
    end
  end
  return ft == 'markdown'
end

-- Returns the marker of a fenced code block if one opens on this line.
---@param line string
---@return string?
local function opening_fence(line)
  local fence, info = string.match(line, '^ ? ? ?(```+)(.*)$')
  if fence then
    -- Otherwise it is inline code, like ```this```
    return not string.find(info, '`', 1, true) and fence or nil
  end
  return string.match(line, '^ ? ? ?(~~~+)')
end

-- The closing marker uses the same character and is at least as long.
---@param line string
---@param fence string
---@return boolean
local function closes_fence(line, fence)
  local marker = string.match(line, '^%s*(' .. string.sub(fence, 1, 1) .. '+)%s*$')
  return marker ~= nil and #marker >= #fence
end

-- Whether a list item, quote, table row or HTML block starts on this line. A
-- line of dashes below one of these is a horizontal rule, not a heading.
---@param line string
---@return boolean
local function starts_other_block(line)
  return string.find(line, '^%s*[-*+]%s') ~= nil
    or string.find(line, '^%s*%d+[.)]%s') ~= nil
    or string.find(line, '^%s*[>|]') ~= nil
    or string.find(line, '^%s*</?%a[^>]*>%s*$') ~= nil
end

-- Parses markdown files and returns a table of SymbolInformation[] which is
-- used by the plugin to show the outline.
---@return outline.ProviderSymbol[]
function M.handle_markdown()
  local lines = vim.api.nvim_buf_get_lines(0, 0, -1, false)
  local level_symbols = { { children = {} } }
  local max_level = 1
  local fence = nil ---@type string?
  local is_inside_comment = false
  local is_inside_other_block = false

  -- Skip YAML frontmatter
  local start_line = 1
  if lines[1] and string.match(lines[1], '^---%s*$') then
    for i = 2, #lines do
      if string.match(lines[i], '^---%s*$') or string.match(lines[i], '^%.%.%.%s*$') then
        start_line = i + 1
        break
      end
    end
  end

  for line, value in ipairs(lines) do
    if line < start_line then
      goto nextline
    end

    if fence then
      if closes_fence(value, fence) then
        fence = nil
      end
      goto nextline
    end

    if not is_inside_comment then
      is_inside_comment = string.find(value, '^ ? ? ?<!%-%-') ~= nil
    end
    if is_inside_comment then
      is_inside_comment = not string.find(value, '-->', 1, true)
      goto nextline
    end

    fence = opening_fence(value)
    if fence then
      is_inside_other_block = false
      goto nextline
    end

    local next_value = lines[line + 1]
    local is_empty_or_rule = string.find(value, '^[-=*_%s]*$') ~= nil

    local header, title = string.match(value, '^ ? ? ?(#+)%s+(.+)$')
    if header or is_empty_or_rule then
      is_inside_other_block = false
    elseif starts_other_block(value) then
      is_inside_other_block = true
    elseif next_value and not is_inside_other_block then
      if string.match(next_value, '^=+%s*$') then
        header = '#'
        title = value
      elseif string.match(next_value, '^-+%s*$') then
        header = '##'
        title = value
      end
    end
    if not header or not title then
      goto nextline
    end
    -- TODO: This is not needed and it works?
    -- if #header > 6 then
    --   goto nextline
    -- end

    local depth = #header + 1

    local parent
    for i = depth - 1, 1, -1 do
      if level_symbols[i] ~= nil then
        parent = level_symbols[i].children
        break
      end
    end

    for i = depth, max_level do
      if level_symbols[i] ~= nil then
        -- -1 for 0-index, -1 to not include current line
        -- TODO: This fix can be removed when we let highlight_hovered_item
        -- account for current column position in addition to the line
        level_symbols[i].selectionRange['end'].line = line - 2
        level_symbols[i].range['end'].line = line - 2
        level_symbols[i] = nil
      end
    end
    max_level = depth

    local entry = {
      kind = 15,
      name = title,
      selectionRange = {
        start = { character = 0, line = line - 1 },
        ['end'] = { character = 0, line = line - 1 },
      },
      range = {
        start = { character = 0, line = line - 1 },
        ['end'] = { character = 0, line = line - 1 },
      },
      children = {},
    }

    parent[#parent + 1] = entry
    level_symbols[depth] = entry
    ::nextline::
  end

  for i = 2, max_level do
    if level_symbols[i] ~= nil then
      level_symbols[i].selectionRange['end'].line = #lines
      level_symbols[i].range['end'].line = #lines
    end
  end

  return level_symbols[1].children
end

---@param on_symbols fun(symbols?:outline.ProviderSymbol[], opts?:table)
---@param opts table
function M.request_symbols(on_symbols, opts)
  on_symbols(M.handle_markdown(), opts)
end

return M
