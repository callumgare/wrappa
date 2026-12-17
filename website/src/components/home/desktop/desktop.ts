// The hero's desktop (Desktop.astro): Build plays the demo's build in a terminal, then the
// app's icon appears and a cursor opens it.
import { AppIcon } from './app-icon';
import { Dock } from './dock';
import { Cancelled, duration, Run, sleep } from './motion';
import { Preview } from './preview';
import { Terminal } from './terminal';
import { Windows } from './windows';

class HomeDesktop extends HTMLElement {
  readonly #q = <T extends Element = HTMLElement>(selector: string) => this.querySelector<T>(selector)!;
  readonly dock = new Dock(this.#q('.dock'));
  readonly windows = new Windows(this, this.dock, () => this.preview?.refresh());
  readonly editor = this.windows.get('editor');
  readonly term = this.windows.get('term');
  readonly app = this.windows.get('app');
  readonly terminal = new Terminal(this.#q('.output'));
  readonly scene = this.#q('.scene');
  readonly stack = this.#q<SVGSVGElement>('.stack');
  readonly button = this.#q<HTMLButtonElement>('.build');
  readonly cursor = this.#q<SVGElement>('.cursor');
  readonly preview: Preview = new Preview(
    this.editor,
    this.scene,
    this.#q('.line-help'),
    () => !this.button.disabled && (!this.preview.built || this.windows.isKey(this.editor)),
  );
  readonly icon = new AppIcon(this.#q('.app-icon'), this, this.#q('.portal'), this.dataset.download, () => this.launch());
  #run = new Run();

  connectedCallback() {
    this.button.addEventListener('click', () => this.build());
    addEventListener('keydown', (e) => {
      if ((e.metaKey || e.ctrlKey) && e.key.toLowerCase() === 'b') {
        e.preventDefault();
        this.build();
      }
    });
    this.#q('.ok').addEventListener('click', () => this.quit());
    // Clicking the desktop itself (or the icon on it) leaves no window in front, as on macOS
    this.addEventListener('pointerdown', (e) => {
      if (!(e.target as Element).closest('.win, .dock')) this.windows.setKey(null);
    });
    // If Build hasn't been pressed after a while, "Give me a shot!" starts to nudge
    setTimeout(() => this.#q('.shot-note').classList.add('nudge'), 2500);
    this.fitStack();
    addEventListener('resize', () => {
      this.fitStack();
      if (!this.icon.el.hidden) this.placeIcon();
    });
  }

  /**
   * The layer stack scales down to fit between the editor and the glass's right edge. What it
   * draws is the 372px tile it sits in (Desktop.astro), which keeps 16px clear on each side. The
   * new size applies at once, with no transition.
   */
  fitStack() {
    const floating = getComputedStyle(this.scene).position === 'absolute';
    const fit = floating ? Math.min(1, Math.max(0.4, (this.clientWidth * 0.48 - 50 - 32) / 372)).toFixed(3) : '';
    // Set on the scene, so the tile behind the stack scales with it
    if (this.scene.style.getPropertyValue('--fit') === fit) return;
    this.stack.style.transition = 'none';
    this.scene.style.setProperty('--fit', fit);
    this.stack.getBoundingClientRect();
    this.stack.style.transition = '';
  }

  /** The app's icon, beside the stack's centre. */
  placeIcon() {
    this.icon.placeBeside(this.scene.offsetLeft + this.scene.offsetWidth / 2, this.scene.offsetTop + this.scene.offsetHeight / 2);
  }

  /** The terminal opens over the editor, the same size, 50px down and to the right. */
  placeTerminal() {
    const { windows, editor, term } = this;
    if (!windows.floating(term) || !windows.floating(editor) || editor.hidden) return;
    const left = editor.offsetLeft + 50;
    const top = editor.offsetTop + 50;
    windows.place(term, {
      left,
      top,
      width: Math.min(editor.offsetWidth, this.clientWidth - left),
      height: Math.min(editor.offsetHeight, this.clientHeight - top - 70),
    });
  }

  /** Back to before a build: no terminal, app or icon, and the stack in place. */
  reset() {
    this.#run.cancel();
    this.#run = new Run();
    this.terminal.clear();
    this.windows.hide(this.term);
    this.windows.hide(this.app);
    this.dock.shrink('app');
    this.icon.hide();
    this.preview.layers.forEach((layer) => layer.classList.remove('faded'));
    this.preview.show(-1);
    if (this.windows.state(this.editor) === 'open') this.windows.setKey(this.editor);
    this.cursor.getAnimations().forEach((a) => a.cancel());
    this.cursor.style.opacity = '0';
    return this.#run;
  }

  async build() {
    if (this.button.disabled) return;
    const run = this.reset();
    try {
      await this.#play(run);
    } catch (e) {
      if (!(e instanceof Cancelled)) throw e;
    }
  }

  async #play(run: Run) {
    const { button, terminal } = this;
    // The build follows app.wap's lines, so its tab comes to the front
    this.#q<HTMLElement & { select(i: number): void }>('tab-group').select(0);
    button.disabled = true;
    button.textContent = 'Building…';
    this.#q('.shot-note').classList.add('gone');
    this.#q('.xcode-note').classList.add('gone');
    // The layers fade out in place (after an earlier build they're already gone, with the icon), and the Dock fades in
    this.preview.layers.forEach((layer) => layer.classList.add('faded'));
    this.dock.show();
    this.placeTerminal();
    await run.finish(this.windows.open(this.term));

    const appName = this.dataset.app!;
    const prompt = this.term.querySelector('.title')!.textContent!.replace(/^Terminal — /, '') + ' $';
    await terminal.type(prompt, this.dataset.command!, run);
    await run.sleep(300);
    terminal.line('Checking app.wap … <span class="ok">ok</span>', 'dim');
    await run.sleep(380);
    const statements = this.preview.lines.map((line) => line.querySelector('.text')!.textContent!);
    terminal.line(`Planning … ${statements.length} steps`, 'dim');
    await run.sleep(420);
    for (const [i, statement] of statements.entries()) {
      const [, keyword, rest] = statement.match(/^([A-Z][A-Z:-]*)(.*)$/)!;
      const step = `[${i + 1}/${statements.length}] <span class="k">${keyword}</span>${escape(rest)}`;
      await terminal.step(step, 850, run);
      await run.sleep(650);
    }
    terminal.line(`Signing ${appName}.app (ad hoc) … <span class="ok">ok</span>`, 'dim');
    await run.sleep(420);
    terminal.line(`<span class="ok">✓ Built ${appName}.app</span> in 2.4s`);
    terminal.line(`<span class="prompt">${prompt}</span> <span class="caret"></span>`);
    await run.sleep(700);

    // The app's icon fades in on the desktop, and the layers stay faded
    this.preview.built = true;
    this.placeIcon();
    this.icon.show();
    button.disabled = false;
    button.innerHTML = '↻ Build again <kbd>⌘B</kbd>';
    await run.sleep(1600);
    await this.#openWithCursor(run);
  }

  /** A cursor comes in from the right, and double-clicks the icon: the first click selects it, the second opens it. */
  async #openWithCursor(run: Run) {
    const cursor = this.cursor;
    const at = (x: number, y: number, scale = 1) => `translate(${x}px, ${y}px) scale(${scale})`;
    const target = this.icon.artCentre;
    const x = target.x + 6;
    const y = target.y + 8;
    const startX = this.clientWidth - 10;
    const startY = Math.min(this.clientHeight - 90, y + 150);
    cursor.style.opacity = '1';
    await run.finish(
      cursor.animate(
        [
          { transform: at(startX, startY), opacity: 0 },
          { transform: at(startX - (startX - x) * 0.2, startY - 30), opacity: 1, offset: 0.18 },
          { transform: at(x + (startX - x) * 0.35, y + 46), opacity: 1, offset: 0.62 },
          { transform: at(x, y), opacity: 1 },
        ],
        { duration: duration(1250), easing: 'cubic-bezier(.35,.6,.25,1)', fill: 'forwards' },
      ),
    );
    await run.sleep(220);
    const click = () =>
      run.finish(
        cursor.animate([{ transform: at(x, y) }, { transform: at(x, y, 0.82) }, { transform: at(x, y) }], {
          duration: duration(120),
          easing: 'ease-out',
          fill: 'forwards',
        }),
      );
    await click();
    this.icon.select(true);
    await run.sleep(70);
    await click();
    cursor.animate([{ opacity: 1 }, { opacity: 0 }], { duration: duration(400), delay: duration(450), fill: 'forwards' });
    await this.launch();
  }

  /** Opens the app: the double-click's second click clears the icon's selection. */
  async launch() {
    const { windows, app } = this;
    this.icon.select(false);
    const state = windows.state(app);
    if (state === 'open') return windows.front(app);
    if (state === 'min') return windows.open(app, this.dock.centre('app'), 0.08);
    this.icon.bloom();
    this.dock.grow('app');
    await sleep(160);
    await windows.open(app);
  }

  /** The dialog's one button: the script ends, and the app quits with it. */
  quit() {
    this.windows.close(this.app);
    this.dock.shrink('app');
  }
}

const escape = (text: string) => text.replace(/&/g, '&amp;').replace(/</g, '&lt;');

customElements.define('home-desktop', HomeDesktop);
