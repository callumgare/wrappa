import { reduceMotion } from './motion';

/**
 * Hovering one of app.wap's lines, or its layer in the stack, previews the build up to it:
 * the lines after it dim, a small copy of each layer built so far appears beside its line,
 * and in the stack the line's layer is highlighted and the later ones dim. Help for the line
 * appears beside it, in a popover.
 *
 * Once the app's built, the stack has faded, so only the lines and the popover take part, and
 * only while the editor is the front window.
 */
export class Preview {
  readonly lines: HTMLElement[];
  readonly layers: HTMLElement[];
  readonly #code: HTMLElement;
  readonly #clip: HTMLElement;
  /** The line previewed, or -1. */
  #shown = -1;
  /** The line under the pointer, kept so bringing the editor to the front previews it straight away. */
  #hovered = -1;
  #helpTimer = 0;
  /** Whether a build has finished: from then on the layers stay faded. */
  built = false;

  constructor(
    editor: HTMLElement,
    readonly scene: HTMLElement,
    readonly popover: HTMLElement,
    /** Whether previewing is allowed now (not while a build runs, say). */
    readonly allowed: () => boolean,
  ) {
    this.lines = [...editor.querySelectorAll<HTMLElement>('.line[data-i]')];
    this.layers = [...scene.querySelectorAll<HTMLElement>('.layer')];
    this.#code = this.lines[0].parentElement!;
    this.#clip = popover.querySelector('.clip')!;

    this.#code.addEventListener('mousemove', (e) => {
      const line = (e.target as Element).closest<HTMLElement>('.line[data-i]');
      this.#hovered = line ? +line.dataset.i! : -1;
      this.show(this.allowed() ? this.#hovered : -1);
    });
    // The pointer can move from a line onto its popover, and the preview stays while it's there
    const into = (e: MouseEvent, ...boxes: Element[]) => boxes.some((box) => box.contains(e.relatedTarget as Node | null));
    this.#code.addEventListener('mouseleave', (e) => {
      if (into(e, popover)) return;
      this.#hovered = -1;
      this.show(-1);
    });
    popover.addEventListener('mouseleave', (e) => {
      if (!into(e, this.#code, scene)) this.show(-1);
    });
    // A layer's shape counts as part of it, even where its own glass doesn't reach; where layers overlap, the highest one wins.
    scene.addEventListener('mousemove', (e) => {
      if (this.built || !this.allowed()) return;
      let top = -1;
      for (const el of document.elementsFromPoint(e.clientX, e.clientY)) {
        const layer = el.closest<HTMLElement>('.layer');
        if (layer) top = Math.max(top, this.layers.indexOf(layer));
      }
      this.show(top);
    });
    scene.addEventListener('mouseleave', (e) => {
      if (!into(e, popover)) this.show(-1);
    });
    addEventListener('resize', () => {
      if (this.#shown >= 0 && popover.matches(':popover-open')) this.#placeArrow(this.#shown);
    });
  }

  /** After the front window changes: once built, the editor previews only while it's in front. */
  refresh() {
    if (this.built) this.show(this.allowed() ? this.#hovered : -1);
  }

  show(index: number) {
    if (index === this.#shown) return;
    this.#shown = index;
    this.lines.forEach((line, i) => {
      line.classList.toggle('active', i === index);
      line.classList.toggle('later', index >= 0 && i > index);
      line.classList.toggle('upto', index >= 0 && i <= index);
    });
    this.layers.forEach((layer, i) => {
      layer.classList.toggle('focus', !this.built && i === index);
      layer.classList.toggle('ahead', !this.built && index >= 0 && i > index);
    });
    this.#scheduleHelp(index);
  }

  /** The popover waits half a second before it first appears; once shown it follows the pointer from line to line at once. */
  #scheduleHelp(index: number) {
    clearTimeout(this.#helpTimer);
    if (index < 0 || this.popover.matches(':popover-open')) {
      this.#showHelp(index);
      return;
    }
    this.#helpTimer = window.setTimeout(
      () => {
        if (this.#shown === index) this.#showHelp(index);
      },
      reduceMotion ? 0 : 500,
    );
  }

  #showHelp(index: number) {
    const popover = this.popover;
    if (index < 0) {
      if (popover.matches(':popover-open')) popover.hidePopover();
      return;
    }
    // The line's words become the popover's anchor, and stay so while it fades out
    this.lines.forEach((line, i) => line.querySelector('.text')!.classList.toggle('anchor', i === index));
    const body = document.createElement('div');
    body.className = 'body';
    body.append(this.lines[index].querySelector('template')!.content.cloneNode(true));
    // Appearing or disappearing, the whole popover fades. Moving between lines, it stays, moves to the new line and grows or shrinks to
    // fit, while the old words crossfade into the new.
    const wasOpen = popover.matches(':popover-open');
    popover.classList.toggle('fresh', !wasOpen);
    if (wasOpen) {
      const old = [...this.#clip.querySelectorAll('.body')];
      body.classList.add('out');
      this.#clip.append(body);
      void body.offsetWidth;
      body.classList.remove('out');
      for (const o of old) {
        o.classList.add('out');
        setTimeout(() => o.remove(), 150);
      }
    } else {
      this.#clip.replaceChildren(body);
      popover.showPopover();
    }
    // Sized to the words (10px above, 11px below, and the border), an even number of pixels so centring it leaves its 1px outline crisp
    let height = body.offsetHeight + 10 + 11 + 2;
    height += height % 2;
    popover.style.height = `${height}px`;
    popover.style.setProperty('--arrow-y', `${height / 2 - 8}px`);
    this.#placeArrow(index);
  }

  /** Which side of the line CSS put the popover on, so its arrow points back at the line. */
  #placeArrow(index: number) {
    const p = this.popover.getBoundingClientRect();
    const t = this.lines[index].querySelector('.text')!.getBoundingClientRect();
    const below = p.top >= t.bottom - 1;
    const above = !below && p.bottom <= t.top + 1;
    this.popover.classList.toggle('below', below);
    this.popover.classList.toggle('above', above);
    this.popover.classList.toggle('flip', !below && !above && p.left < t.left);
  }
}
