import assert from "node:assert/strict";
import test from "node:test";
import { AwesomeEditor } from "./editor.js";
import { CTRL_E, ESC_LEFT } from "./vim-state.js";
import {
  isKittyProtocolActive,
  matchesKey,
  setKittyProtocolActive,
  stripTerminalSequences,
  visibleWidth,
} from "@earendil-works/pi-tui";

function given_minimalTui() {
  return {
    requestRender() {},
    terminal: { rows: 24 },
  };
}

function given_minimalTheme() {
  return {
    borderColor(text: string) {
      return text;
    },
    selectList: {
      selectedText: (text: string) => `\x1b[30m${text}\x1b[39m`,
      description: (text: string) => text,
      scrollInfo: (text: string) => text,
      noMatch: (text: string) => text,
    },
  };
}

function given_minimalAppKeybindings() {
  return {
    matches(_data: string, _action: string) {
      return false;
    },
  };
}

function given_baseAutocompleteProvider() {
  return {
    async getSuggestions() {
      return null;
    },
    applyCompletion(
      lines: string[],
      cursorLine: number,
      cursorCol: number,
      item: { value: string },
      prefix: string,
    ) {
      const line = lines[cursorLine] ?? "";
      const nextLines = [...lines];
      nextLines[cursorLine] =
        line.slice(0, cursorCol - prefix.length) +
        item.value +
        line.slice(cursorCol);

      return {
        lines: nextLines,
        cursorLine,
        cursorCol: cursorCol - prefix.length + item.value.length,
      };
    },
  };
}

function given_editor(
  editorMode: "emacs" | "vi" = "emacs",
  keybindings = given_minimalAppKeybindings(),
) {
  return new AwesomeEditor(
    given_minimalTui() as never,
    given_minimalTheme() as never,
    keybindings as never,
    {
      bg(_color, text) {
        return `\x1b[48;2;230;230;230m${text}\x1b[49m`;
      },
    },
    editorMode,
  );
}

for (const editorMode of ["emacs", "vi"] as const) {
  for (const kitty of [false, true]) {
    test(`awesome-editor GIVEN ${editorMode} mode and Kitty mode ${kitty} WHEN pressing Alt+Enter THEN it calls the follow-up action without adding a newline`, (t) => {
      const previousKitty = isKittyProtocolActive();
      t.after(() => setKittyProtocolActive(previousKitty));
      setKittyProtocolActive(kitty);
      const editor = given_editor(editorMode, {
        matches(data: string, action: string) {
          return (
            action === "app.message.followUp" && matchesKey(data, "alt+enter")
          );
        },
      });
      let followUps = 0;
      editor.onAction("app.message.followUp", () => followUps++);
      editor.setText("follow-up message");

      editor.handleInput("\x1b[13;3u");

      const actual = { followUps, text: editor.getText() };
      const expected = { followUps: 1, text: "follow-up message" };
      assert.deepEqual(actual, expected);
    });
  }
}

for (const editorMode of ["emacs", "vi"] as const) {
  for (const kitty of [false, true]) {
    for (const { key, action, sequence } of [
      { key: "alt+p", action: "app.model.select", sequence: "\x1b[112;3u" },
      { key: "alt+t", action: "app.session.tree", sequence: "\x1b[116;3u" },
    ] as const) {
      test(`awesome-editor GIVEN ${editorMode} mode and Kitty mode ${kitty} WHEN pressing ${key} THEN it calls ${action}`, (t) => {
        const previousKitty = isKittyProtocolActive();
        t.after(() => setKittyProtocolActive(previousKitty));
        setKittyProtocolActive(kitty);
        const editor = given_editor(editorMode, {
          matches(data: string, candidate: string) {
            return candidate === action && matchesKey(data, key);
          },
        });
        let calls = 0;
        editor.onAction(action, () => calls++);
        editor.setText("draft");

        editor.handleInput(kitty ? sequence : `\x1b${key.at(-1)}`);

        const actual = { calls, text: editor.getText() };
        const expected = { calls: 1, text: "draft" };
        assert.deepEqual(actual, expected);
      });
    }
  }

  for (const sequence of [CTRL_E, "\x1b[101;5u"]) {
    test(`awesome-editor GIVEN ${editorMode} mode and selected autocomplete WHEN pressing ${JSON.stringify(sequence)} THEN it applies completion like Tab`, () => {
      const editor = given_editor(editorMode);
      editor.setAutocompleteProvider(given_baseAutocompleteProvider() as never);
      editor.setText("/m tail");
      for (let index = 0; index < " tail".length; index++) {
        editor.handleInput(ESC_LEFT);
      }
      (editor as any).applyAutocompleteSuggestions(
        {
          items: [{ value: "/model" }, { value: "/models" }],
          prefix: "/m",
        },
        "regular",
      );
      editor.handleInput("\x1b[B");

      editor.handleInput(sequence);

      const actual = {
        text: editor.getText(),
        cursor: editor.getCursor(),
        autocomplete: editor.isShowingAutocomplete(),
      };
      const expected = {
        text: "/models tail",
        cursor: { line: 0, col: 7 },
        autocomplete: false,
      };
      assert.deepEqual(actual, expected);
    });

    for (const trigger of ["$date", "?q"]) {
      test(`awesome-editor GIVEN ${editorMode} mode and ${trigger} WHEN pressing ${JSON.stringify(sequence)} THEN it moves to line end without expansion`, () => {
        const editor = given_editor(editorMode);
        const text = `${trigger} tail`;
        editor.setText(text);
        for (let index = 0; index < " tail".length; index++) {
          editor.handleInput(ESC_LEFT);
        }

        editor.handleInput(sequence);

        const actual = { text: editor.getText(), cursor: editor.getCursor() };
        const expected = { text, cursor: { line: 0, col: text.length } };
        assert.deepEqual(actual, expected);
      });
    }
  }
}

function when_typing(editor: AwesomeEditor, text: string): void {
  for (const character of text) {
    editor.handleInput(character);
  }
}

for (const editorMode of ["emacs", "vi"] as const) {
  for (const padding of [0, 2]) {
    test(`awesome-editor GIVEN ${editorMode} mode and autocomplete with padding ${padding} WHEN rendering, navigating, and resizing THEN only the selected row has a full-width background`, () => {
      const editor = given_editor(editorMode);
      editor.setPaddingX(padding);
      editor.setAutocompleteProvider(given_baseAutocompleteProvider() as never);
      editor.setText("/");
      (
        editor as unknown as {
          applyAutocompleteSuggestions(
            suggestions: unknown,
            state: string,
          ): void;
        }
      ).applyAutocompleteSuggestions(
        {
          items: [
            { value: "settings", description: "Open settings menu" },
            { value: "model", label: "模型", description: "Select model" },
          ],
          prefix: "/",
        },
        "regular",
      );

      for (const width of [80, 20, 100]) {
        for (const selectedValue of ["settings", "模型"]) {
          const rows = editor.render(width).slice(3);
          const selectedRow = rows.find((row) =>
            stripTerminalSequences(row).includes("→ "),
          )!;
          const backgroundStart = "\x1b[48;2;230;230;230m";
          const backgroundEnd = "\x1b[49m";
          const highlightedText = selectedRow.slice(
            selectedRow.indexOf(backgroundStart) + backgroundStart.length,
            selectedRow.lastIndexOf(backgroundEnd),
          );
          const actual = {
            highlightedRows: rows.filter((row) => row.includes(backgroundStart))
              .length,
            highlightedWidth: visibleWidth(highlightedText),
            selectedValue: stripTerminalSequences(selectedRow).includes(
              `→ ${selectedValue}`,
            ),
            rowWidths: rows.map(visibleWidth),
            leftPadding: selectedRow.startsWith(
              " ".repeat(padding) + backgroundStart,
            ),
            rightPadding: selectedRow.endsWith(
              backgroundEnd + " ".repeat(padding),
            ),
          };
          const expected = {
            highlightedRows: 1,
            highlightedWidth: width - padding * 2,
            selectedValue: true,
            rowWidths: [width, width],
            leftPadding: true,
            rightPadding: true,
          };

          assert.deepEqual(actual, expected);
          editor.handleInput("\x1b[B");
        }
      }
    });
  }
}

test("awesome-editor GIVEN emacs mode and empty input WHEN alt-c is pressed THEN fenced codeblock is inserted and cursor is moved", () => {
  const editor = given_editor("emacs");

  editor.handleInput("\x1bc");
  const actual = {
    text: editor.getText(),
    cursor: editor.getCursor(),
  };

  const expected = {
    text: "```\n```",
    cursor: { line: 0, col: 3 },
  };
  assert.deepEqual(actual, expected);
});

test("awesome-editor GIVEN emacs mode and some input WHEN alt-c is pressed after a trailing newline THEN fenced codeblock is inserted and cursor is moved", () => {
  const editor = given_editor("emacs");

  when_typing(editor, "this is the first line\n");
  editor.handleInput("\x1bc");
  const actual = {
    text: editor.getText(),
    cursor: editor.getCursor(),
  };

  const expected = {
    text: "this is the first line\n```\n```",
    cursor: { line: 1, col: 3 },
  };
  assert.deepEqual(actual, expected);
});

test("awesome-editor GIVEN emacs mode and some input WHEN alt-c is pressed mid text THEN fenced codeblock is inserted and cursor is moved", () => {
  const editor = given_editor("emacs");

  when_typing(editor, "this is a mid-sentence");
  editor.handleInput("\x1bc");
  const actual = {
    text: editor.getText(),
    cursor: editor.getCursor(),
  };

  const expected = {
    text: "this is a mid-sentence```\n```",
    cursor: { line: 0, col: 3 },
  };
  assert.deepEqual(actual, expected);
});

test("awesome-editor GIVEN vi mode and indented lines WHEN using gg and G THEN jumps to Vim first-nonblank columns", () => {
  const editor = given_editor("vi");
  editor.setText("  first\none\n  last");
  editor.handleInput("\x1b");

  editor.handleInput("G");
  const actualAtLast = editor.getCursor();
  editor.handleInput("g");
  editor.handleInput("g");
  const actualAtFirst = editor.getCursor();
  const expectedAtLast = { line: 2, col: 2 };
  const expectedAtFirst = { line: 0, col: 2 };

  assert.deepEqual(actualAtLast, expectedAtLast);
  assert.deepEqual(actualAtFirst, expectedAtFirst);
});

test("awesome-editor GIVEN vi mode and Vim word units WHEN using w, b, and e THEN shares reply word navigation", () => {
  const editor = given_editor("vi");
  editor.setText("one.two  three");
  editor.handleInput("\x1b");
  editor.handleInput("0");

  editor.handleInput("w");
  const actualAfterFirstW = editor.getCursor();
  editor.handleInput("w");
  const actualAfterSecondW = editor.getCursor();
  editor.handleInput("b");
  const actualAfterB = editor.getCursor();
  editor.handleInput("0");
  editor.handleInput("e");
  const actualAfterE = editor.getCursor();
  const expectedAfterFirstW = { line: 0, col: 3 };
  const expectedAfterSecondW = { line: 0, col: 4 };
  const expectedAfterB = { line: 0, col: 3 };
  const expectedAfterE = { line: 0, col: 2 };

  assert.deepEqual(actualAfterFirstW, expectedAfterFirstW);
  assert.deepEqual(actualAfterSecondW, expectedAfterSecondW);
  assert.deepEqual(actualAfterB, expectedAfterB);
  assert.deepEqual(actualAfterE, expectedAfterE);
});

test("awesome-editor GIVEN vi mode and repeated targets WHEN using f/t with repeats THEN shares Vim character motions", () => {
  const editor = given_editor("vi");
  editor.setText("aXbXcXbX");
  editor.handleInput("\x1b");
  editor.handleInput("0");

  editor.handleInput("f");
  editor.handleInput("b");
  const actualFind = editor.getCursor();
  editor.handleInput(";");
  const actualRepeat = editor.getCursor();
  editor.handleInput(",");
  const actualReverse = editor.getCursor();
  editor.handleInput("0");
  editor.handleInput("t");
  editor.handleInput("b");
  const actualTill = editor.getCursor();
  editor.handleInput(";");
  const actualTillRepeat = editor.getCursor();
  const expectedFind = { line: 0, col: 2 };
  const expectedRepeat = { line: 0, col: 6 };
  const expectedReverse = { line: 0, col: 2 };
  editor.handleInput("F");
  editor.handleInput("b");
  const actualBackwardFind = editor.getCursor();
  editor.handleInput("$");
  editor.handleInput("T");
  editor.handleInput("b");
  const actualBackwardTill = editor.getCursor();
  const expectedTill = { line: 0, col: 1 };
  const expectedTillRepeat = { line: 0, col: 5 };
  const expectedBackwardFind = { line: 0, col: 2 };
  const expectedBackwardTill = { line: 0, col: 7 };

  assert.deepEqual(actualFind, expectedFind);
  assert.deepEqual(actualRepeat, expectedRepeat);
  assert.deepEqual(actualReverse, expectedReverse);
  assert.deepEqual(actualTill, expectedTill);
  assert.deepEqual(actualTillRepeat, expectedTillRepeat);
  assert.deepEqual(actualBackwardFind, expectedBackwardFind);
  assert.deepEqual(actualBackwardTill, expectedBackwardTill);
});

test("awesome-editor GIVEN a pending g sequence WHEN receiving another motion THEN cancels g and processes that motion", () => {
  const editor = given_editor("vi");
  editor.setText("first\nsecond\nthird");
  editor.handleInput("\x1b");
  editor.handleInput("g");
  editor.handleInput("g");

  editor.handleInput("g");
  editor.handleInput("j");

  const actual = editor.getCursor();
  const expected = { line: 1, col: 0 };

  assert.deepEqual(actual, expected);
});
