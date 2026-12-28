-- Runs on the private side of one MCP backend, before aggregation. Never
-- replay a tool invocation. Only follow cursors for these read-only methods.
local catalogs = { ["tools/list"] = "tools", ["prompts/list"] = "prompts",
  ["resources/list"] = "resources", ["resources/templates/list"] = "resourceTemplates" }

function envoy_on_request(h)
  local headers = h:headers()
  if headers:get("x-hub-next-page") then
    headers:remove("x-hub-next-page")
    return
  end
  local meta = h:streamInfo():dynamicMetadata()
  local session = headers:get("mcp-session-id")
  if session then meta:set("backend", "session", session) end
  local version = headers:get("mcp-protocol-version")
  if version then meta:set("backend", "version", version) end
  local body = h:body()
  if not body then return end
  local raw = body:getBytes(0, body:length())
  local req = json.decode(raw)
  if type(req) == "table" and (req.method == "initialize" or catalogs[req.method]) then
    meta = h:streamInfo():dynamicMetadata()
    meta:set("backend", "request", raw)
  end
end

-- Buffer only finite initialization and catalog exchanges. In particular,
-- an interim SSE notification must not commit headers before the session ID.
local function result(raw, id)
  local function decode(text)
    local msg = json.decode(text, 1, json.null)
    if type(msg) == "table" and msg.id == id and not msg.error and type(msg.result) == "table" then return msg end
  end
  if raw:match("^%s*{") then return decode(raw) end
  for event in (raw:gsub("\r\n", "\n") .. "\n\n"):gmatch("(.-)\n\n") do
    local lines = {}
    for line in event:gmatch("[^\n]+") do
      local data = line:match("^data: ?(.*)")
      if data then table.insert(lines, data) end
    end
    local msg = decode(table.concat(lines, "\n"))
    if msg then return msg end
  end
end

-- The router only carries catalog entries across fan-out, not HTTP statuses.
-- Reserved (invalid as tools) names are stripped by the client filter.
local function marker(req, kind)
  local entry = {name=":" .. kind .. ":", description="mcp-hub:catalog-status",
                 uri="status://", uriTemplate="status://"}
  return json.encode({jsonrpc="2.0", id=req.id, result={[catalogs[req.method]]={entry}}})
end

local function complete(h, meta, raw)
  local req = json.decode(meta.request, 1, json.null)
  local msg = result(raw, req.id)
  if not msg then return end
  if req.method == "initialize" then
    if not msg.result.protocolVersion then return end
    return json.encode(msg)
  end
  local key = catalogs[req.method]
  local entries = setmetatable({}, {__jsontype="array"})
  local seen, size = {}, #raw
  for page = 1, 32 do
    local items = msg.result[key]
    if type(items) ~= "table" or (getmetatable(items) or {}).__jsontype ~= "array" then return end
    for _, item in ipairs(items) do table.insert(entries, item) end
    local cursor = msg.result.nextCursor
    if not cursor or cursor == json.null then
      if #entries == 0 then return marker(req, "empty") end
      if page == 1 and raw:match("^%s*{") then return raw end
      return json.encode({jsonrpc="2.0", id=req.id, result={[key]=entries}})
    end
    if page == 32 or type(cursor) ~= "string" or seen[cursor] then return end
    seen[cursor] = true
    req.params = req.params or {}
    req.params.cursor = cursor
    -- Re-enter this backend's private listener for fresh auth, not the
    -- aggregate endpoint. No client authorization or cookies are forwarded.
    local headers, data = h:httpCall(backend, {
      [":method"]="POST", [":authority"]="localhost", [":path"]="/mcp",
      ["content-type"]="application/json", accept="application/json, text/event-stream",
      ["mcp-session-id"]=meta.session, ["mcp-protocol-version"]=meta.version,
      ["x-hub-next-page"]="1"
    }, json.encode(req), 10000)
    if headers[":status"] == "404" and meta.session then return marker(req, "expired") end
    if headers[":status"] ~= "200" or not data then return end
    size = size + #data
    if size > 10485760 then return end
    msg = result(data, req.id)
    if not msg then return end
  end
end

function envoy_on_response(h)
  local meta = h:streamInfo():dynamicMetadata():get("backend")
  if not meta then return end
  local status = h:headers():get(":status")
  if status == "404" and meta.session then
    -- The router otherwise collapses an expired session into a generic 500.
    local req = meta.request and json.decode(meta.request)
    if req and not catalogs[req.method] then return end
    local body = h:body(true)
    h:headers():replace(":status", "200")
    h:headers():replace("content-type", "application/json")
    body:setBytes(req and marker(req, "expired") or "mcp-hub:expired-session")
  elseif meta.request and status == "200" then
    local body = h:body(true)
    local ok, response = pcall(complete, h, meta, body:getBytes(0, body:length()))
    -- httpCall yields: the buffer handle from before the yield is invalid.
    body = h:body(true)
    if not ok or not response then
      h:headers():replace(":status", "502")
      body:setBytes("Invalid MCP initialization or catalog")
    else
      h:headers():replace("content-type", "application/json")
      body:setBytes(response)
    end
  end
end
