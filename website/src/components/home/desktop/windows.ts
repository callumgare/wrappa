import type { Dock } from './dock';
import { duration, reduceMotion, towards } from './motion';

type State = 'open' | 'min' | 'closed';
type Point = { x: number; y: number };

const MIN_WIDTH = 260;
const MIN_HEIGHT = 150;
const cursors: Record<string, string> = {
  n: 'ns-resize',
  s: 'ns-resize',
  e: 'ew-resize',
  w: 'ew-resize',
  ne: 'nesw-resize',
  sw: 'nesw-resize',
  se: 'nwse-resize',
};

/**
 * The desktop's windows (Window.astro, each with `data-window` naming it), as macOS manages
 * them: one at a time is the front (key) window; each can be moved by its title bar, resized
 * from its edges, closed, minimised to its Dock item and zoomed to fill the glass, as its
 * buttons allow. Each has a state, `data-state`: open, min(imised) or closed.
 *
 * On a narrow window the desktop lays its windows out in a column (Desktop.astro), and a
 * window there is moved, resized or zoomed only once the build puts it on the glass.
 */
export class Windows {
  #z = 10;
  readonly #byName = new Map<string, HTMLElement>();

  constructor(
    readonly desktop: HTMLElement,
    readonly dock: Dock,
    /** Called when the front window changes. */
    readonly onKeyChange: () => void,
  ) {
    for (const win of desktop.querySelectorAll<HTMLElement>('.win[data-window]')) {
      this.#byName.set(win.dataset.window!, win);
      this.#wire(win);
    }
    for (const item of dock.el.querySelectorAll<HTMLButtonElement>('button[data-window]')) {
      item.addEventListener('click', () => {
        const win = this.get(item.dataset.window!);
        if (win.hidden) this.open(win, dock.centre(item.dataset.window!), 0.08);
        else this.front(win);
      });
    }
  }

  get(name: string) {
    return this.#byName.get(name)!;
  }

  state(win: HTMLElement) {
    return win.dataset.state as State;
  }

  isKey(win: HTMLElement) {
    return win.classList.contains('key');
  }

  setKey(key: HTMLElement | null) {
    for (const win of this.#byName.values()) win.classList.toggle('key', win === key);
    this.onKeyChange();
  }

  /** Brings a window to the front, making it the key window. */
  front(win: HTMLElement) {
    win.style.zIndex = String(++this.#z);
    this.setKey(win);
  }

  /** Whether it's on the glass, where it can be moved, rather than in the column a narrow window lays out. */
  floating(win: HTMLElement) {
    return getComputedStyle(win).position === 'absolute';
  }

  /** Swaps the stylesheet's layout for pixels, so the window can be moved, resized and zoomed. */
  pin(win: HTMLElement) {
    if (!this.floating(win) || win.dataset.pinned) return;
    const d = this.desktop.getBoundingClientRect();
    const r = win.getBoundingClientRect();
    this.place(win, { left: r.left - d.left, top: r.top - d.top, width: r.width, height: r.height });
  }

  place(win: HTMLElement, frame: { left: number; top: number; width: number; height: number }) {
    win.style.left = `${frame.left}px`;
    win.style.top = `${frame.top}px`;
    // Its size as given: a window smaller than resizing allows (the dialog) keeps its own
    win.style.width = `${frame.width}px`;
    win.style.height = `${frame.height}px`;
    win.dataset.pinned = '1';
    delete win.dataset.zoom;
  }

  /** Opens a window, growing it from a point (its Dock item) at a scale, or else in place. */
  open(win: HTMLElement, from?: Point, scale = 1) {
    win.hidden = false;
    this.front(win);
    this.#setState(win, 'open');
    const start = from ? { opacity: 0, transform: towards(win, from, scale) } : { opacity: 0, transform: 'scale(.94)' };
    return win.animate([start, { opacity: 1, transform: 'none' }], {
      duration: duration(from ? 480 : 260),
      easing: 'cubic-bezier(.2,.8,.2,1)',
    }).finished;
  }

  close(win: HTMLElement) {
    this.#setState(win, 'closed');
    this.#nextKey();
    this.dock.show();
    return win
      .animate([{ opacity: 1, transform: 'none' }, { opacity: 0, transform: 'scale(.96)' }], {
        duration: duration(160),
        easing: 'ease-in',
      })
      .finished.then(() => {
        if (this.state(win) === 'closed') win.hidden = true;
      });
  }

  /** Hides a window at once, as when a new build starts. */
  hide(win: HTMLElement) {
    win.getAnimations().forEach((a) => a.cancel());
    win.hidden = true;
    this.#setState(win, 'closed');
  }

  minimise(win: HTMLElement) {
    this.#setState(win, 'min');
    this.#nextKey();
    this.dock.show();
    const to = this.dock.centre(win.dataset.window!);
    return win
      .animate([{ opacity: 1, transform: 'none' }, { opacity: 0.2, transform: towards(win, to, 0.08) }], {
        duration: duration(380),
        easing: 'cubic-bezier(.5,0,.75,0)',
      })
      .finished.then(() => {
        if (this.state(win) === 'min') win.hidden = true;
      });
  }

  /** Fills the glass, but for a margin and the Dock; zoomed again, back to where it was. */
  zoom(win: HTMLElement) {
    if (!this.floating(win) || !win.querySelector('[data-action="zoom"]')) return;
    this.pin(win);
    this.front(win);
    win.classList.add('tween');
    if (win.dataset.zoom) {
      const was = JSON.parse(win.dataset.zoom);
      Object.assign(win.style, was);
      delete win.dataset.zoom;
    } else {
      const { left, top, width, height } = win.style;
      const zoomed = JSON.stringify({ left, top, width, height });
      const d = this.desktop;
      this.place(win, { left: 12, top: 12, width: d.clientWidth - 24, height: d.clientHeight - 92 });
      win.dataset.zoom = zoomed;
    }
    setTimeout(() => win.classList.remove('tween'), reduceMotion ? 0 : 360);
  }

  /** After a window closes or minimises, the highest open window left becomes the front one. */
  #nextKey() {
    let best: HTMLElement | null = null;
    for (const win of this.#byName.values()) {
      if (this.state(win) !== 'open' || win.hidden) continue;
      if (!best || (+win.style.zIndex || 0) > (+best.style.zIndex || 0)) best = win;
    }
    this.setKey(best);
  }

  #setState(win: HTMLElement, state: State) {
    win.dataset.state = state;
    this.dock.setRunning(win.dataset.window!, state !== 'closed');
  }

  #wire(win: HTMLElement) {
    win.addEventListener('pointerdown', () => this.front(win));
    for (const button of win.querySelectorAll<HTMLButtonElement>('.lights [data-action]')) {
      button.addEventListener('click', (e) => {
        e.stopPropagation();
        const action = button.dataset.action;
        if (action === 'close') this.close(win);
        else if (action === 'minimise') this.minimise(win);
        else this.zoom(win);
      });
    }
    this.#wireMove(win);
    for (const zone of win.querySelectorAll<HTMLElement>('.resize')) this.#wireResize(win, zone);
  }

  /** Moved by its title bar: sideways until 60px of it is left on the glass, up as far as the top of the page, down as far as its bottom. */
  #wireMove(win: HTMLElement) {
    const bar = win.querySelector<HTMLElement>('.bar')!;
    let drag: { x: number; y: number; left: number; top: number; maxTop: number } | null = null;
    bar.addEventListener('pointerdown', (e) => {
      if (e.button !== 0 || (e.target as Element).closest('button') || !this.floating(win)) return;
      this.pin(win);
      // How far down it may go: until only its title bar is left at the bottom of the page.
      // Measured as the drag starts, so a window hanging below the page can't stretch the page as it goes.
      const d = this.desktop.getBoundingClientRect();
      const top = parseFloat(win.style.top);
      const maxTop = Math.max(top, document.documentElement.scrollHeight - (d.top + scrollY) - 40);
      drag = { x: e.clientX, y: e.clientY, left: parseFloat(win.style.left), top, maxTop };
      bar.setPointerCapture(e.pointerId);
      e.preventDefault();
    });
    bar.addEventListener('pointermove', (e) => {
      if (!drag) return;
      const d = this.desktop.getBoundingClientRect();
      const left = Math.min(Math.max(drag.left + e.clientX - drag.x, 60 - win.offsetWidth), d.width - 60);
      const top = Math.min(Math.max(drag.top + e.clientY - drag.y, -(d.top + scrollY)), drag.maxTop);
      win.style.left = `${left}px`;
      win.style.top = `${top}px`;
      delete win.dataset.zoom;
    });
    const end = () => (drag = null);
    bar.addEventListener('pointerup', end);
    bar.addEventListener('pointercancel', end);
    bar.addEventListener('dblclick', (e) => {
      if (!(e.target as Element).closest('button')) this.zoom(win);
    });
  }

  #wireResize(win: HTMLElement, zone: HTMLElement) {
    const edge = zone.dataset.edge!;
    let start: { x: number; y: number; left: number; top: number; width: number; height: number } | null = null;
    zone.addEventListener('pointerdown', (e) => {
      if (e.button !== 0 || !this.floating(win)) return;
      this.pin(win);
      this.front(win);
      start = {
        x: e.clientX,
        y: e.clientY,
        left: parseFloat(win.style.left),
        top: parseFloat(win.style.top),
        width: win.offsetWidth,
        height: win.offsetHeight,
      };
      zone.setPointerCapture(e.pointerId);
      // The edge's cursor everywhere while resizing, as the pointer can outrun the zone
      document.body.style.setProperty('--resize-cursor', cursors[edge]);
      document.body.classList.add('resizing');
      e.preventDefault();
      e.stopPropagation();
    });
    zone.addEventListener('pointermove', (e) => {
      if (!start) return;
      const dx = e.clientX - start.x;
      const dy = e.clientY - start.y;
      if (edge.includes('e')) win.style.width = `${Math.max(MIN_WIDTH, start.width + dx)}px`;
      if (edge.includes('w')) {
        const width = Math.max(MIN_WIDTH, start.width - dx);
        win.style.width = `${width}px`;
        win.style.left = `${start.left + start.width - width}px`;
      }
      if (edge.includes('s')) win.style.height = `${Math.max(MIN_HEIGHT, start.height + dy)}px`;
      if (edge.includes('n')) {
        const height = Math.max(MIN_HEIGHT, start.height - dy);
        win.style.height = `${height}px`;
        win.style.top = `${start.top + start.height - height}px`;
      }
      delete win.dataset.zoom;
    });
    const end = () => {
      start = null;
      document.body.classList.remove('resizing');
    };
    zone.addEventListener('pointerup', end);
    zone.addEventListener('pointercancel', end);
  }
}
