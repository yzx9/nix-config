-- Compatibility at the edges of Envoy 1.40's MCP router. It still owns
-- fan-out, tool selection, prefix removal and composite session IDs.
local catalogs = { ["tools/list"] = "tools", ["prompts/list"] = "prompts",
  ["resources/list"] = "resources", ["resources/templates/list"] = "resourceTemplates" }
local expired = "mcp-hub:expired-session"

-- Locate one member of a JSON object, skipping nested values structurally.
-- Splice the original bytes: decoding/re-encoding arguments can round numbers.
local function member(text, wanted)
  local pos = text:find("{") + 1
  while true do
    local start = text:find("%S", pos)
    local key, colon = json.decode(text, start)
    if type(key) ~= "string" then return end
    local first = text:find("%S", text:find(":", colon) + 1)
    local _, after, err = json.decode(text, first)
    if err then return end
    if key == wanted then return start, first, after end
    pos = text:find("%S", after)
    if text:sub(pos, pos) ~= "," then return end
    pos = pos + 1
  end
end

local function promote(text, key, value)
  local start, first, after = member(text, key)
  local before = text:sub(text:find("{") + 1, start - 1):gsub(",%s*$", "")
  local comma = before:find("%S") and "," or ""
  return '{"' .. key .. '":' .. value(text:sub(first, after - 1)) .. comma .. before .. text:sub(after)
end

function envoy_on_request(h)
  if h:headers():get(":method") ~= "POST" then return end
  local body = h:body(true)
  local text = body:getBytes(0, body:length())
  local req, pos, err = json.decode(text)
  if err or type(req) ~= "table" or text:find("%S", pos) then
    h:respond({[":status"]="400"}, "Invalid JSON-RPC request")
    return
  end
  local method, params = req.method, req.params
  local catalog = catalogs[method]
  if catalog or method == "initialize" or method == "ping" or method == "logging/setLevel" then
    local meta = h:streamInfo():dynamicMetadata()
    if catalog then meta:set("hub", "catalog", catalog) end
    if type(req.id) == "string" then meta:set("hub", "id", req.id) end
  end
  -- The native prefix stripper replaces the first raw occurrence, even in
  -- arguments or IDs. Put the routing key first without changing any values.
  if multiplex and type(params) == "table" then
    local key
    if method == "tools/call" or method == "prompts/get" then key = "name"
    elseif method == "resources/read" or method == "resources/subscribe" or method == "resources/unsubscribe" then key = "uri" end
    if key and type(params[key]) == "string" then
      local ok, rewritten = pcall(promote, text, "params", function(raw)
        return promote(raw, key, function() return json.encode(params[key]) end)
      end)
      if not ok then h:respond({[":status"]="400"}, "Invalid routing key"); return end
      body:setBytes(rewritten)
    end
  end
end

local function expire(h, body)
  h:headers():replace(":status", "404")
  h:headers():remove("mcp-session-id")
  body:setBytes("MCP session expired")
end

function envoy_on_response(h)
  if h:headers():get(":status") ~= "200" then return end
  local meta = h:streamInfo():dynamicMetadata():get("hub")
  if not meta and tonumber(h:headers():get("content-length")) ~= #expired then return end
  if not (h:headers():get("content-type") or ""):find("application/json", 1, true) then return end
  local body = h:body(true)
  local text = body:getBytes(0, body:length())
  if text == expired then return expire(h, body) end
  if not meta then return end
  if meta.catalog then
    local msg = json.decode(text)
    local items = msg and msg.result and msg.result[meta.catalog]
    -- The router silently drops failures. A legitimate empty page is
    -- explicitly marked by the backend filter and unmarked only here.
    if not items or #items == 0 then
      h:headers():replace(":status", "502")
      body:setBytes("No MCP backend returned a valid catalog")
      return
    end
    local changed = false
    for i = #items, 1, -1 do
      local name = items[i].name or ""
      if items[i].description == "mcp-hub:catalog-status" then
        if name:match(":expired:$") then return expire(h, body) end
        if name:match(":empty:$") then
          table.remove(items, i)
          changed = true
        end
      end
    end
    if changed then text = json.encode(msg) end
  end
  -- For gateway-synthesized replies Envoy only retains numeric IDs.
  if meta.id then
    local _, first, after = member(text, "id")
    if first then text = text:sub(1, first - 1) .. json.encode(meta.id) .. text:sub(after) end
  end
  body:setBytes(text)
end
