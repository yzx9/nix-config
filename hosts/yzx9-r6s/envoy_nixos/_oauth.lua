-- Envoy 1.40.2 sends form credentials even for BASIC_AUTH. Only this
-- private listener handles token requests, never the workstation's MCP calls.
local function unescape(s)
  return (s:gsub("%+", " "):gsub("%%(%x%x)", function(hex) return string.char(tonumber(hex, 16)) end))
end

function envoy_on_request(h)
  local body = h:body(true)
  local form = body:getBytes(0, body:length())
  local credentials, fields = {}, {}
  for field in form:gmatch("[^&]+") do
    local key, value = field:match("^([^=]+)=(.*)$")
    if key == "client_id" or key == "client_secret" then
      if credentials[key] or value == "" then
        h:respond({[":status"] = "400"}, "Invalid OAuth credentials")
        return
      end
      credentials[key] = value
    else
      table.insert(fields, field)
    end
  end
  -- The effective scope can come from the credential rather than the Nix default.
  local scope = ("&" .. form):match("&scope=([^&]*)") or ""
  h:streamInfo():dynamicMetadata():set("oauth", "requested", unescape(scope))
  if not basic then return end
  if not credentials.client_id or not credentials.client_secret then
    h:respond({[":status"] = "400"}, "Missing OAuth credentials")
    return
  end
  -- RFC 6749 §2.3.1: keep both values form-encoded before joining them.
  local encoded = h:base64Escape(credentials.client_id .. ":" .. credentials.client_secret)
  h:headers():replace("authorization", "Basic " .. encoded)
  body:setBytes(table.concat(fields, "&"))
end

local function grant(text, requested)
  local data, pos, err = json.decode(text)
  if err or text:find("%S", pos) or type(data) ~= "table" then return end
  local token, ttl = data.access_token, data.expires_in
  if type(token) ~= "string" or not token:match("^[%w._~+/%-]+=*$") then return end
  if type(data.token_type) ~= "string" or data.token_type:lower() ~= "bearer" then return end
  if type(ttl) ~= "number" or ttl < 2 or ttl > 2147483647 or ttl % 1 ~= 0 then return end
  local missing = {}
  for s in requested:gmatch("%S+") do missing[s] = true end
  if type(data.scope) ~= "string" then return end
  for s in data.scope:gmatch("%S+") do
    if not missing[s] then return end
    missing[s] = nil
  end
  if next(missing) then return end
  return json.encode({access_token = token, expires_in = ttl})
end

-- Never give the injector an invalid body: it logs raw responses, and a
-- malformed HTTP 200 permanently disarms its retry timer. A 502 is retryable.
function envoy_on_response(h)
  local body = h:body(true)
  local ok, clean
  if h:headers():get(":status") == "200" and body:length() <= 65536 then
    ok, clean = pcall(grant, body:getBytes(0, body:length()), h:streamInfo():dynamicMetadata():get("oauth").requested)
  end
  if ok and clean then
    body:setBytes(clean)
  else
    h:headers():replace(":status", "502")
    body:setBytes("OAuth request failed or grant rejected")
  end
end
