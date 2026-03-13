local uv = vim.uv or vim.loop

local config = require("spotify.config")
local http = require("spotify.http")
local util = require("spotify.util")

local M = {}

local AUTHORIZE_URL = "https://accounts.spotify.com/authorize"
local TOKEN_URL = "https://accounts.spotify.com/api/token"

M._token_cache = nil
M._refreshing = false
M._refresh_waiters = {}

local function is_closing(handle)
  if not handle then
    return true
  end

  if type(handle.is_closing) == "function" then
    return handle:is_closing()
  end

  if uv.is_closing then
    return uv.is_closing(handle)
  end

  return false
end

local function token_path()
  return config.get().token_path
end

local function token_parent_dir()
  return vim.fn.fnamemodify(token_path(), ":h")
end

local function read_token_file()
  if M._token_cache then
    return M._token_cache
  end

  local path = token_path()
  if vim.fn.filereadable(path) == 0 then
    return nil
  end

  local lines = vim.fn.readfile(path)
  if not lines or #lines == 0 then
    return nil
  end

  local ok, parsed = pcall(vim.json.decode, table.concat(lines, "\n"))
  if not ok then
    return nil
  end

  M._token_cache = parsed
  return parsed
end

local function write_token_file(token_data)
  local ok = vim.fn.mkdir(token_parent_dir(), "p")
  if ok == 0 then
    return false, "Failed to create token directory"
  end

  local encoded = vim.json.encode(token_data)
  local write_ok, write_result = pcall(vim.fn.writefile, { encoded }, token_path())
  if not write_ok then
    return false, tostring(write_result)
  end
  if write_result ~= 0 then
    return false, "Failed to write Spotify token file"
  end

  M._token_cache = token_data
  return true
end

local function credentials_ok()
  local opts = config.get()
  return opts.client_id and opts.client_id ~= "" and opts.client_secret and opts.client_secret ~= ""
end

local function authorization_header()
  local opts = config.get()
  local raw = ("%s:%s"):format(opts.client_id, opts.client_secret)
  return "Basic " .. util.base64_encode(raw)
end

local function resolve_refresh_waiters(token, err)
  local callbacks = M._refresh_waiters
  M._refresh_waiters = {}
  M._refreshing = false

  for _, callback in ipairs(callbacks) do
    callback(token, err)
  end
end

local function parse_redirect_host_port()
  local opts = config.get()
  local parsed = util.parse_redirect_uri(opts.redirect_uri)
  if parsed then
    return parsed.host, parsed.port
  end

  return opts.callback_host, opts.callback_port
end

local function send_http_response(client, status, body)
  local message = body or ""
  local response = table.concat({
    ("HTTP/1.1 %d %s"):format(status, status == 200 and "OK" or "Bad Request"),
    "Content-Type: text/plain; charset=utf-8",
    "Connection: close",
    "Content-Length: " .. #message,
    "",
    message,
  }, "\r\n")

  client:write(response, function()
    pcall(client.shutdown, client, function()
      pcall(client.close, client)
    end)
    if not is_closing(client) then
      pcall(client.close, client)
    end
  end)
end

local function capture_authorization_code(expected_state, callback)
  local host, port = parse_redirect_host_port()
  local timeout = config.get().auth_timeout_ms

  local server = uv.new_tcp()
  local timer = uv.new_timer()
  local completed = false

  local function finish(code, err)
    if completed then
      return
    end
    completed = true

    if timer and not is_closing(timer) then
      timer:stop()
      timer:close()
    end
    if server and not is_closing(server) then
      server:close()
    end

    vim.schedule(function()
      callback(code, err)
    end)
  end

  local bind_ok, bind_err = pcall(server.bind, server, host, port)
  if not bind_ok then
    finish(nil, ("Failed to bind auth callback server (%s:%s): %s"):format(host, port, tostring(bind_err)))
    return
  end

  local listen_ok, listen_err = pcall(server.listen, server, 1, function(listen_failure)
    if listen_failure then
      finish(nil, "Failed to listen for Spotify auth callback: " .. tostring(listen_failure))
      return
    end

    local client = uv.new_tcp()
    server:accept(client)

    local buffer = ""
    client:read_start(function(read_err, chunk)
      if read_err then
        send_http_response(client, 400, "spotify.nvim authorization failed.")
        finish(nil, "Error reading Spotify callback request: " .. tostring(read_err))
        return
      end

      if not chunk then
        if not is_closing(client) then
          client:close()
        end
        return
      end

      buffer = buffer .. chunk
      if not buffer:find("\r\n\r\n", 1, true) then
        return
      end

      client:read_stop()
      local request_target = buffer:match("^[A-Z]+%s+([^%s]+)%s+HTTP/%d%.%d")
      local query = request_target and request_target:match("%?(.*)$") or ""
      local params = util.parse_query(query)

      if params.error then
        send_http_response(client, 400, "Spotify authorization denied. You can close this tab.")
        finish(nil, "Spotify authorization denied: " .. (params.error_description or params.error))
        return
      end

      if params.state ~= expected_state then
        send_http_response(client, 400, "Invalid OAuth state. You can close this tab.")
        finish(nil, "OAuth state validation failed")
        return
      end

      if not params.code or params.code == "" then
        send_http_response(client, 400, "No authorization code received. You can close this tab.")
        finish(nil, "Spotify callback missing authorization code")
        return
      end

      send_http_response(client, 200, "spotify.nvim authorization complete. You can close this tab.")
      finish(params.code, nil)
    end)
  end)

  if not listen_ok then
    finish(nil, "Failed to start Spotify callback server: " .. tostring(listen_err))
    return
  end

  timer:start(timeout, 0, function()
    finish(nil, "Spotify authorization timed out")
  end)
end

local function save_token_payload(payload)
  local existing = read_token_file() or {}
  local expires_in = tonumber(payload.expires_in) or 3600
  local token_data = {
    access_token = payload.access_token,
    refresh_token = payload.refresh_token or existing.refresh_token,
    token_type = payload.token_type or "Bearer",
    scope = payload.scope or existing.scope,
    expires_in = expires_in,
    expires_at = os.time() + expires_in,
  }

  if not token_data.refresh_token then
    return false, "Spotify did not return a refresh token"
  end

  local ok, err = write_token_file(token_data)
  if not ok then
    return false, err
  end

  return true, token_data
end

function M.get_token_data()
  return read_token_file()
end

function M.clear_token_data()
  M._token_cache = nil
  local path = token_path()
  if vim.fn.filereadable(path) == 1 then
    vim.fn.delete(path)
  end
end

function M.is_authenticated()
  local token_data = read_token_file()
  return token_data ~= nil and token_data.refresh_token ~= nil
end

function M.refresh_access_token(callback)
  callback = callback or function() end

  if not credentials_ok() then
    callback(nil, "spotify.nvim is missing credentials. Configure client_id and client_secret.")
    return
  end

  local token_data = read_token_file()
  if not token_data or not token_data.refresh_token then
    callback(nil, "spotify.nvim is not authenticated. Run :SpotifyLogin")
    return
  end

  M._refresh_waiters[#M._refresh_waiters + 1] = callback
  if M._refreshing then
    return
  end
  M._refreshing = true

  http.request({
    method = "POST",
    url = TOKEN_URL,
    headers = {
      ["Authorization"] = authorization_header(),
      ["Content-Type"] = "application/x-www-form-urlencoded",
    },
    form = {
      grant_type = "refresh_token",
      refresh_token = token_data.refresh_token,
    },
  }, function(response, err)
    if err then
      resolve_refresh_waiters(nil, err)
      return
    end

    if response.status < 200 or response.status >= 300 then
      resolve_refresh_waiters(nil, util.spotify_error_message(response, "Failed to refresh Spotify token"))
      return
    end

    local ok, saved_or_err = save_token_payload(response.json or {})
    if not ok then
      resolve_refresh_waiters(nil, tostring(saved_or_err))
      return
    end

    resolve_refresh_waiters(saved_or_err.access_token, nil)
  end)
end

function M.get_access_token(callback)
  callback = callback or function() end

  local token_data = read_token_file()
  if not token_data then
    callback(nil, "spotify.nvim is not authenticated. Run :SpotifyLogin")
    return
  end

  if token_data.access_token and token_data.expires_at and token_data.expires_at > (os.time() + 30) then
    callback(token_data.access_token, nil)
    return
  end

  M.refresh_access_token(callback)
end

function M.exchange_code_for_tokens(code, callback)
  callback = callback or function() end

  if not credentials_ok() then
    callback(nil, "spotify.nvim is missing credentials. Configure client_id and client_secret.")
    return
  end

  local opts = config.get()
  http.request({
    method = "POST",
    url = TOKEN_URL,
    headers = {
      ["Authorization"] = authorization_header(),
      ["Content-Type"] = "application/x-www-form-urlencoded",
    },
    form = {
      grant_type = "authorization_code",
      code = code,
      redirect_uri = opts.redirect_uri,
    },
  }, function(response, err)
    if err then
      callback(nil, err)
      return
    end

    if response.status < 200 or response.status >= 300 then
      callback(nil, util.spotify_error_message(response, "Failed to exchange Spotify authorization code"))
      return
    end

    local ok, saved_or_err = save_token_payload(response.json or {})
    if not ok then
      callback(nil, tostring(saved_or_err))
      return
    end

    callback(saved_or_err, nil)
  end)
end

function M.login(callback)
  callback = callback or function() end

  if not credentials_ok() then
    callback(nil, "spotify.nvim is missing credentials. Configure client_id and client_secret.")
    return
  end

  local opts = config.get()
  local state = util.random_string(48)
  local auth_url = AUTHORIZE_URL .. "?" .. util.encode_query({
    response_type = "code",
    client_id = opts.client_id,
    redirect_uri = opts.redirect_uri,
    scope = table.concat(opts.scopes, " "),
    state = state,
  })

  capture_authorization_code(state, function(code, err)
    if err then
      callback(nil, err)
      return
    end

    M.exchange_code_for_tokens(code, callback)
  end)

  local opened, open_err = util.open_url(auth_url)
  if not opened then
    vim.notify(
      ("spotify.nvim: failed to open browser (%s).\nOpen this URL manually:\n%s"):format(tostring(open_err), auth_url),
      vim.log.levels.WARN
    )
  end
end

return M
