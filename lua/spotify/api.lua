local auth = require("spotify.auth")
local http = require("spotify.http")
local util = require("spotify.util")

local M = {}

local API_BASE = "https://api.spotify.com/v1"

local function invoke(callback, ...)
  if callback then
    callback(...)
  end
end

local function merge_headers(base, extra)
  return vim.tbl_extend("force", base or {}, extra or {})
end

local function request(method, path, opts, callback, retried)
  opts = opts or {}
  callback = callback or function() end

  auth.get_access_token(function(token, token_err)
    if token_err then
      callback(nil, token_err)
      return
    end

    local headers = merge_headers(opts.headers, {
      ["Authorization"] = "Bearer " .. token,
    })
    if type(opts.body) == "table" and not headers["Content-Type"] then
      headers["Content-Type"] = "application/json"
    end

    http.request({
      method = method,
      url = API_BASE .. path,
      headers = headers,
      query = opts.query,
      body = opts.body,
      form = opts.form,
      timeout_ms = opts.timeout_ms,
    }, function(response, request_err)
      if request_err then
        callback(nil, request_err, response)
        return
      end

      if response.status == 401 and not retried then
        auth.refresh_access_token(function(_, refresh_err)
          if refresh_err then
            callback(nil, refresh_err, response)
            return
          end
          request(method, path, opts, callback, true)
        end)
        return
      end

      if response.status >= 200 and response.status < 300 then
        callback(response.json, nil, response)
        return
      end

      callback(nil, util.spotify_error_message(response), response)
    end)
  end)
end

function M.play(payload, device_id, callback)
  if type(device_id) == "function" then
    callback = device_id
    device_id = nil
  end

  request("PUT", "/me/player/play", {
    query = device_id and { device_id = device_id } or nil,
    body = payload,
  }, function(_, err, response)
    invoke(callback, err == nil, err, response)
  end)
end

function M.pause(device_id, callback)
  if type(device_id) == "function" then
    callback = device_id
    device_id = nil
  end

  request("PUT", "/me/player/pause", {
    query = device_id and { device_id = device_id } or nil,
  }, function(_, err, response)
    invoke(callback, err == nil, err, response)
  end)
end

function M.next_track(device_id, callback)
  if type(device_id) == "function" then
    callback = device_id
    device_id = nil
  end

  request("POST", "/me/player/next", {
    query = device_id and { device_id = device_id } or nil,
  }, function(_, err, response)
    invoke(callback, err == nil, err, response)
  end)
end

function M.previous_track(device_id, callback)
  if type(device_id) == "function" then
    callback = device_id
    device_id = nil
  end

  request("POST", "/me/player/previous", {
    query = device_id and { device_id = device_id } or nil,
  }, function(_, err, response)
    invoke(callback, err == nil, err, response)
  end)
end

function M.get_current_playback(callback)
  request("GET", "/me/player", {}, function(data, err, response)
    if response and response.status == 204 then
      invoke(callback, nil, nil, response)
      return
    end

    invoke(callback, data, err, response)
  end)
end

function M.get_currently_playing(callback)
  request("GET", "/me/player/currently-playing", {}, function(data, err, response)
    if response and response.status == 204 then
      invoke(callback, nil, nil, response)
      return
    end

    invoke(callback, data, err, response)
  end)
end

function M.save_track(track_id, callback)
  request("PUT", "/me/tracks", {
    query = {
      ids = track_id,
    },
  }, function(_, err, response)
    invoke(callback, err == nil, err, response)
  end)
end

function M.like_current_track(callback)
  M.get_currently_playing(function(current, err)
    if err then
      invoke(callback, false, err)
      return
    end

    local item = current and current.item
    if not item or not item.id then
      invoke(callback, false, "No track is currently playing")
      return
    end

    M.save_track(item.id, callback)
  end)
end

function M.search(query, opts, callback)
  opts = opts or {}
  local search_types = opts.types or { "track", "album", "artist", "playlist" }
  local type_value = type(search_types) == "table" and table.concat(search_types, ",") or tostring(search_types)

  request("GET", "/search", {
    query = {
      q = query,
      type = type_value,
      limit = opts.limit or 25,
      offset = opts.offset or 0,
      market = opts.market,
    },
  }, callback)
end

function M.get_user_playlists(opts, callback)
  if type(opts) == "function" then
    callback = opts
    opts = {}
  end
  opts = opts or {}

  request("GET", "/me/playlists", {
    query = {
      limit = opts.limit or 50,
      offset = opts.offset or 0,
    },
  }, callback)
end

function M.get_devices(callback)
  request("GET", "/me/player/devices", {}, callback)
end

function M.transfer_playback(device_id, play, callback)
  request("PUT", "/me/player", {
    body = {
      device_ids = { device_id },
      play = play == true,
    },
  }, function(_, err, response)
    invoke(callback, err == nil, err, response)
  end)
end

function M.get_artist_top_tracks(artist_id, market, callback)
  request("GET", "/artists/" .. artist_id .. "/top-tracks", {
    query = {
      market = market or "from_token",
    },
  }, callback)
end

function M.play_track(uri, device_id, callback)
  M.play({
    uris = { uri },
  }, device_id, callback)
end

function M.play_context(uri, device_id, callback)
  M.play({
    context_uri = uri,
  }, device_id, callback)
end

function M.toggle_playback(callback)
  M.get_current_playback(function(playback, err)
    if err then
      invoke(callback, false, err)
      return
    end

    if playback and playback.is_playing then
      M.pause(callback)
      return
    end

    M.play(nil, callback)
  end)
end

return M
