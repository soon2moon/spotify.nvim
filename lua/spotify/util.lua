local uv = vim.uv or vim.loop

local M = {}

local seeded = false

local function ensure_seeded()
  if seeded then
    return
  end

  local seed = uv.hrtime() % 2147483647
  math.randomseed(seed)
  math.random()
  math.random()
  math.random()
  seeded = true
end

function M.random_string(length)
  ensure_seeded()

  local chars = "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789"
  local out = {}

  for _ = 1, length do
    local idx = math.random(#chars)
    out[#out + 1] = chars:sub(idx, idx)
  end

  return table.concat(out)
end

function M.urlencode(value)
  if value == nil then
    return ""
  end

  local str = tostring(value)
  str = str:gsub("\n", "\r\n")
  str = str:gsub("([^%w%-_%.~])", function(c)
    return string.format("%%%02X", string.byte(c))
  end)

  return str
end

function M.urldecode(value)
  if not value then
    return ""
  end

  return value:gsub("+", " "):gsub("%%(%x%x)", function(hex)
    return string.char(tonumber(hex, 16))
  end)
end

function M.encode_query(query)
  if not query then
    return ""
  end

  local out = {}

  for key, raw_value in pairs(query) do
    if type(raw_value) == "table" then
      for _, entry in ipairs(raw_value) do
        out[#out + 1] = ("%s=%s"):format(M.urlencode(key), M.urlencode(entry))
      end
    elseif raw_value ~= nil then
      out[#out + 1] = ("%s=%s"):format(M.urlencode(key), M.urlencode(raw_value))
    end
  end

  return table.concat(out, "&")
end

function M.parse_query(query)
  local out = {}
  if not query or query == "" then
    return out
  end

  for pair in query:gmatch("([^&]+)") do
    local key, value = pair:match("^([^=]+)=?(.*)$")
    if key then
      out[M.urldecode(key)] = M.urldecode(value or "")
    end
  end

  return out
end

function M.parse_redirect_uri(uri)
  if not uri then
    return nil
  end

  local scheme, host, port, path = uri:match("^(https?)://([^:/]+):?(%d*)(/?.*)$")
  if not scheme or not host then
    return nil
  end

  local parsed_port = tonumber(port)
  if not parsed_port then
    parsed_port = scheme == "https" and 443 or 80
  end

  if path == "" then
    path = "/"
  end

  return {
    scheme = scheme,
    host = host,
    port = parsed_port,
    path = path,
  }
end

function M.open_url(url)
  if vim.ui and vim.ui.open then
    local ok, err = pcall(vim.ui.open, url)
    if ok then
      return true
    end
    return false, tostring(err)
  end

  local open_cmd
  if vim.fn.has("mac") == 1 then
    open_cmd = { "open", url }
  elseif vim.fn.has("win32") == 1 then
    open_cmd = { "cmd", "/c", "start", "", url }
  else
    open_cmd = { "xdg-open", url }
  end

  local ok = vim.fn.jobstart(open_cmd, { detach = true }) > 0
  if ok then
    return true
  end

  return false, "Failed to open browser automatically"
end

function M.truncate(value, max_length)
  if not value or max_length <= 0 then
    return ""
  end

  if #value <= max_length then
    return value
  end

  if max_length <= 3 then
    return value:sub(1, max_length)
  end

  return value:sub(1, max_length - 3) .. "..."
end

function M.base64_encode(input)
  local chars = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/"
  local bytes = { string.byte(input, 1, #input) }
  local out = {}

  for index = 1, #bytes, 3 do
    local b1 = bytes[index]
    local b2 = bytes[index + 1] or 0
    local b3 = bytes[index + 2] or 0

    local n = b1 * 65536 + b2 * 256 + b3
    local c1 = math.floor(n / 262144) % 64
    local c2 = math.floor(n / 4096) % 64
    local c3 = math.floor(n / 64) % 64
    local c4 = n % 64

    out[#out + 1] = chars:sub(c1 + 1, c1 + 1)
    out[#out + 1] = chars:sub(c2 + 1, c2 + 1)
    out[#out + 1] = chars:sub(c3 + 1, c3 + 1)
    out[#out + 1] = chars:sub(c4 + 1, c4 + 1)
  end

  local padding = #bytes % 3
  if padding == 1 then
    out[#out] = "="
    out[#out - 1] = "="
  elseif padding == 2 then
    out[#out] = "="
  end

  return table.concat(out)
end

function M.spotify_error_message(response, fallback)
  if not response then
    return fallback or "Spotify request failed"
  end

  if response.json and response.json.error then
    if type(response.json.error) == "table" and response.json.error.message then
      return response.json.error.message
    end
    if type(response.json.error) == "string" then
      return response.json.error
    end
  end

  if response.stderr and response.stderr ~= "" then
    return response.stderr
  end

  if response.body and response.body ~= "" then
    return response.body
  end

  return fallback or ("Spotify request failed (" .. tostring(response.status or "?") .. ")")
end

return M
