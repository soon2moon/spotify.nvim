local ok, commands = pcall(require, "spotify.commands")
if ok then
  commands.setup()
end
