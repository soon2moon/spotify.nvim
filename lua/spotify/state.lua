local uv = vim.uv or vim.loop

local api = require("spotify.api")
local config = require("spotify.config")

local M = {}

M._timer = nil
M._poll_inflight = false
M._subscribers = {}
M._snapshot = {
  playback = nil,
  last_error = nil,
  last_updated = 0,
}
M._last_track_id = nil

local function emit(event, payload)
  for _, callback in pairs(M._subscribers) do
    local ok, err = pcall(callback, event, payload, M._snapshot)
    if not ok then
      vim.notify("spotify.nvim subscriber error: " .. tostring(err), vim.log.levels.WARN)
    end
  end
end

local function update_snapshot(playback, err)
  M._snapshot.playback = playback
  M._snapshot.last_error = err
  M._snapshot.last_updated = os.time()
end

function M.subscribe(callback)
  M._subscribers[#M._subscribers + 1] = callback
  local index = #M._subscribers

  return function()
    M._subscribers[index] = nil
  end
end

function M.get_snapshot()
  return vim.deepcopy(M._snapshot)
end

function M.get_playback()
  return M._snapshot.playback
end

function M.refresh()
  if M._poll_inflight then
    return
  end

  M._poll_inflight = true
  api.get_current_playback(function(playback, err)
    M._poll_inflight = false

    if err then
      update_snapshot(M._snapshot.playback, err)
      emit("error", err)
      return
    end

    local current_track_id = playback and playback.item and playback.item.id or nil
    local previous_track_id = M._last_track_id
    M._last_track_id = current_track_id

    update_snapshot(playback, nil)
    emit("updated", playback)

    if current_track_id and current_track_id ~= previous_track_id then
      emit("track_changed", playback)
    end
  end)
end

function M.start()
  if M._timer then
    return
  end

  local interval = config.get().poll_interval_ms
  M._timer = uv.new_timer()
  M._timer:start(0, interval, vim.schedule_wrap(function()
    M.refresh()
  end))
end

function M.stop()
  if not M._timer then
    return
  end

  M._timer:stop()
  M._timer:close()
  M._timer = nil
end

function M.restart()
  M.stop()
  M.start()
end

return M
