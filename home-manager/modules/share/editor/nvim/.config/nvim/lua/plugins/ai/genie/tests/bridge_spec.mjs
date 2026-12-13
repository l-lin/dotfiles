import assert from "node:assert/strict";
import { pathToFileURL } from "node:url";

const { loadExtensions } = await import(
  pathToFileURL(process.env.GENIE_TEST_LOADER)
);
const bridge = process.env.GENIE_TEST_BRIDGE;
const path = process.env.GENIE_TEST_FILE;
const actual = await loadExtensions([bridge], process.cwd());
const expected = [];
assert.deepEqual(actual.errors, expected);
const extension = actual.extensions[0];
assert.deepEqual([...extension.tools.keys()], ["read", "edit", "write"]);
const ctx = { cwd: process.cwd() };
const when_tool = (name, params) =>
  extension.tools
    .get(name)
    .definition.execute("test", params, undefined, undefined, ctx);

// GIVEN unsaved text, WHEN the real Pi extension reads it, THEN it returns current buffer text.
const read = await when_tool("read", { path });
assert.match(read.content[0].text, /local/);
const edit = await when_tool("edit", {
  path,
  oldText: "local",
  newText: "agent's λ text",
});
assert.match(edit.content[0].text, /unsaved buffer/);
const again = await when_tool("read", { path });
assert.match(again.content[0].text, /agent's λ text/);
await assert.rejects(
  when_tool("edit", { path, oldText: "local", newText: "stale" }),
  /Stale edit/,
);
const gate = extension.handlers.get("tool_call")[0];
assert.equal(gate({ toolName: "bash" }).block, true);
assert.equal(gate({ toolName: "read" }), undefined);
// GIVEN Insert mode in an independent editor, WHEN the agent edits, THEN typing mode remains active.
const { spawn, execFile } = await import("node:child_process");
const { promisify } = await import("node:util");
const { writeFile, rm } = await import("node:fs/promises");
const { resolve, dirname } = await import("node:path");
const { setTimeout: delay } = await import("node:timers/promises");
const execute = promisify(execFile);
const socket = resolve(".sandbox/2026-12-13-shared-buffers/insert.sock");
const insertFile = resolve(".sandbox/2026-12-13-shared-buffers/insert.txt");
await rm(socket, { force: true });
await writeFile(insertFile, "alpha\nbeta\ngamma\n");
const luaRoot = resolve(dirname(bridge), "../../../../../") + "/?.lua;";
const setup = `package.path=${JSON.stringify(luaRoot)}..package.path; vim.cmd.edit(${JSON.stringify(insertFile)}); local env=require('plugins.ai.genie.buffer_session').start({id=777,path=${JSON.stringify(insertFile)},kind='!'}); vim.g.shared_socket=env.GENIE_SOCKET; vim.api.nvim_win_set_cursor(0,{3,3})`;
const editor = spawn(
  process.env.GENIE_NVIM,
  [
    "--headless",
    "-n",
    "-u",
    "NONE",
    "--listen",
    socket,
    "-c",
    "lua " + setup,
    "-c",
    "startinsert",
  ],
  { stdio: "ignore" },
);
try {
  let sharedSocket;
  for (let attempt = 0; attempt < 100; attempt++) {
    try {
      sharedSocket = (
        await execute(process.env.GENIE_NVIM, [
          "--server",
          socket,
          "--remote-expr",
          "g:shared_socket",
        ])
      ).stdout.trim();
      break;
    } catch {
      await delay(20);
    }
  }
  assert.ok(sharedSocket, "Independent Neovim did not start");
  process.env.GENIE_SOCKET = sharedSocket;
  process.env.GENIE_ID = "777";
  const loaded = await loadExtensions([bridge], process.cwd());
  assert.deepEqual(loaded.errors, []);
  const when_insert_tool = (name, params) =>
    loaded.extensions[0].tools
      .get(name)
      .definition.execute("insert", params, undefined, undefined, ctx);
  const when_expression = async (expression) =>
    (
      await execute(process.env.GENIE_NVIM, [
        "--server",
        socket,
        "--remote-expr",
        expression,
      ])
    ).stdout.trim();
  assert.equal(await when_expression("mode()"), "i");
  await when_insert_tool("read", { path: insertFile });
  await when_insert_tool("edit", {
    path: insertFile,
    oldText: "alpha",
    newText: "AGENT alpha",
  });
  assert.equal(await when_expression("mode()"), "i");
  assert.equal(await when_expression("line('.')"), "3");
  assert.equal(await when_expression("col('.')"), "4");
  assert.match(
    (await when_insert_tool("read", { path: insertFile })).content[0].text,
    /AGENT alpha/,
  );
} finally {
  editor.kill("SIGTERM");
  await new Promise((resolve) => editor.once("exit", resolve));
}
console.log("Passed real Pi extension, transport, and Insert mode checks");
