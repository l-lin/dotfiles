local function quote(value)
  return "'" .. value:gsub("'", "'\\''") .. "'"
end

return function(spec_path, bdd)
  local describe, it, assert = bdd.describe, bdd.it, bdd.assert
  if vim and type(describe) == "function" then
    return false
  end

  if not vim then
    describe("Genie Neovim integration: " .. spec_path:match("([^/]+)$"), function()
      it("GIVEN Neovim WHEN the BDD suite runs THEN all checks pass", function()
        -- LuaJIT needs matching native Busted dependencies, not the plain Lua versions.
        local run = "GENIE_TEST_LUA_PATH=\"$(luajit -e 'io.write(package.path)')\" "
          .. "GENIE_TEST_LUA_CPATH=\"$(luajit -e 'io.write(package.cpath)')\" "
          .. "nvim --headless -u NONE -l " .. quote(spec_path)
        local command = "nix-shell -p 'luajit.withPackages (packages: [ packages.busted ])' --run "
          .. quote(run) .. " 2>&1"
        local process = assert(io.popen(command))
        local output = process:read("*a")
        local actual, _, code = process:close()
        local expected = true
        assert.are.equal(expected, actual, "Neovim exited with " .. tostring(code) .. ":\n" .. output)
      end)
    end)
    return true
  end

  local lua_root = spec_path:match("^(.*)/plugins/")
  package.path = lua_root .. "/?.lua;" .. lua_root .. "/?/init.lua;"
    .. (vim.env.GENIE_TEST_LUA_PATH or package.path)
  package.cpath = vim.env.GENIE_TEST_LUA_CPATH or package.cpath
  arg = { spec_path }
  require("busted.runner")({ standalone = false })
  vim.cmd("qa!")
  return true
end
