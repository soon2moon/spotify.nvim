local has_job, Job = pcall(require, "plenary.job")
if not has_job then
  error("spotify.nvim requires nvim-lua/plenary.nvim")
end

local util = require("spotify.util")

local M = {}

local function maybe_decode_json(value)
  if not value or value == "" then
    return nil
  end

  local ok, parsed = pcall(vim.json.decode, value)
  if ok then
    return parsed
  end

  return nil
end

function M.request(opts, callback)
  callback = callback or function() end

  if type(opts) ~= "table" or not opts.url then
    vim.schedule(function()
      callback(nil, "http.request requires opts.url")
    end)
    return
  end

  local method = string.upper(opts.method or "GET")
  local query = util.encode_query(opts.query)
  local url = opts.url
  if query ~= "" then
    local sep = url:find("?", 1, true) and "&" or "?"
    url = url .. sep .. query
  end

  local args = {
    "--silent",
    "--show-error",
    "--location",
    "--request",
    method,
    "--url",
    url,
    "--write-out",
    "\n__HTTP_CODE:%{http_code}",
  }

  for key, value in pairs(opts.headers or {}) do
    args[#args + 1] = "--header"
    args[#args + 1] = ("%s: %s"):format(key, value)
  end

  if opts.body ~= nil then
    local body = opts.body
    if type(body) == "table" then
      body = vim.json.encode(body)
    end
    args[#args + 1] = "--data"
    args[#args + 1] = tostring(body)
  elseif opts.form ~= nil then
    local form = opts.form
    if type(form) == "table" then
      form = util.encode_query(form)
    end
    args[#args + 1] = "--data"
    args[#args + 1] = tostring(form)
  end

  if opts.timeout_ms and opts.timeout_ms > 0 then
    args[#args + 1] = "--max-time"
    args[#args + 1] = string.format("%.2f", opts.timeout_ms / 1000)
  end

  Job:new({
    command = "curl",
    args = args,
    on_exit = function(job, code)
      local stderr = table.concat(job:stderr_result(), "\n")
      local output = table.concat(job:result(), "\n")
      local body, status = output:match("^(.*)\n__HTTP_CODE:(%d+)$")

      local response = {
        ok = code == 0,
        status = tonumber(status) or 0,
        body = body or output,
        stderr = stderr,
      }
      response.json = maybe_decode_json(response.body)

      vim.schedule(function()
        if code ~= 0 and response.status == 0 then
          local message = stderr ~= "" and stderr or ("curl exited with code " .. tostring(code))
          callback(nil, message, response)
          return
        end

        callback(response, nil, response)
      end)
    end,
  }):start()
end

return M
