-- Rex config: https://superlogical.com

local terminal = "com.superlogical.terminal"

-- The working directory of a block's foreground process, or nil if Rex can't tell
local function block_cwd(block_id)
  if block_id == nil then return nil end
  local ok, process = pcall(rex.block.call, terminal, "process", { block_id = block_id })
  return ok and process and process.foreground and process.foreground.cwd or nil
end

-- Open a tab in the focused terminal's directory, then offer to name it.
-- Submitting an empty name or pressing Escape leaves it to the automatic name.
rex.action{
  name = "new_tab",
  title = "New Named Tab…",
  description = "Open a new tab and ask for its name",
  run = function(ctx)
    local window, err = rex.session.new_window{
      layout = rex.layout.block{
        flavor = terminal .. ".shell",
        options = { cwd = block_cwd(ctx.block_id) },
      },
    }
    if err ~= nil then error(err, 0) end

    -- Prompts need Rex 0.1.0-preview.21 or later; on older servers this is a plain new tab
    if rex.ui == nil then return end

    local name = rex.ui.input{
      title = "Name this tab",
      placeholder = "Return or Escape to name it after its directory",
      confirm = "Name tab",
    }
    name = name and name:match("^%s*(.-)%s*$")
    if name == nil or name == "" then return end

    local _, label_err = rex.session.set_window_label{
      window_id = window.window_id,
      label = name,
    }
    if label_err ~= nil then error(label_err, 0) end
  end,
}

rex.bind("cmd+t", "new_tab")

-- Ask for a new label, trimmed. Returns nil on Escape; an empty string resets
-- the label to Rex's default.
local function prompt_label(title)
  if rex.ui == nil then return nil end
  local name = rex.ui.input{
    title = title,
    placeholder = "Leave empty to name it after its directory",
    confirm = "Rename",
  }
  return name and name:match("^%s*(.-)%s*$")
end

-- The window (tab) that holds a block, or else the session's active window.
-- Actions only get ctx.block_id, so look it up in the session view.
local function window_of(block_id)
  local view = rex.session.view{}
  for _, window in ipairs(view.windows) do
    for _, layer in ipairs(window.layers) do
      for _, block in ipairs(layer.blocks) do
        if block.block_id == block_id then return window.window_id end
      end
    end
  end
  return view.active_window_id
end

rex.action{
  name = "rename_tab",
  title = "Rename Tab…",
  description = "Rename the focused tab",
  run = function(ctx)
    local name = prompt_label("Rename this tab")
    if name == nil then return end
    local _, err = rex.session.set_window_label{
      window_id = window_of(ctx.block_id),
      label = name,
    }
    if err ~= nil then error(err, 0) end
  end,
}

rex.action{
  name = "rename_pane",
  title = "Rename Pane…",
  description = "Rename the focused pane",
  run = function(ctx)
    local name = prompt_label("Rename this pane")
    if name == nil then return end
    local _, err = rex.session.set_block_label{
      block_id = ctx.block_id,
      label = name,
    }
    if err ~= nil then error(err, 0) end
  end,
}

rex.bind("cmd+shift+r", "rename_tab")
rex.bind("cmd+r", "rename_pane")

-- Rex binds cmd+1 to cmd+9 to tabs 1-9 itself. The free cmd+letter keys, in
-- alphabetical order, carry on from tab 10. Letters that macOS, text editing,
-- Rex or this file already use on cmd are skipped.
local reserved = {
  a = true, -- select all
  c = true, -- copy
  d = true, -- split pane
  f = true, -- find
  g = true, -- find next
  h = true, -- hide (macOS)
  k = true, -- clear or session picker
  m = true, -- minimize (macOS)
  n = true, -- new window
  p = true, -- command palette
  q = true, -- quit (macOS)
  r = true, -- rename_pane
  t = true, -- new_tab
  v = true, -- paste
  w = true, -- close tab
  x = true, -- cut
  z = true, -- undo
}

local index = 10
for byte = string.byte("a"), string.byte("z") do
  local letter = string.char(byte)
  if not reserved[letter] then
    rex.bind("cmd+" .. letter, "client.tab.goto", { index = index })
    index = index + 1
  end
end


-- Blocks of my own, each a Lua module that Home Manager links next to this
-- file and a plugin of its own, so that one failing doesn't take the other
-- with it. Each has an action that opens it: prem beside the focused block,
-- disk as a pop-up.
rex.plugin { name = "prem", module = "prem" }
rex.plugin { name = "disk", module = "disk" }
-- A progress toast for long-running scripts; rex-toast-demo opens one
rex.plugin { name = "toast", module = "toast" }

local function open_block(ctx, flavor)
  local layout = rex.layout.block { flavor = flavor }
  local _, err
  if ctx.block_id then
    _, err = rex.session.new_split {
      anchor_id = ctx.block_id,
      direction = "horizontal",
      side = "after",
      ratio = 0.55,
      layout = layout,
      focus = true,
    }
  else
    _, err = rex.session.new_window { layout = layout }
  end
  if err ~= nil then error(err, 0) end
end

-- Opens a block as a pop-up: a floating layer in the middle of the active
-- window, with focus, so q closes it and goes back to where you were. If one
-- of flavor is already floating, it's focused rather than opened twice.
local POPUP_BOUNDS = { 0.12, 0.08, 0.76, 0.84 }
local function open_popup(flavor)
  local view = rex.session.view {}
  for _, window in ipairs(view.windows) do
    for _, layer in ipairs(window.layers) do
      if layer.kind ~= "tiled" then
        for _, block in ipairs(layer.blocks) do
          if block.flavor == flavor then
            local _, err = rex.session.focus_block { block_id = block.block_id }
            if err ~= nil then error(err, 0) end
            return
          end
        end
      end
    end
  end

  local layout = rex.layout.block { flavor = flavor }
  local _, err = rex.session.new_layer { bounds = POPUP_BOUNDS, layout = layout, focus = true }
  -- A session with no window has nowhere to float a layer
  if err ~= nil and #view.windows == 0 then
    _, err = rex.session.new_window { layout = layout }
  end
  if err ~= nil then error(err, 0) end
end

-- rex do prem: Prem's services, live
rex.action {
  name = "prem",
  title = "Prem Services",
  description = "Show Prem's services beside the focused block",
  run = function(ctx) open_block(ctx, "dev.prem.services") end,
}

-- rex do disk: how full the disks are, and what fills them
rex.action {
  name = "disk",
  title = "Disk Usage",
  description = "Show how full this Mac's disks are in a pop-up",
  run = function() open_popup("dev.nome.disk") end,
}
