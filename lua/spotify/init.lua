local api = require("spotify.api")
local auth = require("spotify.auth")
local commands = require("spotify.commands")
local config = require("spotify.config")
local state = require("spotify.state")
local telescope = require("spotify.telescope")
local ui = require("spotify.ui")

local M = {}

local function with_optional_callback(callback, ...)
  if callback then
    callback(...)
  end
end

function M.setup(opts)
  config.setup(opts)
  commands.setup()
  ui.attach_notifications()

  if config.get().auto_start_polling then
    state.restart()
  else
    state.stop()
  end
end

function M.login(callback)
  auth.login(callback)
end

function M.play(uri_or_callback, callback)
  local uri = uri_or_callback
  if type(uri_or_callback) == "function" then
    callback = uri_or_callback
    uri = nil
  end

  if uri and uri ~= "" then
    if uri:match("^spotify:track:") then
      api.play_track(uri, callback)
      return
    end
    api.play_context(uri, callback)
    return
  end

  api.play(nil, callback)
end

function M.pause(callback)
  api.pause(callback)
end

function M.toggle(callback)
  api.toggle_playback(callback)
end

function M.next(callback)
  api.next_track(callback)
end

function M.prev(callback)
  api.previous_track(callback)
end

function M.like(callback)
  api.like_current_track(callback)
end

function M.search(opts)
  telescope.search(opts or {})
end

function M.playlists(opts)
  telescope.playlists(opts or {})
end

function M.devices(opts)
  telescope.devices(opts or {})
end

function M.statusline()
  return ui.statusline()
end

function M.now_playing(callback)
  local playback = state.get_playback()
  if playback and playback.item then
    local now = ui.format_now_playing(playback)
    with_optional_callback(callback, now, nil, playback)
    return now
  end

  api.get_current_playback(function(current, err)
    if err then
      with_optional_callback(callback, nil, err)
      return
    end

    if not current or not current.item then
      with_optional_callback(callback, "", nil, current)
      return
    end

    with_optional_callback(callback, ui.format_now_playing(current), nil, current)
  end)

  return ""
end

function M.start_polling()
  state.start()
end

function M.stop_polling()
  state.stop()
end

function M.refresh()
  state.refresh()
end

function M.get_state()
  return state.get_snapshot()
end

return M
