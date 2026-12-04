-- Run as `nvim --headless -u NONE -l scripts/peek.lua <address>` by lua/nvim-proc-mgr/peek.lua.
-- Connects to another nvim, asks it a few read-only questions over RPC and prints one JSON object
-- on stdout. Nothing it asks changes the target's state. A target that does not answer leaves
-- this process hanging; the parent kills it after its timeout.
local address = arg[1]
local function out(t)
  io.stdout:write(vim.json.encode(t))
  vim.cmd "qa!"
end

if not address or address == "" then
  return out { error = "no address" }
end

local mode = address:find "^[%w_.%-]+:%d+$" and "tcp" or "pipe"
local ok, chan = pcall(vim.fn.sockconnect, mode, address, { rpc = true })
if not ok or chan == 0 then
  return out { error = "cannot connect to " .. address }
end

-- Runs inside the target. Only reads.
local ASK = [[
local api = vim.api
local cur = api.nvim_get_current_buf()
local listed, modified, names = 0, 0, {}
for _, b in ipairs(api.nvim_list_bufs()) do
  if vim.bo[b].buflisted then
    listed = listed + 1
    if vim.bo[b].modified then
      modified = modified + 1
      names[#names + 1] = vim.fn.fnamemodify(api.nvim_buf_get_name(b), ":~:.")
    end
  end
end
local jobs, terminals = {}, 0
for _, c in ipairs(api.nvim_list_chans()) do
  if c.stream == "job" or c.mode == "terminal" then
    jobs[#jobs + 1] = { argv = c.argv or {} }
    if c.mode == "terminal" then terminals = terminals + 1 end
  end
end
local msgs = {}
local okm, res = pcall(api.nvim_exec2, "messages", { output = true })
if okm and res.output then
  msgs = vim.split(res.output, "\n", { plain = true, trimempty = true })
end
local m = api.nvim_get_mode()
local name = api.nvim_buf_get_name(cur)
return {
  mode = m.mode,
  blocking = m.blocking,
  buffer = {
    name = name ~= "" and vim.fn.fnamemodify(name, ":~:.") or "[No Name]",
    line = api.nvim_win_get_cursor(0)[1],
    modified = vim.bo[cur].modified,
  },
  listed = listed,
  modified = modified,
  modified_names = names,
  jobs = jobs,
  terminals = terminals,
  uis = #api.nvim_list_uis(),
  messages = vim.list_slice(msgs, math.max(1, #msgs - 4)),
}
]]

local rok, res = pcall(vim.rpcrequest, chan, "nvim_exec_lua", ASK, {})
if not rok then
  return out { error = tostring(res) }
end
out(res)
