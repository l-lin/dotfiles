/**
 * AwesomeEditor supports vi and emacs editing modes.
 */

import {
  CustomEditor,
  type KeybindingsManager,
  type Theme,
} from "@earendil-works/pi-coding-agent";
import {
  Key,
  matchesKey,
  truncateToWidth,
  visibleWidth,
  type EditorTheme,
  type TUI,
} from "@earendil-works/pi-tui";

import type { CharMotion, LastCharMotion } from "../vim/types.js";
import type { AwesomeEditorMode } from "./settings.js";
import {
  type Mode,
  type PendingMotion,
  type PendingOperator,
  type PendingG,
  NORMAL_KEYS,
  CHAR_MOTION_KEYS,
  ESC_LEFT,
  ESC_RIGHT,
  ESC_DELETE,
  CTRL_A,
  CTRL_E,
  CTRL_K,
  NEWLINE,
  ESC_UP,
  ESC_DOWN,
} from "./vim-state.js";
import {
  findCharMotionTarget,
  findWordMotionTarget,
  firstNonBlankColumn,
  isPrintableAscii,
  reverseCharMotion,
} from "../vim/motions.js";

export class AwesomeEditor extends CustomEditor {
  private editorMode: AwesomeEditorMode;
  private autocompleteWidth = 1;
  private viMode: Mode = "insert";
  private pendingMotion: PendingMotion = null;
  private pendingOperator: PendingOperator = null;
  private pendingG: PendingG = null;
  private lastCharMotion: LastCharMotion | null = null;

  constructor(
    tui: TUI,
    theme: EditorTheme,
    keybindings: KeybindingsManager,
    activeTheme: Pick<Theme, "bg">,
    editorMode: AwesomeEditorMode = "vi",
  ) {
    // Pi's autocomplete styles selected text but does not apply selectedBg.
    super(
      tui,
      {
        ...theme,
        selectList: {
          ...theme.selectList,
          selectedText: (text) => {
            const selectedText = theme.selectList.selectedText(text);
            const padding = " ".repeat(
              Math.max(0, this.autocompleteWidth - visibleWidth(selectedText)),
            );
            return activeTheme.bg("selectedBg", selectedText + padding);
          },
        },
      },
      keybindings,
    );
    this.editorMode = editorMode;
  }

  handleInput(data: string): void {
    if (
      (this.editorMode === "emacs" || this.viMode === "insert") &&
      matchesKey(data, Key.ctrl("e")) &&
      this.isShowingAutocomplete()
    ) {
      super.handleInput("\t");
      return;
    }

    if (this.editorMode === "emacs") {
      this.handleEmacsInputMode(data);
      return;
    }

    this.handleVimInputMode(data);
  }

  private handleEmacsInputMode(data: string): void {
    if (this.handleEmacsShortcuts(data)) {
      return;
    }

    super.handleInput(data);
  }

  private handleVimInputMode(data: string): void {
    if (matchesKey(data, "escape")) return this.handleEscape();

    if (this.viMode === "insert") {
      if (this.handleInsertModeShortcut(data)) {
        return;
      }

      super.handleInput(data);
      return;
    }

    if (this.pendingG) return this.handlePendingG(data);
    if (this.pendingMotion) return this.handlePendingMotion(data);
    if (this.pendingOperator === "d") return this.handlePendingDelete(data);
    if (this.pendingOperator === "c") return this.handlePendingChange(data);

    this.handleNormalMode(data);
  }

  private handleEmacsShortcuts(data: string): boolean {
    if (matchesKey(data, Key.alt("c")) || data === "\x1bc") {
      this.insertFencedCodeblock();
      return true;
    }
    return false;
  }

  private insertFencedCodeblock() {
    this.insertTextAtCursor("```\n```");
    const cursor = this.getCursor();
    // 4th column because ``` takes 3 columns
    this.setCursorPosition(cursor.line - 1, 3);
  }

  private setCursorPosition(line: number, col: number): void {
    const editor = this as any;
    editor.state.cursorLine = line;
    editor.setCursorCol(col);
  }

  // ─── Escape / mode transitions ───────────────────────────────────────────────

  private handleInsertModeShortcut(data: string): boolean {
    if (matchesKey(data, Key.shiftAlt("a")) || data === "\x1bA") {
      super.handleInput(CTRL_E);
      return true;
    }
    if (matchesKey(data, Key.shiftAlt("i")) || data === "\x1bI") {
      super.handleInput(CTRL_A);
      return true;
    }
    if (matchesKey(data, Key.alt("o")) || data === "\x1bo") {
      super.handleInput(CTRL_E);
      super.handleInput(NEWLINE);
      return true;
    }
    if (matchesKey(data, Key.shiftAlt("o")) || data === "\x1bO") {
      super.handleInput(CTRL_A);
      super.handleInput(NEWLINE);
      super.handleInput(ESC_UP);
      return true;
    }
    return false;
  }

  private handleEscape(): void {
    if (this.pendingG || this.pendingMotion || this.pendingOperator) {
      this.pendingG = null;
      this.pendingMotion = null;
      this.pendingOperator = null;
      return;
    }
    if (this.viMode === "insert") {
      this.viMode = "normal";
    } else {
      super.handleInput("\x1b"); // pass through to abort agent
    }
  }

  // ─── Pending state handlers ──────────────────────────────────────────────────

  private handlePendingMotion(data: string): void {
    const motion = this.pendingMotion;
    this.pendingMotion = null;
    if (!motion || !isPrintableAscii(data)) {
      this.pendingOperator = null;
      return;
    }

    if (this.pendingOperator === "d") {
      this.deleteWithCharMotion(motion, data);
      this.pendingOperator = null;
    } else if (this.pendingOperator === "c") {
      this.deleteWithCharMotion(motion, data);
      this.pendingOperator = null;
      this.viMode = "insert";
    } else {
      this.executeCharMotion(motion, data);
    }
  }

  private handlePendingDelete(data: string): void {
    if (data === "d") {
      this.deleteLine();
      this.pendingOperator = null;
      return;
    }

    if (CHAR_MOTION_KEYS.has(data)) {
      this.pendingMotion = data as CharMotion;
      return;
    }

    // Unknown motion: cancel operator (vim behaviour)
    this.pendingOperator = null;
    this.deleteWithMotion(data);
  }

  private handlePendingChange(data: string): void {
    if (data === "c") {
      this.deleteLine();
      this.pendingOperator = null;
      this.viMode = "insert";
      return;
    }

    if (CHAR_MOTION_KEYS.has(data)) {
      this.pendingMotion = data as CharMotion;
      return;
    }

    // Unknown motion: cancel operator (vim behaviour)
    this.pendingOperator = null;
    if (this.deleteWithMotion(data)) {
      this.viMode = "insert";
    }
  }

  private handlePendingG(data: string): void {
    this.pendingG = null;
    if (data === "g") {
      this.moveToLine(0);
      return;
    }

    // A non-g key cancels the sequence, then starts its own normal command.
    this.handleNormalMode(data);
  }

  // ─── Normal mode dispatch ────────────────────────────────────────────────────

  private handleNormalMode(data: string): void {
    if (data === "d") {
      this.pendingOperator = "d";
      return;
    }

    if (data === "c") {
      this.pendingOperator = "c";
      return;
    }

    if (CHAR_MOTION_KEYS.has(data)) {
      this.pendingMotion = data as CharMotion;
      return;
    }

    if (this.handleCharMotionRepeat(data)) return;
    if (this.handleGCommand(data)) return;
    if (this.handleWordMotion(data)) return;
    if (data === "_") {
      this.moveToFirstNonBlank();
      return;
    }
    if (data in NORMAL_KEYS) {
      this.handleMappedKey(data);
      return;
    }

    // Swallow printable chars; pass control sequences through
    if (data.length === 1 && data.charCodeAt(0) >= 32) return;
    super.handleInput(data);
  }

  private handleCharMotionRepeat(data: string): boolean {
    if (!this.lastCharMotion) return false;

    if (data === ";") {
      this.executeCharMotion(
        this.lastCharMotion.motion,
        this.lastCharMotion.char,
        false,
      );
      return true;
    }

    if (data === ",") {
      this.executeCharMotion(
        reverseCharMotion(this.lastCharMotion.motion),
        this.lastCharMotion.char,
        false,
      );
      return true;
    }

    return false;
  }

  private handleGCommand(data: string): boolean {
    if (data === "g") {
      this.pendingG = "g";
      return true;
    }

    if (data === "G") {
      this.moveToLine(this.getLines().length - 1);
      return true;
    }

    return false;
  }

  private handleWordMotion(data: string): boolean {
    if (data === "w") {
      this.moveWord("forward", "start");
      return true;
    }

    if (data === "b") {
      this.moveWord("backward", "start");
      return true;
    }

    if (data === "e") {
      this.moveWord("forward", "end");
      return true;
    }

    return false;
  }

  private handleMappedKey(key: string): void {
    const enterInsertMode = () => {
      this.viMode = "insert";
    };

    switch (key) {
      case "i":
        enterInsertMode();
        break;
      case "a":
        enterInsertMode();
        super.handleInput(ESC_RIGHT);
        break;
      case "A":
        enterInsertMode();
        super.handleInput(CTRL_E);
        break;
      case "I":
        enterInsertMode();
        super.handleInput(CTRL_A);
        break;
      case "o":
        super.handleInput(CTRL_E);
        super.handleInput(NEWLINE);
        enterInsertMode();
        break;
      case "O":
        super.handleInput(CTRL_A);
        super.handleInput(NEWLINE);
        super.handleInput(ESC_UP);
        enterInsertMode();
        break;
      case "C":
        super.handleInput(CTRL_K);
        enterInsertMode();
        break;
      case "S":
        super.handleInput(CTRL_A);
        super.handleInput(CTRL_K);
        enterInsertMode();
        break;
      case "s":
        super.handleInput(ESC_DELETE);
        enterInsertMode();
        break;
      default: {
        const seq = NORMAL_KEYS[key];
        if (seq) super.handleInput(seq);
      }
    }
  }

  // ─── Motion execution ────────────────────────────────────────────────────────

  private executeCharMotion(
    motion: CharMotion,
    targetChar: string,
    saveMotion = true,
  ): void {
    const line = this.getLines()[this.getCursor().line] ?? "";
    const col = this.getCursor().col;
    const targetCol = findCharMotionTarget(
      line.split(""),
      col,
      motion,
      targetChar,
      !saveMotion,
    );

    if (targetCol === null) return;

    if (saveMotion) {
      this.lastCharMotion = { motion, char: targetChar };
    }

    if (targetCol !== col) {
      this.moveCursorBy(targetCol - col);
    }
  }

  private moveCursorBy(delta: number): void {
    const seq = delta > 0 ? ESC_RIGHT : ESC_LEFT;
    for (let i = 0; i < Math.abs(delta); i++) super.handleInput(seq);
  }

  /** Move cursor to the first nonblank unit of the given line (0-indexed). */
  private moveToLine(targetLine: number): void {
    const currentLine = this.getCursor().line;
    const delta = targetLine - currentLine;
    const seq = delta > 0 ? ESC_DOWN : ESC_UP;
    for (let i = 0; i < Math.abs(delta); i++) super.handleInput(seq);

    this.moveToFirstNonBlank(targetLine);
  }

  private moveToFirstNonBlank(targetLine = this.getCursor().line): void {
    super.handleInput(CTRL_A);
    const line = this.getLines()[targetLine] ?? "";
    const targetColumn = firstNonBlankColumn(line.split(""));
    this.moveCursorBy(targetColumn);
  }

  private moveWord(
    direction: "forward" | "backward",
    target: "start" | "end",
  ): void {
    const cursor = this.getCursor();
    const targetPosition = findWordMotionTarget(
      this.getMotionLines(),
      { line: cursor.line, column: cursor.col },
      direction,
      target,
    );
    const deltaLine = targetPosition.line - cursor.line;
    if (deltaLine !== 0) {
      const seq = deltaLine > 0 ? ESC_DOWN : ESC_UP;
      for (let i = 0; i < Math.abs(deltaLine); i++) super.handleInput(seq);
      super.handleInput(CTRL_A);
      this.moveCursorBy(targetPosition.column);
    } else {
      this.moveCursorBy(targetPosition.column - cursor.col);
    }
  }

  private getMotionLines(): string[][] {
    return this.getLines().map((line) => line.split(""));
  }

  // ─── Delete helpers ──────────────────────────────────────────────────────────

  private deleteLine(): void {
    super.handleInput(CTRL_A);
    super.handleInput(CTRL_K);
  }

  private deleteWithMotion(motion: string): boolean {
    const cursor = this.getCursor();
    const line = this.getLines()[cursor.line] ?? "";
    let targetCol: number | null = null;
    let inclusive = false;

    switch (motion) {
      case "w":
      case "b":
      case "e": {
        const target = findWordMotionTarget(
          [line.split("")],
          { line: 0, column: cursor.col },
          motion === "b" ? "backward" : "forward",
          motion === "b" || motion === "w" ? "start" : "end",
        );
        targetCol = target.column;
        inclusive = motion === "e";
        break;
      }
      case "$":
        targetCol = line.length;
        break;
      case "0":
        targetCol = 0;
        break;
      default:
        return false;
    }
    this.deleteRange(cursor.col, targetCol, inclusive);
    return true;
  }

  private deleteWithCharMotion(motion: CharMotion, targetChar: string): void {
    const line = this.getLines()[this.getCursor().line] ?? "";
    const col = this.getCursor().col;
    const targetCol = findCharMotionTarget(
      line.split(""),
      col,
      motion,
      targetChar,
    );
    if (targetCol === null) return;
    this.lastCharMotion = { motion, char: targetChar };
    this.deleteRange(col, targetCol, true);
  }

  private deleteRange(
    col: number,
    targetCol: number,
    inclusive: boolean,
  ): void {
    if (targetCol === col) return;

    const isForward = targetCol > col;
    const count = Math.abs(targetCol - col) + (inclusive ? 1 : 0);

    if (!isForward) {
      this.moveCursorBy(targetCol - col);
    }

    for (let i = 0; i < count; i++) {
      super.handleInput(ESC_DELETE);
    }
  }

  // ─── Rendering ───────────────────────────────────────────────────────────────

  render(width: number): string[] {
    const maxPadding = Math.max(0, Math.floor((width - 1) / 2));
    const padding = Math.min(this.getPaddingX(), maxPadding);
    this.autocompleteWidth = Math.max(1, width - padding * 2);
    const lines = super.render(width);
    if (this.editorMode === "emacs" || lines.length === 0) return lines;
    const label = this.getModeLabel();
    if (visibleWidth(lines[0]!) >= label.length) {
      lines[0] = label + truncateToWidth(lines[0]!, width - label.length, "");
    }
    return lines;
  }

  private getModeLabel(): string {
    if (this.viMode === "insert") return "❯ ";
    if (this.pendingOperator && this.pendingMotion)
      return `❮ ${this.pendingOperator}${this.pendingMotion}_ `;
    if (this.pendingOperator) return `❮ ${this.pendingOperator}_ `;
    if (this.pendingMotion) return `❮ ${this.pendingMotion}_ `;
    if (this.pendingG) return `❮ g_ `;
    return "❮ ";
  }
}
