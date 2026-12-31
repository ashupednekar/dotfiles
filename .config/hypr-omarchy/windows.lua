-- Workspace for custom GPUI binaries.
-- Add absolute paths to the binaries you want on this workspace.
local gpui_workspace = "4"
local gpui_follow = false -- true = jump to the workspace when one opens
local gpui_binaries = {
  "/home/ashu/exp/gpui-hello/target/debug/gpui-hello",
}

-- GPUI leaves the Wayland app_id empty by default (class is ""), so match the
-- process executable instead of writing class-based window rules.
local gpui_exes = {}
for _, path in ipairs(gpui_binaries) do
  gpui_exes[path] = true
end

local function window_exe(pid)
  if not pid then
    return nil
  end

  local pipe = io.popen("readlink -f /proc/" .. tostring(pid) .. "/exe 2>/dev/null")
  if not pipe then
    return nil
  end

  local exe = pipe:read("*l")
  pipe:close()
  return exe
end

hl.on("window.open", function(w)
  local exe = window_exe(w.pid)
  if exe and gpui_exes[exe] then
    hl.dispatch(hl.dsp.window.move({
      window = w,
      workspace = gpui_workspace,
      follow = gpui_follow,
    }))
  end
end)
