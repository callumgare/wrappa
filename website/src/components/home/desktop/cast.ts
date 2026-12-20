// An asciicast v2 recording of `wrappa build`'s table (`wrappa replay --cast`, which
// Scripts/build-website writes from a real build of website/demo/), read as a terminal would
// draw it, for the home page's terminal (terminal.ts). It reads only what the table writes:
// text and line ends, SGR colours, OSC 8 links, and going back up over the live rows to redraw
// them (`ESC [ <n> F`, then `ESC [ J`). The cursor's and synchronized output's modes are
// skipped; anything else is `unknown`, which website/scripts/terminal.test.mjs fails on.
//
// Plain TypeScript that Node runs as it is (types only, erased), so the test reads this file.

/** The recording: the terminal's size, and what was written to it, at seconds since the start. */
export interface Cast {
  width: number;
  height: number;
  frames: { time: number; data: string }[];
}

/** Text in one style: its classes (`b`, `f`, `i`, `u`, `c31`…), and the link it's in. */
export interface Span {
  text: string;
  classes: string;
  link: string | null;
}

/** One piece of what a frame writes. */
export type Token =
  | { kind: 'text'; text: string }
  | { kind: 'newline' }
  | { kind: 'up'; rows: number }
  | { kind: 'clear' }
  | { kind: 'sgr'; params: number[] }
  | { kind: 'link'; url: string | null }
  | { kind: 'skipped' }
  | { kind: 'unknown'; sequence: string };

export function parseCast(text: string): Cast {
  const [first, ...rest] = text.split('\n').filter((line) => line.trim() !== '');
  const header = JSON.parse(first ?? '{}');
  if (header.version !== 2) throw new Error('not an asciicast v2 recording');
  const frames: Cast['frames'] = [];
  for (const line of rest) {
    const [time, type, data] = JSON.parse(line);
    if (type === 'o') frames.push({ time, data });
  }
  return { width: header.width, height: header.height, frames };
}

const ESC = '\u001b';
// The modes the table sets and resets: the cursor hidden (25), synchronized output (2026).
const SKIPPED = new Set(['?25h', '?25l', '?2026h', '?2026l']);

/** A frame's bytes as tokens. */
export function tokenize(data: string): Token[] {
  const tokens: Token[] = [];
  let i = 0;
  let text = '';
  const flush = () => {
    if (text) tokens.push({ kind: 'text', text });
    text = '';
  };
  while (i < data.length) {
    const c = data[i];
    if (c === '\r' && data[i + 1] === '\n') {
      flush();
      tokens.push({ kind: 'newline' });
      i += 2;
    } else if (c === '\n') {
      flush();
      tokens.push({ kind: 'newline' });
      i += 1;
    } else if (c === ESC && data[i + 1] === '[') {
      flush();
      let end = i + 2;
      while (end < data.length && !/[\x40-\x7e]/.test(data[end])) end++;
      const params = data.slice(i + 2, end);
      const final = data[end];
      const sequence = data.slice(i, end + 1);
      if (final === 'm' && /^[\d;]*$/.test(params)) {
        tokens.push({ kind: 'sgr', params: params === '' ? [0] : params.split(';').map((p) => Number(p || 0)) });
      } else if (final === 'F' && /^\d*$/.test(params)) {
        tokens.push({ kind: 'up', rows: Number(params || 1) });
      } else if (final === 'J' && (params === '' || params === '0')) {
        tokens.push({ kind: 'clear' });
      } else if ((final === 'h' || final === 'l') && SKIPPED.has(params + final)) {
        tokens.push({ kind: 'skipped' });
      } else {
        tokens.push({ kind: 'unknown', sequence });
      }
      i = end + 1;
    } else if (c === ESC && data[i + 1] === ']') {
      flush();
      // To BEL or ST (ESC \)
      let end = i + 2;
      while (end < data.length && data[end] !== '\u0007' && !(data[end] === ESC && data[end + 1] === '\\')) end++;
      const command = data.slice(i + 2, end);
      const sequence = data.slice(i, end + (data[end] === ESC ? 2 : 1));
      const link = command.match(/^8;[^;]*;(.*)$/s);
      tokens.push(link ? { kind: 'link', url: link[1] || null } : { kind: 'unknown', sequence });
      i += sequence.length;
    } else if (c < ' ' || c === '\u007f') {
      flush();
      tokens.push({ kind: 'unknown', sequence: c });
      i += 1;
    } else {
      text += c;
      i += 1;
    }
  }
  flush();
  return tokens;
}

/** The columns a line takes. The table's characters are one column each (no wide ones). */
const columns = (line: Span[]) => line.reduce((n, span) => n + [...span.text].length, 0);

/**
 * The terminal's screen, as lines: each line ended by a line end, the last the cursor's. A line
 * wider than the terminal takes more of its rows, as a terminal wraps it, which `up` counts.
 */
export class Screen {
  lines: Span[][] = [[]];
  /** The cursor's line: text is written at its end. */
  row = 0;
  /** The lowest line any text or line end has been written on. */
  furthest = -1;
  /** The first line changed since `takeChanged`. */
  changedFrom = Infinity;
  #classes: string[] = [];
  #fg: string | null = null;
  #link: string | null = null;
  readonly width: number;

  constructor(width: number) {
    this.width = width;
  }

  clone() {
    const copy = new Screen(this.width);
    copy.lines = this.lines.map((line) => line.map((span) => ({ ...span })));
    copy.row = this.row;
    copy.furthest = this.furthest;
    return copy;
  }

  /** Whether `token` writes on a line below every line written so far. */
  grows(token: Token) {
    return (token.kind === 'text' || token.kind === 'newline') && this.row > this.furthest;
  }

  apply(token: Token) {
    switch (token.kind) {
      case 'text': {
        this.#mark();
        const line = this.lines[this.row];
        const classes = [...this.#classes, ...(this.#fg ? [this.#fg] : [])].join(' ');
        const last = line[line.length - 1];
        if (last && last.classes === classes && last.link === this.#link) last.text += token.text;
        else line.push({ text: token.text, classes, link: this.#link });
        break;
      }
      case 'newline':
        this.#mark();
        this.row++;
        if (this.row === this.lines.length) this.lines.push([]);
        break;
      case 'up': {
        // Back over `rows` of the terminal's rows, to the start of the line they begin on.
        let rows = token.rows;
        while (rows > 0 && this.row > 0) {
          this.row--;
          rows -= Math.max(1, Math.ceil(columns(this.lines[this.row]) / this.width));
        }
        break;
      }
      case 'clear':
        this.lines.splice(this.row + 1);
        this.lines[this.row] = [];
        this.changedFrom = Math.min(this.changedFrom, this.row);
        break;
      case 'sgr':
        for (const p of token.params) this.#sgr(p);
        break;
      case 'link':
        this.#link = token.url;
        break;
    }
  }

  /** The first line changed since the last call, or null when none has. */
  takeChanged() {
    const from = this.changedFrom;
    this.changedFrom = Infinity;
    return from === Infinity ? null : from;
  }

  /** The screen as text, the cursor's line left out when nothing's on it. */
  text() {
    const lines = this.lines.map((line) => line.map((span) => span.text).join(''));
    if (lines[lines.length - 1] === '') lines.pop();
    return lines.join('\n');
  }

  #mark() {
    this.furthest = Math.max(this.furthest, this.row);
    this.changedFrom = Math.min(this.changedFrom, this.row);
  }

  #sgr(p: number) {
    const set = (name: string, on: boolean) => {
      this.#classes = this.#classes.filter((c) => c !== name);
      if (on) this.#classes.push(name);
    };
    if (p === 0) {
      this.#classes = [];
      this.#fg = null;
    } else if (p === 1) set('b', true);
    else if (p === 2) set('f', true);
    else if (p === 3) set('i', true);
    else if (p === 4) set('u', true);
    else if (p === 22) (set('b', false), set('f', false));
    else if (p === 23) set('i', false);
    else if (p === 24) set('u', false);
    else if ((p >= 30 && p <= 37) || (p >= 90 && p <= 97)) this.#fg = `c${p}`;
    else if (p === 39) this.#fg = null;
  }
}
