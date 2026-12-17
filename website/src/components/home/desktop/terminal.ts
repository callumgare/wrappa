import { reduceMotion, type Run } from './motion';

const SPINNER = '⠋⠙⠹⠸⠼⠴⠦⠧⠇⠏';

/** The terminal window's output: lines written as a build would write them. */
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

  /** A line ending in a spinner while `ms` passes, then a tick. */
  async step(html: string, ms: number, run: Run) {
    const spinner = document.createElement('span');
    this.line(`${html}  `).append(spinner);
    let frame = 0;
    spinner.textContent = SPINNER[0];
    const timer = reduceMotion ? 0 : setInterval(() => (spinner.textContent = SPINNER[++frame % SPINNER.length]), 80);
    try {
      await run.sleep(ms);
    } finally {
      clearInterval(timer);
    }
    spinner.className = 'ok';
    spinner.textContent = '✓';
  }
}
