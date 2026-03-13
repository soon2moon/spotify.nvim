local M = {}

local defaults = {
  client_id = vim.env.SPOTIFY_CLIENT_ID,
  client_secret = vim.env.SPOTIFY_CLIENT_SECRET,
  redirect_uri = "http://127.0.0.1:8888/callback",
  callback_host = "127.0.0.1",
  callback_port = 8888,
  auth_timeout_ms = 120000,
  scopes = {
    "user-read-playback-state",
    "user-modify-playback-state",
    "user-read-currently-playing",
    "user-library-modify",
    "playlist-read-private",
    "playlist-read-collaborative",
  },
  token_path = vim.fn.stdpath("data") .. "/spotify/auth.json",
  poll_interval_ms = 5000,
  auto_start_polling = true,
  notify_on_track_change = false,
  notify_timeout = 2000,
  statusline = {
    icon = "󰓇",
    playing_icon = "",
    paused_icon = "",
    stopped_text = "",
    max_title_length = 60,
  },
  telescope = {
    layout_strategy = "horizontal",
    layout_config = {
      width = 0.9,
      height = 0.8,
      preview_width = 0.55,
    },
  },
}

M.options = vim.deepcopy(defaults)

function M.setup(opts)
  M.options = vim.tbl_deep_extend("force", vim.deepcopy(defaults), opts or {})
end

function M.get()
  return M.options
end

return M
