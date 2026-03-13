local api = require("spotify.api")
local config = require("spotify.config")
local ui = require("spotify.ui")

local M = {}

local function load_telescope()
  local ok_pickers, pickers = pcall(require, "telescope.pickers")
  local ok_finders, finders = pcall(require, "telescope.finders")
  local ok_conf, conf = pcall(require, "telescope.config")
  local ok_actions, actions = pcall(require, "telescope.actions")
  local ok_action_state, action_state = pcall(require, "telescope.actions.state")
  local ok_previewer, previewers = pcall(require, "telescope.previewers")

  if not (ok_pickers and ok_finders and ok_conf and ok_actions and ok_action_state and ok_previewer) then
    ui.notify("telescope.nvim is required for this command", vim.log.levels.ERROR)
    return nil
  end

  return {
    pickers = pickers,
    finders = finders,
    conf = conf,
    actions = actions,
    action_state = action_state,
    previewers = previewers,
  }
end

local function new_picker(telescope, title, entries, on_confirm, make_preview)
  local telescope_opts = config.get().telescope or {}

  local picker_opts = {
    prompt_title = title,
    finder = telescope.finders.new_table({
      results = entries,
      entry_maker = function(entry)
        return {
          value = entry,
          display = entry.display,
          ordinal = entry.ordinal,
        }
      end,
    }),
    sorter = telescope.conf.values.generic_sorter({}),
    layout_strategy = telescope_opts.layout_strategy,
    layout_config = telescope_opts.layout_config,
    attach_mappings = function(prompt_bufnr)
      telescope.actions.select_default:replace(function()
        local selection = telescope.action_state.get_selected_entry()
        telescope.actions.close(prompt_bufnr)
        if not selection then
          return
        end
        on_confirm(selection.value)
      end)
      return true
    end,
  }

  if make_preview then
    picker_opts.previewer = telescope.previewers.new_buffer_previewer({
      define_preview = function(self, entry)
        local lines = make_preview(entry.value)
        vim.api.nvim_buf_set_lines(self.state.bufnr, 0, -1, false, lines)
      end,
    })
  end

  telescope.pickers.new({}, picker_opts):find()
end

local function play_selected_entry(entry)
  if entry.kind == "track" then
    api.play_track(entry.uri, function(ok, err)
      if not ok then
        ui.notify(err, vim.log.levels.ERROR)
        return
      end
      ui.notify("Playing track: " .. entry.name)
    end)
    return
  end

  if entry.kind == "album" or entry.kind == "playlist" then
    api.play_context(entry.uri, function(ok, err)
      if not ok then
        ui.notify(err, vim.log.levels.ERROR)
        return
      end
      ui.notify("Playing " .. entry.kind .. ": " .. entry.name)
    end)
    return
  end

  if entry.kind == "artist" then
    api.get_artist_top_tracks(entry.id, "from_token", function(result, err)
      if err then
        ui.notify(err, vim.log.levels.ERROR)
        return
      end

      local tracks = (result and result.tracks) or {}
      if #tracks == 0 then
        ui.notify("No top tracks available for " .. entry.name, vim.log.levels.WARN)
        return
      end

      local uris = {}
      for _, track in ipairs(tracks) do
        if track.uri then
          uris[#uris + 1] = track.uri
        end
      end

      if #uris == 0 then
        ui.notify("No playable tracks found for " .. entry.name, vim.log.levels.WARN)
        return
      end

      api.play({ uris = uris }, function(ok, play_err)
        if not ok then
          ui.notify(play_err, vim.log.levels.ERROR)
          return
        end
        ui.notify("Playing top tracks for " .. entry.name)
      end)
    end)
  end
end

function M.search(opts)
  opts = opts or {}

  local run_search = function(query)
    if not query or query == "" then
      return
    end

    api.search(query, {
      types = opts.types or { "track", "album", "artist", "playlist" },
      limit = opts.limit or 50,
    }, function(result, err)
      if err then
        ui.notify(err, vim.log.levels.ERROR)
        return
      end

      local telescope = load_telescope()
      if not telescope then
        return
      end

      local entries = {}

      local tracks = ((result or {}).tracks or {}).items or {}
      for _, track in ipairs(tracks) do
        local artists = {}
        for _, artist in ipairs(track.artists or {}) do
          artists[#artists + 1] = artist.name
        end

        entries[#entries + 1] = {
          kind = "track",
          id = track.id,
          uri = track.uri,
          name = track.name,
          display = ("[Track] %s - %s"):format(track.name or "Unknown", table.concat(artists, ", ")),
          ordinal = ("%s %s track"):format(track.name or "", table.concat(artists, " ")),
          artists = artists,
          album = track.album and track.album.name or "",
        }
      end

      local albums = ((result or {}).albums or {}).items or {}
      for _, album in ipairs(albums) do
        local artists = {}
        for _, artist in ipairs(album.artists or {}) do
          artists[#artists + 1] = artist.name
        end

        entries[#entries + 1] = {
          kind = "album",
          id = album.id,
          uri = album.uri,
          name = album.name,
          display = ("[Album] %s - %s"):format(album.name or "Unknown", table.concat(artists, ", ")),
          ordinal = ("%s %s album"):format(album.name or "", table.concat(artists, " ")),
          artists = artists,
        }
      end

      local artists = ((result or {}).artists or {}).items or {}
      for _, artist in ipairs(artists) do
        entries[#entries + 1] = {
          kind = "artist",
          id = artist.id,
          uri = artist.uri,
          name = artist.name,
          display = ("[Artist] %s"):format(artist.name or "Unknown"),
          ordinal = ("%s artist"):format(artist.name or ""),
          popularity = artist.popularity,
        }
      end

      local playlists = ((result or {}).playlists or {}).items or {}
      for _, playlist in ipairs(playlists) do
        entries[#entries + 1] = {
          kind = "playlist",
          id = playlist.id,
          uri = playlist.uri,
          name = playlist.name,
          display = ("[Playlist] %s"):format(playlist.name or "Unknown"),
          ordinal = ("%s playlist"):format(playlist.name or ""),
          owner = playlist.owner and playlist.owner.display_name or "",
          tracks_total = playlist.tracks and playlist.tracks.total or 0,
        }
      end

      if #entries == 0 then
        ui.notify("No Spotify results for: " .. query, vim.log.levels.WARN)
        return
      end

      new_picker(telescope, "Spotify Search", entries, play_selected_entry, function(entry)
        if entry.kind == "track" then
          return {
            "Track",
            "",
            "Name: " .. (entry.name or ""),
            "Artists: " .. table.concat(entry.artists or {}, ", "),
            "Album: " .. (entry.album or ""),
            "",
            "Press <CR> to play this track.",
          }
        end
        if entry.kind == "album" then
          return {
            "Album",
            "",
            "Name: " .. (entry.name or ""),
            "Artists: " .. table.concat(entry.artists or {}, ", "),
            "",
            "Press <CR> to play this album.",
          }
        end
        if entry.kind == "artist" then
          return {
            "Artist",
            "",
            "Name: " .. (entry.name or ""),
            "Popularity: " .. tostring(entry.popularity or "n/a"),
            "",
            "Press <CR> to play top tracks.",
          }
        end
        return {
          "Playlist",
          "",
          "Name: " .. (entry.name or ""),
          "Owner: " .. (entry.owner or ""),
          "Tracks: " .. tostring(entry.tracks_total or 0),
          "",
          "Press <CR> to play this playlist.",
        }
      end)
    end)
  end

  if opts.query and opts.query ~= "" then
    run_search(opts.query)
    return
  end

  vim.ui.input({ prompt = "Spotify Search > " }, function(input)
    run_search(input)
  end)
end

function M.playlists(opts)
  opts = opts or {}
  api.get_user_playlists({
    limit = opts.limit or 50,
  }, function(result, err)
    if err then
      ui.notify(err, vim.log.levels.ERROR)
      return
    end

    local telescope = load_telescope()
    if not telescope then
      return
    end

    local entries = {}
    for _, playlist in ipairs((result or {}).items or {}) do
      entries[#entries + 1] = {
        id = playlist.id,
        uri = playlist.uri,
        name = playlist.name,
        owner = playlist.owner and playlist.owner.display_name or "",
        total = playlist.tracks and playlist.tracks.total or 0,
        display = ("%s (%d tracks)"):format(playlist.name or "Unknown", playlist.tracks and playlist.tracks.total or 0),
        ordinal = ("%s %s"):format(playlist.name or "", playlist.owner and playlist.owner.display_name or ""),
      }
    end

    if #entries == 0 then
      ui.notify("No playlists found", vim.log.levels.WARN)
      return
    end

    new_picker(telescope, "Spotify Playlists", entries, function(entry)
      api.play_context(entry.uri, function(ok, play_err)
        if not ok then
          ui.notify(play_err, vim.log.levels.ERROR)
          return
        end
        ui.notify("Playing playlist: " .. entry.name)
      end)
    end, function(entry)
      return {
        "Playlist",
        "",
        "Name: " .. (entry.name or ""),
        "Owner: " .. (entry.owner or ""),
        "Tracks: " .. tostring(entry.total or 0),
        "",
        "Press <CR> to play this playlist.",
      }
    end)
  end)
end

function M.devices()
  api.get_devices(function(result, err)
    if err then
      ui.notify(err, vim.log.levels.ERROR)
      return
    end

    local telescope = load_telescope()
    if not telescope then
      return
    end

    local entries = {}
    for _, device in ipairs((result or {}).devices or {}) do
      entries[#entries + 1] = {
        id = device.id,
        name = device.name,
        kind = device.type,
        active = device.is_active,
        volume = device.volume_percent,
        display = ("%s [%s]%s"):format(
          device.name or "Unknown",
          device.type or "Device",
          device.is_active and " (active)" or ""
        ),
        ordinal = ("%s %s"):format(device.name or "", device.type or ""),
      }
    end

    if #entries == 0 then
      ui.notify("No active Spotify devices found", vim.log.levels.WARN)
      return
    end

    new_picker(telescope, "Spotify Devices", entries, function(entry)
      api.transfer_playback(entry.id, true, function(ok, transfer_err)
        if not ok then
          ui.notify(transfer_err, vim.log.levels.ERROR)
          return
        end
        ui.notify("Transferred playback to " .. entry.name)
      end)
    end, function(entry)
      return {
        "Device",
        "",
        "Name: " .. (entry.name or ""),
        "Type: " .. (entry.kind or ""),
        "Volume: " .. tostring(entry.volume or 0) .. "%",
        "Active: " .. tostring(entry.active),
        "",
        "Press <CR> to transfer playback here.",
      }
    end)
  end)
end

return M
