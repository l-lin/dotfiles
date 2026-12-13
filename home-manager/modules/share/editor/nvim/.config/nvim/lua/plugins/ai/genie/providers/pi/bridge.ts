import { execFile } from "node:child_process";
import { resolve } from "node:path";
import { promisify } from "node:util";
import type { ExtensionAPI } from "@earendil-works/pi-coding-agent";
import { Type } from "typebox";

const execute = promisify(execFile);

// Replace Pi file tools with tools that use current Neovim text.
// Pi tool -> Neovim connection -> buffer or disk -> tool answer
export default function (pi: ExtensionAPI): void {
  const socket = process.env.GENIE_SOCKET;
  const id = Number(process.env.GENIE_ID);
  const nvim = process.env.GENIE_NVIM;
  if (!socket || !nvim || !Number.isSafeInteger(id) || id < 1) {
    throw new Error("Genie requires an active Neovim request.");
  }

  const path = Type.String({ minLength: 1, maxLength: 4096 });
  const text = Type.String({ maxLength: 50000 });
  const schemas = {
    read: Type.Object({
      path,
      offset: Type.Optional(Type.Integer({ minimum: 1 })),
      limit: Type.Optional(Type.Integer({ minimum: 1, maximum: 2000 })),
    }),
    edit: Type.Object({
      path,
      oldText: Type.String({ minLength: 1, maxLength: 50000 }),
      newText: text,
    }),
    write: Type.Object({ path, content: text }),
  };

  for (const operation of ["read", "edit", "write"] as const) {
    pi.registerTool({
      name: operation,
      label: operation,
      description:
        operation === "read"
          ? "Read current text, including unsaved Neovim edits. Read each file before editing it."
          : operation === "edit"
            ? "Replace unique exact oldText. Preserve concurrent edits. Read again if the edit is stale."
            : "Replace a file read earlier, or create a new file. Reject concurrent changes. Loaded buffers remain unsaved.",
      parameters: schemas[operation],
      executionMode: "sequential",
      // Send one file operation to Neovim. Return text or report the editor\'s error.
      async execute(_toolCallId, params, signal, _onUpdate, ctx) {
        const payload = JSON.stringify({
          ...params,
          path: resolve(ctx.cwd, params.path),
          operation,
          id,
        });
        if (Buffer.byteLength(payload) > 60000) {
          throw new Error("Tool input exceeds 60 KB. Use smaller edits.");
        }
        // Protect paths and text inside a Vim expression by doubling single quotes.
        const literal = (value: string): string =>
          "'" + value.replaceAll("'", "''") + "'";
        const expression = `luaeval(${literal('require("plugins.ai.genie.buffer_session").dispatch(_A)')}, ${literal(payload)})`;
        const { stdout } = await execute(
          nvim,
          ["--server", socket, "--remote-expr", expression],
          {
            signal,
            timeout: 30000,
            maxBuffer: 4 * 1024 * 1024,
          },
        );
        const result = JSON.parse(stdout) as { text?: string; error?: string };
        if (result.error) throw new Error(result.error);
        if (typeof result.text !== "string")
          throw new Error("Invalid Neovim file tool response.");
        return { content: [{ type: "text", text: result.text }], details: {} };
      },
    });
  }

  const allowed = new Set(["read", "edit", "write", "find", "ls"]);
  // Block tools that bypass shared buffers, so edits cannot silently replace unsaved text.
  pi.on("tool_call", (event) => {
    if (!allowed.has(event.toolName)) {
      return {
        block: true,
        reason: "This tool cannot access shared Neovim buffers.",
      };
    }
  });
}
