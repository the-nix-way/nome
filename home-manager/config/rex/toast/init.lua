-- toast: a small Rex block that shows how far a long-running script has got.
--
-- A script writes its progress to STATE as JSON, then opens this block in a
-- floating layer; rex-toast-demo (home-manager/bin.nix) is an example. The
-- fields:
--
--   title    what is running, such as "Example task"
--   percent  0 to 100
--   done     true once it's finished
--   updated  when the script last wrote, in seconds since the epoch
--
-- The block reads STATE four times a second. When done is true it shows a
-- green check mark, and closes 5 seconds later. If the script stops writing
-- without finishing, the block says so rather than sitting at its last
-- percentage. q closes it at any time.
--
-- Its flavor's first two parts name its creator, which no other plugin can
-- share, so it isn't dev.nome.* like the disk block.
--
-- There's one STATE, so one toast at a time. init.lua declares this with
-- rex.plugin. See prem/init.lua for what this follows of Rex's undocumented
-- Lua blocks.

local HOME = os.getenv("HOME")
local STATE = (os.getenv("XDG_CACHE_HOME") or (HOME .. "/.cache")) .. "/rex-toast/state.json"
local POLL_SECONDS = 0.25
local CLOSE_AFTER_SECONDS = 5
local STALE_SECONDS = 10

local style = {
  title = rex.tui.style { bold = true },
  dim = rex.tui.style { dim = true },
  accent = rex.tui.style { fg = "#7aa2f7" },
  track = rex.tui.style { fg = "#3b4261" },
  done = rex.tui.style { fg = "#9ece6a", bold = true },
  warn = rex.tui.style { fg = "#e0af68" },
}

local SPINNER = { "⠋", "⠙", "⠹", "⠸", "⠼", "⠴", "⠦", "⠧", "⠇", "⠏" }
local EIGHTHS = { "▏", "▎", "▍", "▌", "▋", "▊", "▉" }

-- A bar of width cells, filled to fraction in eighths of a cell, and the
-- track that fills the rest.
local function bar(fraction, width)
  fraction = math.max(0, math.min(1, fraction))
  local eighths = math.floor(fraction * width * 8 + 0.5)
  local full = math.floor(eighths / 8)
  local rest = eighths % 8
  local filled = string.rep("█", full) .. (rest > 0 and EIGHTHS[rest] or "")
  return filled, string.rep("─", math.max(0, width - rex.text.width(filled)))
end

local function read_state(self)
  local f = io.open(STATE)
  if not f then
    return
  end
  local text = f:read("*a")
  f:close()
  local state = rex.json.decode(text)
  if type(state) ~= "table" then
    return
  end
  self.state.title = state.title or "Working"
  self.state.percent = tonumber(state.percent) or 0
  self.state.updated = tonumber(state.updated)
  if state.done and not self.state.done then
    self.state.done = true
    self.state.percent = 100
    self:after(CLOSE_AFTER_SECONDS, function()
      self:close()
    end)
  end
end

local function tick(self)
  self.state.frame = (self.state.frame or 0) + 1
  if not self.state.done then
    read_state(self)
  end
end

rex.block_type {
  name = "dev.toast.progress",
  title = "Toast",
  description = "Shows how far a long-running script has got",

  create = function(self)
    read_state(self)
    self:every(POLL_SECONDS, function()
      tick(self)
    end)
  end,

  keys = {
    q = function(self)
      self:close()
    end,
  },

  draw = function(self, frame)
    local title = self.state.title or "Waiting"
    local percent = self.state.percent or 0

    if self.state.done then
      -- Styled text can't be joined with .., so each piece is printed on its own.
      frame:print(2, 1, style.done("✓"))
      frame:print(4, 1, style.title(rex.text.truncate(title, frame.width - 6)))
      frame:print(2, 2, style.done("Done"))
      return
    end

    local stale = self.state.updated and os.time() - self.state.updated > STALE_SECONDS
    local mark = stale and style.warn("!")
      or style.accent(SPINNER[(self.state.frame or 0) % #SPINNER + 1])
    local label = string.format("%d%%", math.floor(percent + 0.5))
    frame:print(2, 1, mark)
    frame:print(4, 1, style.title(rex.text.truncate(title, frame.width - 8 - #label)))
    frame:print_right(1, style.dim(label .. " "))

    if stale then
      frame:print(2, 2, style.warn("No progress for a while. Did the script stop?"))
      return
    end
    local filled, track = bar(percent / 100, frame.width - 3)
    frame:print(2, 2, style.accent(filled))
    frame:print(2 + rex.text.width(filled), 2, style.track(track))
  end,
}
