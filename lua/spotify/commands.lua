local api = require("spotify.api")
local auth = require("spotify.auth")
local state = require("spotify.state")
local telescope = require("spotify.telescope")
local ui = require("spotify.ui")

local M = {}

M._setup_done = false

local function notify_result(ok, err, success_message)
  if not ok then
    ui.notify(err or "Spotify request failed", vim.log.levels.ERROR)
    return
  end

  if success_message then
    ui.notify(success_message)
  end
  state.refresh()
end

local function play_command(uri)
  if uri and uri ~= "" then
    if uri:match("^spotify:track:") then
      api.play_track(uri, function(ok, err)
        notify_result(ok, err, "Playing track")
      end)
      return
    end

    if uri:match("^spotify:album:") or uri:match("^spotify:playlist:") or uri:match("^spotify:artist:") then
      api.play_context(uri, function(ok, err)
        notify_result(ok, err, "Playback started")
      end)
      return
    end

    ui.notify("Unsupported URI. Use spotify:track:, spotify:album:, spotify:playlist:, or spotify:artist:", vim.log.levels.WARN)
    return
  end

  api.play(nil, function(ok, err)
    notify_result(ok, err, "Resumed playback")
  end)
end

function M.setup()
  if M._setup_done then
    return
  end

  M._setup_done = true

  vim.api.nvim_create_user_command("SpotifyLogin", function()
    auth.login(function(_, err)
      if err then
        ui.notify(err, vim.log.levels.ERROR)
        return
      end
      ui.notify("Spotify authentication complete")
      state.refresh()
    end)
  end, { desc = "Authenticate spotify.nvim with Spotify" })

  vim.api.nvim_create_user_command("SpotifyLogout", function()
    auth.clear_token_data()
    ui.notify("Cleared Spotify auth tokens")
  end, { desc = "Clear spotify.nvim auth tokens" })

  vim.api.nvim_create_user_command("SpotifyPlay", function(opts)
    play_command(opts.args)
  end, {
    nargs = "?",
    desc = "Resume playback or play a Spotify URI",
  })

  vim.api.nvim_create_user_command("SpotifyPause", function()
    api.pause(function(ok, err)
      notify_result(ok, err, "Paused playback")
    end)
  end, { desc = "Pause Spotify playback" })

  vim.api.nvim_create_user_command("SpotifyToggle", function()
    api.toggle_playback(function(ok, err)
      notify_result(ok, err, "Toggled playback")
    end)
  end, { desc = "Toggle Spotify playback" })

  vim.api.nvim_create_user_command("SpotifyNext", function()
    api.next_track(function(ok, err)
      notify_result(ok, err, "Skipped to next track")
    end)
  end, { desc = "Skip to the next track" })

  vim.api.nvim_create_user_command("SpotifyPrev", function()
    api.previous_track(function(ok, err)
      notify_result(ok, err, "Returned to previous track")
    end)
  end, { desc = "Go to previous track" })

  vim.api.nvim_create_user_command("SpotifyLike", function()
    api.like_current_track(function(ok, err)
      notify_result(ok, err, "Added current track to Liked Songs")
    end)
  end, { desc = "Save current track to Liked Songs" })

  vim.api.nvim_create_user_command("SpotifyNowPlaying", function()
    local playback = state.get_playback()
    if playback and playback.item then
      ui.notify(ui.format_now_playing(playback))
      return
    end

    api.get_current_playback(function(current, err)
      if err then
        ui.notify(err, vim.log.levels.ERROR)
        return
      end
      if not current or not current.item then
        ui.notify("Nothing is currently playing", vim.log.levels.INFO)
        return
      end
      ui.notify(ui.format_now_playing(current))
      state.refresh()
    end)
  end, { desc = "Show current track" })

  vim.api.nvim_create_user_command("SpotifySearch", function(opts)
    telescope.search({
      query = opts.args ~= "" and opts.args or nil,
    })
  end, {
    nargs = "*",
    desc = "Search Spotify via Telescope",
  })

  vim.api.nvim_create_user_command("SpotifyPlaylists", function()
    telescope.playlists()
  end, { desc = "Browse playlists via Telescope" })

  vim.api.nvim_create_user_command("SpotifyDevices", function()
    telescope.devices()
  end, { desc = "Browse devices via Telescope" })

  vim.api.nvim_create_user_command("SpotifyTransfer", function(opts)
    api.transfer_playback(opts.args, true, function(ok, err)
      notify_result(ok, err, "Playback transferred")
    end)
  end, {
    nargs = 1,
    desc = "Transfer playback to a device ID",
  })
end

return M
