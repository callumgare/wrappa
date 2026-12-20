import { parseCast, Screen, tokenize, type Span } from './cast';
import { reduceMotion, type Run } from './motion';

/** The least time a row of a played recording is shown before the next row comes. */
const ROW_MS = 450;

/** The terminal window's output: the page's own lines, and a recorded build played. */
export class Terminal {
  constructor(readonly output: HTMLElement) {}

  clear() {
    this.output.replaceChildren();
  }

  /** Writes a line of HTML (the page's own text), scrolled into view. */
  line(html: string, className?: string) {
    const line = document.createElement('div');
    if (className) line.className = className;
    line.innerHTML = html;
    this.output.append(line);
    this.output.scrollTop = this.output.scrollHeight;
    return line;
  }

  /** A prompt, and a command typed at it a key at a time. */
  async type(prompt: string, command: string, run: Run) {
    const typed = document.createElement('span');
    this.line(`<span class="prompt">${prompt}</span> `).append(typed);
    await run.sleep(350);
    for (const key of command) {
      typed.textContent += key;
      await run.sleep(key === ' ' ? 40 : 22);
    }
  }

  /**
   * Plays a recording of a build (cast.ts) as it was recorded, but holding each row for at
   * least ROW_MS before the next: the demo builds in a fraction of a second. With reduced
   * motion, it's drawn as it ends at once.
   */
  async play(recording: string, run: Run) {
    const cast = parseCast(recording);
    const screen = new Screen(cast.width);
    const box = document.createElement('div');
    this.output.append(box);
    const draw = () => {
      const from = screen.takeChanged();
      if (from === null) return;
      while (box.children.length > from) box.lastChild!.remove();
      // The cursor's line, when nothing's on it, is where the page's next prompt goes.
      const lines = screen.lines.slice(from);
      if (lines.length && !lines[lines.length - 1].length && screen.row === screen.lines.length - 1) lines.pop();
      for (const line of lines) box.append(lineElement(line));
      this.output.scrollTop = this.output.scrollHeight;
    };
    if (reduceMotion) {
      for (const frame of cast.frames) tokenize(frame.data).forEach((token) => screen.apply(token));
      return draw();
    }
    const start = performance.now();
    // How far the holds have put playing behind the recording
    let behind = 0;
    let lastRow = start - ROW_MS;
    let changed = false;
    const hold = async () => {
      draw();
      const wait = lastRow + ROW_MS - performance.now();
      if (wait > 0) {
        await run.sleep(wait);
        behind += wait;
      }
      lastRow = performance.now();
      changed = false;
    };
    for (const frame of cast.frames) {
      const wait = start + behind + frame.time * 1000 - performance.now();
      if (wait > 0) await run.sleep(wait);
      run.check();
      const tokens = tokenize(frame.data);
      // A frame that adds a row first holds what's there: a live row it redraws included.
      const trial = screen.clone();
      if (tokens.some((token) => (trial.grows(token) ? true : (trial.apply(token), false)))) await hold();
      for (const token of tokens) {
        if (screen.grows(token)) {
          if (changed) await hold();
          changed = true;
        } else if (token.kind === 'text' || token.kind === 'clear') changed = true;
        screen.apply(token);
      }
      draw();
    }
  }
}

/** A recorded line: its spans, each with its classes, a link in an <a> when it's to the web. */
function lineElement(line: Span[]) {
  const element = document.createElement('div');
  for (const span of line) {
    const web = span.link && /^https?:/.test(span.link);
    const part = document.createElement(web ? 'a' : 'span');
    part.textContent = span.text;
    if (span.classes) part.className = span.classes;
    if (span.link) {
      part.classList.add('link');
      if (web) Object.assign(part, { href: span.link, target: '_blank', rel: 'noopener' });
      else part.title = span.link.replace(/^file:\/\//, '');
    }
    element.append(part);
  }
  return element;
}
