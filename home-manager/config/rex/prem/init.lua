-- prem: a Rex block that shows Prem's services as they are now.
--
-- One row per cluster: how many of its instances take traffic, each instance
-- with whether it's up, down or drained, and the cluster's rate limit. It
-- asks the MCP server on Prem's admin port, SERVER, every two seconds.
--
-- init.lua declares it with rex.plugin, and the prem action opens it:
-- rex do prem. Keys: r refreshes now, o opens Prem's admin page, q closes
-- the block.
--
-- Rex's Lua blocks aren't documented yet (Rex Server 1.1.0-preview.2), so
-- this follows what that version does:
--
-- - Commands can't run in draw, only in callbacks such as create and keys.
-- - Timers belong to the block, as self:every, and stop when it closes.
-- - Frames count columns and rows from 1.
-- - frame:cut_top(n) returns the top n rows and the rest, and
--   frame:cut_bottom(n) the rest and the bottom n rows, leaving frame as it
--   was.

local SERVER = "http://127.0.0.1:6189"
local REFRESH_SECONDS = 2

local style = {
  title = rex.tui.style { bold = true },
  dim = rex.tui.style { dim = true },
  up = rex.tui.style { fg = "#3fb950" },
  down = rex.tui.style { fg = "#f85149", bold = true },
  drained = rex.tui.style { fg = "#d29922" },
  error = rex.tui.style { fg = "#f85149" },
}

-- Calls one of Prem's MCP tools, and returns its structured result, or nil
-- and why not.
local function call_tool(server, tool)
  local body = rex.json.encode {
    jsonrpc = "2.0",
    id = 1,
    method = "tools/call",
    params = { name = tool, arguments = {} },
  }
  local r, err = rex.exec({
    "curl", "-s", "-m", "2",
    "-H", "Content-Type: application/json",
    "--data-binary", body,
    server .. "/mcp",
  }, { timeout = 3 })
  if not r then
    return nil, err
  end
  if not r.ok then
    return nil, "Prem isn't answering at " .. server
  end
  local reply = rex.json.decode(r.stdout)
  if not reply or not reply.result then
    return nil, "Prem's answer isn't MCP. Is " .. server .. " Prem's admin port?"
  end
  if reply.result.isError then
    return nil, reply.result.content[1].text
  end
  return reply.result.structuredContent
end

local function refresh(self)
  local services, err = call_tool(SERVER, "list_services")
  self.state.error = err
  if services then
    self.state.clusters = services.clusters
    local limits = call_tool(SERVER, "get_rate_limits")
    self.state.limits = {}
    for _, l in ipairs((limits and limits.limits) or {}) do
      self.state.limits[l.cluster] = l.limit
    end
    self.state.updated = os.date("%H:%M:%S")
  end
end

-- How an instance looks: its symbol and style.
local function look(instance)
  if instance.drained then
    return "◐", style.drained
  elseif instance.up then
    return "●", style.up
  else
    return "○", style.down
  end
end

local function draw_cluster(frame, y, cluster, limit)
  local serving = 0
  for _, i in ipairs(cluster.instances) do
    if i.up and not i.drained then
      serving = serving + 1
    end
  end
  local count = string.format("%d/%d", serving, #cluster.instances)
  local count_style = (serving == 0 and #cluster.instances > 0) and style.down or nil
  frame:print(2, y, rex.text.truncate(cluster.name, 20))
  frame:print(23, y, count_style and count_style(count) or count)

  local x = 30
  if #cluster.instances == 0 then
    frame:print(x, y, style.dim("no instances"))
  end
  for _, i in ipairs(cluster.instances) do
    local symbol, s = look(i)
    local port = i.addr:match(":(%d+)$") or i.addr
    local text = symbol .. " " .. port
    if x + rex.text.width(text) >= frame.width - 8 then
      frame:print(x, y, style.dim("…"))
      break
    end
    frame:print(x, y, s(text))
    x = x + rex.text.width(text) + 2
  end
  if limit then
    frame:print_right(y, style.dim(limit .. " "))
  end
end

rex.block_type {
  name = "dev.prem.services",
  title = "Prem services",
  description = "Prem's clusters and their instances, as they are now",

  create = function(self)
    refresh(self)
    self:every(REFRESH_SECONDS, function()
      refresh(self)
    end)
  end,

  keys = {
    r = function(self)
      refresh(self)
    end,
    o = function(self)
      rex.exec({ "/usr/bin/open", SERVER .. "/admin" }, { timeout = 5 })
    end,
    q = function(self)
      self:close()
    end,
  },

  draw = function(self, frame)
    local header, rest = frame:cut_top(2)
    local body, footer = rest:cut_bottom(1)

    header:print(2, 1, style.title("Prem"))
    header:print(7, 1, style.dim(SERVER))
    if self.state.updated then
      header:print_right(1, style.dim(self.state.updated .. " "))
    end

    footer:hints {
      { key = "r", label = "refresh" },
      { key = "o", label = "admin page" },
      { key = "q", label = "close" },
    }

    local y = 1
    if self.state.error then
      body:print(2, y, style.error(rex.text.truncate(self.state.error, body.width - 3)))
      y = y + 2
    end
    for _, cluster in ipairs(self.state.clusters or {}) do
      if y > body.height then
        break
      end
      draw_cluster(body, y, cluster, (self.state.limits or {})[cluster.name])
      y = y + 1
    end
  end,
}
