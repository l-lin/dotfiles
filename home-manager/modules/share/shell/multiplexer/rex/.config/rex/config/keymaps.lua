--
-- Prefix and configuration
--
rex.bind("ctrl+q>r", "client.config.reload")
rex.bind("ctrl+q>d", "client.notice.dismiss")

--
-- Font size
--
rex.bind("ctrl+shift+=", "client.font.increase")
rex.bind("ctrl+shift+-", "client.font.decrease")
rex.bind("ctrl+shift+0", "client.font.reset")

--
-- Sidebar
--
rex.bind("cmd+s", "client.sidebar.toggle")

--
-- Copy mode
--
---Yank the selected text/line and unselect immediately, without exiting copy mode.
local function yank_and_unselect()
  rex.client.queue("pane.copy")
  -- Different modes ensure a selection exists before the final toggle clears it.
  rex.client.queue("pane.copy_mode.select", { mode = "char" })
  rex.client.queue("pane.copy_mode.select", { mode = "line" })
  rex.client.queue("pane.copy_mode.select", { mode = "line" })
end
rex.action({
  name = "copy_and_unselect",
  title = "Copy and clear selection",
  run = yank_and_unselect,
})
rex.bind("ctrl+q>b", "pane.copy_mode.enter")
-- rex.bind("copy/y", "copy_and_unselect")
rex.bind("ctrl+shift+c", "pane.copy")
rex.bind("ctrl+shift+v", "pane.paste")

--
-- Panes
--
-- Pane layout
rex.bind("ctrl+q>v", "pane.split", { direction = "right" })
rex.bind("ctrl+q>s", "pane.split", { direction = "down" })
rex.bind("ctrl+q>shift+5", "pane.split", { direction = "right" })
rex.bind("ctrl+q>shift+'", "pane.split", { direction = "down" })
rex.bind("ctrl+q>shift+1", "pane.move_to_new_tab")
rex.bind("ctrl+q>x", "pane.close")
rex.bind("ctrl+q>z", "pane.zoom")
rex.bind("ctrl+q>ctrl+left", "pane.resize", { direction = "left" })
rex.bind("ctrl+q>ctrl+down", "pane.resize", { direction = "down" })
rex.bind("ctrl+q>ctrl+up", "pane.resize", { direction = "up" })
rex.bind("ctrl+q>ctrl+right", "pane.resize", { direction = "right" })
rex.bind("ctrl+q>shift+[", "pane.move.left")
rex.bind("ctrl+q>shift+]", "pane.move.right")
rex.bind("ctrl+q>alt+1", "pane.balance")

-- Pane focus
rex.bind("ctrl+q>left", "pane.focus.left")
rex.bind("ctrl+q>down", "pane.focus.down")
rex.bind("ctrl+q>up", "pane.focus.up")
rex.bind("ctrl+q>right", "pane.focus.right")
rex.bind("ctrl+q>o", "pane.focus_next")
-- rex.bind("ctrl+q>w", "pane.go_to")
-- rex.bind("ctrl+q>ctrl+w", "pane.go_to")

-- Floating pane
rex.bind("ctrl+q>n", "pane.new_floating")
rex.bind("ctrl+q>ctrl+n", "pane.new_floating")
rex.bind("ctrl+q>m", "pane.minimize_floating")
rex.bind("ctrl+q>ctrl+m", "pane.minimize_floating")
rex.bind("ctrl+q>shift+n", "pane.float")

--
-- Sessions
--
rex.bind("ctrl+q>shift+9", "session.previous")
rex.bind("ctrl+q>shift+0", "session.next")
rex.bind("ctrl+q>.", "session.rename")

--
-- Tabs
--
rex.bind("ctrl+q>c", "client.tab.new")
rex.bind("ctrl+q>shift+j", "client.tab.next")
rex.bind("ctrl+q>shift+k", "client.tab.previous")
rex.bind("ctrl+q>,", "client.tab.rename")
for index = 1, 9 do
  rex.bind("ctrl+q>" .. index, "client.tab.goto", { index = index })
end

--
-- Activity
--
rex.bind("ctrl+q>a", "client.sidebar.activity.toggle")
