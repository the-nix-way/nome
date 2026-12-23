-- disk: a Rex block that shows how full this Mac's disks are, and what fills
-- them.
--
-- For each APFS container, a bar for how much of it is used, coloured by how
-- full it is, then its volumes, largest first. APFS volumes share their
-- container's space, which is why df shows the same numbers for each of them.
-- Containers under 32 GB are left out: the Mac keeps small ones for its
-- firmware and recovery. The header has a sparkline of the free space since
-- the block opened, and a line says how much has been freed or used.
--
-- Enter on the Data volume opens the home folder, and Enter on a folder
-- opens it, three levels deep. The folders' sizes come from the disk-scan
-- launchd agent (nix/disk-scan.sh), which measures them hourly, and at once
-- when m asks it to: du takes over a minute on a full home folder, and a Lua
-- block does one thing at a time, so it can't measure them itself.
--
-- Keys: ↑ ↓ (or k j) move, enter (or → l) opens, ← (or h, backspace) goes
-- back, o shows the selection in Finder, m measures the folders again, c runs
-- heavy-cleanup in a terminal below, r refreshes, q closes.
--
-- init.lua declares it with rex.plugin, and the disk action opens it:
-- rex do disk. See prem/init.lua for what this follows of Rex's undocumented
-- Lua blocks. Also:
--
-- - A block runs one callback at a time, and draws between them.
-- - A command that a callback starts ends when the callback returns,
--   background jobs included, which is why the agent measures the folders.

local REFRESH_SECONDS = 10
local SMALLEST_CONTAINER = 32e9
local HISTORY = 60
local HOME = os.getenv("HOME")
local CACHE = (os.getenv("XDG_CACHE_HOME") or (HOME .. "/.cache")) .. "/rex-disk"
local AGENT = "org.nix-community.home.disk-scan"
local LOG = "/tmp/rex-disk.log"

local SELECTED_BG = "#1f2d3d"

-- The styles, on bg when it's given, for the selected row.
local function styles(bg)
  return {
    title = rex.tui.style { bold = true, bg = bg },
    text = rex.tui.style { bg = bg },
    strong = rex.tui.style { bold = true, bg = bg },
    dim = rex.tui.style { dim = true, bg = bg },
    accent = rex.tui.style { fg = "#58a6ff", bg = bg },
    folder = rex.tui.style { fg = "#a371f7", bg = bg },
    track = rex.tui.style { fg = "#3d444d", bg = bg },
    ok = rex.tui.style { fg = "#3fb950", bg = bg },
    warn = rex.tui.style { fg = "#d29922", bg = bg },
    full = rex.tui.style { fg = "#f85149", bold = true, bg = bg },
    error = rex.tui.style { fg = "#f85149", bg = bg },
  }
end
local style = styles(nil)
local selected = styles(SELECTED_BG)
local selected_fill = rex.tui.style { bg = SELECTED_BG }

-- Text --------------------------------------------------------------------

-- Bytes in decimal units, as Finder shows them.
local function size(bytes)
  local units = { "B", "KB", "MB", "GB", "TB", "PB" }
  local i = 1
  while math.abs(bytes) >= 1000 and i < #units do
    bytes = bytes / 1000
    i = i + 1
  end
  if i <= 2 then
    return string.format("%d %s", bytes, units[i])
  end
  return string.format(math.abs(bytes) >= 100 and "%.0f %s" or "%.1f %s", bytes, units[i])
end

-- text with spaces in front, to fill width cells.
local function right(text, width)
  return string.rep(" ", math.max(0, width - rex.text.width(text))) .. text
end

-- A path with the home folder written as ~.
local function short(path)
  if path == HOME then
    return "~"
  end
  if path:sub(1, #HOME + 1) == HOME .. "/" then
    return "~" .. path:sub(#HOME + 1)
  end
  return path
end

local function ago(epoch)
  local seconds = os.time() - epoch
  if seconds < 90 then
    return "just now"
  elseif seconds < 90 * 60 then
    return string.format("%d min ago", math.floor(seconds / 60 + 0.5))
  elseif seconds < 36 * 3600 then
    return string.format("%d h ago", math.floor(seconds / 3600 + 0.5))
  end
  return os.date("%b %d", epoch)
end

-- How full a container is, as a style.
local function fullness(fraction)
  if fraction >= 0.9 then
    return style.full
  elseif fraction >= 0.75 then
    return style.warn
  end
  return style.ok
end

-- A bar of width cells, filled to fraction in eighths of a cell, and the
-- track that fills the rest.
local EIGHTHS = { "▏", "▎", "▍", "▌", "▋", "▊", "▉" }
local function bar(fraction, width)
  fraction = math.max(0, math.min(1, fraction))
  local eighths = math.floor(fraction * width * 8 + 0.5)
  local full = math.floor(eighths / 8)
  local rest = eighths % 8
  local filled = string.rep("█", full) .. (rest > 0 and EIGHTHS[rest] or "")
  if filled == "" and fraction > 0 then
    filled = "▏"
  end
  return filled, string.rep("─", math.max(0, width - rex.text.width(filled)))
end

-- A sparkline of values, lowest to highest, over a range of at least span,
-- so that small changes stay small.
local SPARKS = { "▁", "▂", "▃", "▄", "▅", "▆", "▇", "█" }
local function sparkline(values, span)
  local low, high = math.huge, -math.huge
  for _, v in ipairs(values) do
    low = math.min(low, v)
    high = math.max(high, v)
  end
  local middle = (low + high) / 2
  low, high = math.min(low, middle - span / 2), math.max(high, middle + span / 2)
  local out = {}
  for _, v in ipairs(values) do
    out[#out + 1] = SPARKS[math.floor((v - low) / (high - low) * 7 + 0.5) + 1]
  end
  return table.concat(out)
end

-- Data --------------------------------------------------------------------

-- The APFS containers worth showing, from diskutil, or nil and why not.
local function containers()
  local list, err = rex.exec({ "/usr/sbin/diskutil", "apfs", "list", "-plist" }, { timeout = 10 })
  if not list then
    return nil, err
  end
  if not list.ok then
    return nil, "diskutil failed: " .. (list.stderr ~= "" and list.stderr or "exit " .. list.code)
  end
  local json, err2 = rex.exec(
    { "/usr/bin/plutil", "-convert", "json", "-o", "-", "-" },
    { stdin = list.stdout, timeout = 5 }
  )
  if not json or not json.ok then
    return nil, "plutil couldn't read diskutil's answer: " .. tostring(err2 or json.stderr)
  end
  local apfs = rex.json.decode(json.stdout)
  if not apfs or not apfs.Containers then
    return nil, "diskutil's answer has no containers"
  end
  local shown = {}
  for _, c in ipairs(apfs.Containers) do
    if c.CapacityCeiling >= SMALLEST_CONTAINER then
      local volumes, name = {}, c.ContainerReference
      for _, v in ipairs(c.Volumes or {}) do
        local roles = {}
        for _, role in ipairs(v.Roles or {}) do
          roles[role] = true
        end
        if roles.System then
          name = v.Name
        end
        volumes[#volumes + 1] = { name = v.Name, used = v.CapacityInUse or 0, data = roles.Data or false }
      end
      table.sort(volumes, function(a, b)
        return a.used > b.used
      end)
      shown[#shown + 1] = {
        id = c.ContainerReference,
        name = name,
        capacity = c.CapacityCeiling,
        free = c.CapacityFree,
        volumes = volumes,
      }
    end
  end
  return shown
end

-- The first line of a file, or nil.
local function first_line(path)
  local f = io.open(path)
  if not f then
    return nil
  end
  local line = f:read("*l")
  f:close()
  return line
end

-- Reads the agent's measurements into self.cache.folders when they're new:
-- each folder's size, and its subfolders, largest first.
local function load_folders(self)
  local file = CACHE .. "/home.tsv"
  local started = first_line(CACHE .. "/scanning")
  self.state.scanning = started and tonumber(started) or nil
  local header = first_line(file)
  local measured = header and tonumber(header:match("^# measured (%d+)"))
  if not measured or (measured == self.state.measured and self.cache.folders) then
    return
  end
  local f = io.open(file)
  if not f then
    return
  end

  local folders = {}
  f:read("*l")
  for line in f:lines() do
    local kib, path = line:match("^(%d+)\t(.+)$")
    if kib then
      local folder = folders[path] or { children = {} }
      folder.size = tonumber(kib) * 1024
      folders[path] = folder
      local parent = path:match("^(.*)/[^/]+$")
      if parent and path ~= HOME then
        folders[parent] = folders[parent] or { children = {} }
        table.insert(folders[parent].children, path)
      end
    end
  end
  f:close()
  for _, folder in pairs(folders) do
    table.sort(folder.children, function(a, b)
      return (folders[a].size or 0) > (folders[b].size or 0)
    end)
  end
  self.cache.folders = folders
  self.state.measured = measured
end

local function refresh(self)
  local found, err = containers()
  self.state.error = err
  if found then
    self.state.containers = found
    self.state.first_free = self.state.first_free or {}
    for _, c in ipairs(found) do
      self.state.first_free[c.id] = self.state.first_free[c.id] or c.free
    end
    local history = self.state.history or {}
    history[#history + 1] = found[1] and found[1].free or 0
    while #history > HISTORY do
      table.remove(history, 1)
    end
    self.state.history = history
    self.state.updated = os.date("%H:%M:%S")
    self.state.opened = self.state.opened or os.date("%H:%M")
  end
  load_folders(self)
end

-- Moving around ------------------------------------------------------------

-- The rows of the current view: volumes, or the open folder's subfolders.
local function rows(self)
  if self.state.path then
    local folder = self.cache.folders and self.cache.folders[self.state.path]
    return folder and folder.children or {}
  end
  local out = {}
  for _, c in ipairs(self.state.containers or {}) do
    for _, v in ipairs(c.volumes) do
      out[#out + 1] = v
    end
  end
  return out
end

-- The selected row's index in the current view, and the view's key.
local function cursor(self)
  local key = self.state.path or "volumes"
  self.state.cursors = self.state.cursors or {}
  return self.state.cursors[key] or 1, key
end

local function move(self, by)
  local at, key = cursor(self)
  local count = #rows(self)
  if count > 0 then
    self.state.cursors[key] = math.max(1, math.min(count, at + by))
  end
end

local function open(self)
  local row = rows(self)[cursor(self)]
  if not row then
    return
  end
  if not self.state.path then
    if row.data then
      self.state.path = HOME
      self.state.notice = nil
    else
      self.state.notice = "Only the Data volume, which holds your home folder, opens"
    end
    return
  end
  local folder = self.cache.folders[row]
  if folder and #folder.children > 0 then
    self.state.path = row
    self.state.notice = nil
  else
    self.state.notice = short(row) .. " has no subfolders measured. The agent goes three levels deep."
  end
end

local function back(self)
  self.state.notice = nil
  if self.state.path == HOME then
    self.state.path = nil
  elseif self.state.path then
    self.state.path = self.state.path:match("^(.*)/[^/]+$")
  end
end

local function reveal(self)
  local path = self.state.path and rows(self)[cursor(self)] or HOME
  rex.exec({ "/usr/bin/open", "-R", path }, { timeout = 5 })
end

-- Asks the disk-scan agent to measure the folders now.
local function measure(self)
  local uid = rex.exec({ "/usr/bin/id", "-u" }, { timeout = 5 })
  local r = uid and uid.ok and rex.exec({
    "/bin/launchctl",
    "kickstart",
    "gui/" .. uid.stdout:gsub("%s+", "") .. "/" .. AGENT,
  }, { timeout = 5 })
  if r and r.ok then
    self.state.notice = nil
    self.state.scanning = self.state.scanning or os.time()
  else
    self.state.notice = "Couldn't start the disk-scan agent. Is it installed?"
  end
end

-- Runs heavy-cleanup in a terminal below this block. It takes minutes, so it
-- can't run here, and the rex CLI fails when a block calls it, so this asks
-- the session for the terminal itself. The terminal stays open afterwards, to
-- show what was freed, and this block's free space and sparkline follow along
-- as it runs. A failure's whole message goes to LOG, since the notice is one
-- line.
local function cleanup(self)
  local args = {
    direction = "vertical",
    side = "after",
    ratio = 0.4,
    focus = true,
    layout = rex.layout.block {
      flavor = "com.superlogical.terminal.shell",
      label = "heavy-cleanup",
      options = {
        command = { "heavy-cleanup" },
        exit = { on_completion = false },
      },
    },
  }
  -- Splits this block when it knows its ID, or else the focused block, which
  -- is this one, since a key reached it.
  local _, id = pcall(function()
    return self.id or self.block_id
  end)
  if type(id) == "string" then
    args.anchor_id = id
  end
  -- Not in pcall: Rex refuses API calls made inside one.
  local _, err = rex.session.new_split(args)
  if err == nil then
    self.state.notice = nil
    return
  end
  local why = tostring(err)
  local log = io.open(LOG, "a")
  if log then
    log:write(os.date("%Y-%m-%d %H:%M:%S "), "heavy-cleanup: ", why, "\n")
    log:close()
  end
  self.state.notice = "Couldn't open a terminal for heavy-cleanup (see " .. LOG .. "): " .. why
end

-- Drawing ------------------------------------------------------------------

-- Row y of frame, as a frame of its own.
local function row_of(frame, y)
  local _, below = frame:cut_top(y - 1)
  return (below:cut_top(1))
end

local function draw_container(self, frame, y, c)
  local used = c.capacity - c.free
  local fraction = used / c.capacity
  local look = fullness(fraction)
  local width = frame.width - 2

  frame:print(2, y, style.title(c.name))
  frame:print_right(y, look(size(c.free) .. " free "))
  y = y + 1
  frame:print(2, y, style.dim(size(used) .. " used of " .. size(c.capacity)))
  local change = c.free - (self.state.first_free[c.id] or c.free)
  if math.abs(change) >= 10e6 then
    local verb = change > 0 and "freed" or "used"
    frame:print_right(y, style.dim(size(math.abs(change)) .. " " .. verb .. " since " .. self.state.opened .. " "))
  end
  y = y + 1

  local percent = string.format(" %d%%", math.floor(fraction * 100 + 0.5))
  local filled, track = bar(fraction, width - #percent)
  frame:print(2, y, look(filled))
  frame:print(2 + rex.text.width(filled), y, style.track(track))
  frame:print(2 + width - #percent, y, look(percent))
  return y + 2
end

-- One row of a list: a name, a size and a bar in colour, highlighted when
-- it's selected, with › when it opens.
local function draw_row(frame, y, row)
  local s = row.selected and selected or style
  if row.selected then
    row_of(frame, y):fill(selected_fill)
    frame:print(1, y, s.accent("▌"))
  end
  local name_width = math.min(30, math.floor(frame.width * 0.4))
  local size_width = 10
  local bar_width = frame.width - name_width - size_width - 4
  local name = rex.text.truncate(row.name, name_width - 5)
  frame:print(3, y, (row.selected and s.strong or s.text)(name))
  if row.opens then
    frame:print(4 + rex.text.width(name), y, s.dim("›"))
  end
  frame:print(2 + name_width, y, s.dim(right(size(row.bytes), size_width - 1)))
  if bar_width > 4 then
    frame:print(2 + name_width + size_width, y, s[row.colour]((bar(row.fraction, bar_width))))
  end
end

-- Draws list from row y, keeping the selected row in view.
local function draw_list(self, frame, y, list, describe)
  local at, key = cursor(self)
  at = math.max(1, math.min(at, #list))
  if #list > 0 then
    self.state.cursors[key] = at
  end
  local room = frame.height - y + 1
  if room < 1 then
    return
  end
  local first = math.max(1, math.min(at - math.floor(room / 2), #list - room + 1))
  for i = first, math.min(#list, first + room - 1) do
    local row = describe(list[i])
    row.selected = i == at
    draw_row(frame, y, row)
    y = y + 1
  end
end

local function draw_volumes(self, frame, y)
  local capacity = (self.state.containers[1] or {}).capacity or 1
  draw_list(self, frame, y, rows(self), function(v)
    return { name = v.name, bytes = v.used, fraction = v.used / capacity, colour = "accent", opens = v.data }
  end)
end

local function draw_folders(self, frame, y)
  local folders = self.cache.folders or {}
  local here = folders[self.state.path]
  frame:print(2, y, style.title(short(self.state.path)))
  if here then
    frame:print(4 + rex.text.width(short(self.state.path)), y, style.dim(size(here.size)))
  end
  if self.state.scanning then
    frame:print_right(y, style.warn("measuring " .. SPARKS[(os.time() % 8) + 1] .. " "))
  elseif self.state.measured then
    frame:print_right(y, style.dim("measured " .. ago(self.state.measured) .. " "))
  end
  y = y + 2
  if not here then
    frame:print(3, y, style.dim(self.state.scanning and "Measuring your home folder. This takes a minute or two."
      or "Not measured yet. Press m to measure your home folder."))
    return
  end
  draw_list(self, frame, y, here.children, function(path)
    local folder = folders[path]
    return {
      name = path:match("[^/]+$"),
      bytes = folder.size or 0,
      fraction = (folder.size or 0) / math.max(here.size, 1),
      colour = "folder",
      opens = #folder.children > 0,
    }
  end)
end

local function hints(self)
  if self.state.path then
    return {
      { key = "↑↓", label = "move" },
      { key = "enter", label = "open" },
      { key = "←", label = "back" },
      { key = "o", label = "Finder" },
      { key = "m", label = "measure" },
      { key = "c", label = "clean up" },
      { key = "q", label = "close" },
    }
  end
  return {
    { key = "↑↓", label = "move" },
    { key = "enter", label = "folders" },
    { key = "m", label = "measure" },
    { key = "c", label = "clean up" },
    { key = "r", label = "refresh" },
    { key = "q", label = "close" },
  }
end

-- The block ------------------------------------------------------------------

local function up(self)
  move(self, -1)
end
local function down(self)
  move(self, 1)
end

rex.block_type {
  name = "dev.nome.disk",
  title = "Disk",
  description = "How full this Mac's disks are, and what fills them",

  create = function(self)
    refresh(self)
    self:every(REFRESH_SECONDS, function()
      refresh(self)
    end)
    -- Notices a measurement starting and ending within a second. It reads
    -- only the files' first lines unless there's a new measurement.
    self:every(1, function()
      load_folders(self)
    end)
  end,

  keys = {
    up = up,
    k = up,
    down = down,
    j = down,
    enter = open,
    right = open,
    l = open,
    left = back,
    h = back,
    backspace = back,
    o = reveal,
    m = measure,
    c = cleanup,
    r = refresh,
    q = function(self)
      self:close()
    end,
  },

  draw = function(self, frame)
    local header, rest = frame:cut_top(2)
    local body, footer = rest:cut_bottom(1)

    header:print(2, 1, style.title("Disk"))
    local history = self.state.history or {}
    if #history > 1 then
      local width = math.min(#history, math.max(0, header.width - 30))
      local shown = { unpack(history, #history - width + 1) }
      header:print(8, 1, style.accent(sparkline(shown, 1e9)))
      header:print(9 + width, 1, style.dim("free"))
    end
    if self.state.updated then
      header:print_right(1, style.dim(self.state.updated .. " "))
    end
    footer:hints(hints(self))

    local y = 1
    if self.state.error then
      body:print(2, y, style.error(rex.text.truncate(self.state.error, body.width - 3)))
      y = y + 2
    end
    for _, c in ipairs(self.state.containers or {}) do
      y = draw_container(self, body, y, c)
    end
    if self.state.notice then
      body:print(2, y - 1, style.warn(rex.text.truncate(self.state.notice, body.width - 3)))
    end
    if self.state.path then
      draw_folders(self, body, y)
    else
      draw_volumes(self, body, y)
    end
  end,
}
