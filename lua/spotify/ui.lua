local config = require("spotify.config")
local state = require("spotify.state")
local util = require("spotify.util")

local M = {}

M._unsubscribe = nil

local function artist_names(item)
  local names = {}
  for _, artist in ipairs(item.artists or {}) do
    names[#names + 1] = artist.name
  end
  return table.concat(names, ", ")
end

local function notifier()
  local ok, notify = pcall(require, "notify")
  if ok then
    return notify
  end

  return vim.notify
end

function M.notify(message, level)
  notifier()(message, level or vim.log.levels.INFO, {
    title = "spotify.nvim",
    timeout = config.get().notify_timeout,
  })
end

function M.format_now_playing(playback)
  local item = playback and playback.item
  if not item then
    return ""
  end

  local title = item.name or "Unknown"
  local artists = artist_names(item)
  if artists ~= "" then
    return ("%s - %s"):format(title, artists)
  end

  return title
end

function M.statusline()
  local playback = state.get_playback()
  if not playback or not playback.item then
    return config.get().statusline.stopped_text
  end

  local style = config.get().statusline
  local icon = style.icon or ""
  local track = util.truncate(M.format_now_playing(playback), style.max_title_length or 60)
  local state_icon = playback.is_playing and (style.playing_icon or "") or (style.paused_icon or "")

  local parts = {}
  if icon ~= "" then
    parts[#parts + 1] = icon
  end
  if track ~= "" then
    parts[#parts + 1] = track
  end
  if state_icon ~= "" then
    parts[#parts + 1] = state_icon
  end

  return table.concat(parts, " ")
end

function M.attach_notifications()
  if M._unsubscribe then
    return
  end

  M._unsubscribe = state.subscribe(function(event, payload)
    if event ~= "track_changed" then
      return
    end
    if not config.get().notify_on_track_change then
      return
    end
    if not payload or not payload.item then
      return
    end

    M.notify("Now Playing: " .. M.format_now_playing(payload))
  end)
end

function M.detach_notifications()
  if not M._unsubscribe then
    return
  end

  M._unsubscribe()
  M._unsubscribe = nil
end

return M
