import { duration, reduceMotion } from './motion';

// In the icon's 90×94px box, the art's centre
const ART_X = 45;
const ART_Y = 36;

/**
 * The built app's icon on the desktop, as Finder's: a click selects it, a double-click (or
 * Enter) opens it, and dragging it pulls out a copy that follows the pointer, then slides
 * back. When the site has the demo app to download, holding the icon (or dragging it) opens
 * a portal, and dropping the icon into it downloads the app.
 */
export class AppIcon {
  readonly hit: HTMLButtonElement;
  readonly #ghost: HTMLTemplateElement;
  readonly #portal: Portal | null;
  #drag: { x: number; y: number; left: number; top: number; dx: number; dy: number; ghost?: HTMLElement; armed?: boolean } | null = null;
  #holdTimer = 0;

  constructor(
    readonly el: HTMLElement,
    readonly desktop: HTMLElement,
    portal: HTMLElement,
    download: string | undefined,
    /** Opens the app. */
    readonly onOpen: () => void,
  ) {
    this.hit = el.querySelector('.hit')!;
    this.#ghost = desktop.querySelector('.drag-ghost-template')!;
    this.#portal = download ? new Portal(portal, download, el.querySelector('.label')!.textContent!) : null;

    this.hit.addEventListener('click', (e) => {
      e.stopPropagation();
      this.select(true);
    });
    this.hit.addEventListener('dblclick', (e) => {
      e.stopPropagation();
      this.onOpen();
    });
    this.hit.addEventListener('keydown', (e) => {
      if (e.key !== 'Enter') return;
      e.preventDefault();
      this.onOpen();
    });
    this.hit.addEventListener('pointerdown', (e) => this.#press(e));
    this.hit.addEventListener('pointermove', (e) => this.#move(e));
    this.hit.addEventListener('pointerup', () => this.#release());
    this.hit.addEventListener('pointercancel', () => this.#release());
    // Clicking anywhere else on the desktop clears the selection
    desktop.addEventListener('pointerdown', (e) => {
      if (!this.hit.contains(e.target as Node)) this.select(false);
    });
  }

  select(on: boolean) {
    this.el.classList.toggle('selected', on);
  }

  /** Its art's centre, in the desktop. */
  get artCentre() {
    return { x: this.el.offsetLeft + ART_X, y: this.el.offsetTop + ART_Y };
  }

  /** Places it so its art's centre is up and to the right of a point by half its 72px selection box. */
  placeBeside(x: number, y: number) {
    this.el.style.left = `${x + 36 - ART_X}px`;
    this.el.style.top = `${y - 36 - ART_Y}px`;
  }

  show() {
    this.el.hidden = false;
    this.el.animate([{ opacity: 0, transform: 'scale(.9)' }, { opacity: 1, transform: 'none' }], {
      duration: duration(700),
      easing: 'cubic-bezier(.2,.8,.2,1)',
    });
  }

  hide() {
    this.el.hidden = true;
    this.select(false);
  }

  /** As the app opens, a copy of the icon expands and fades. */
  bloom() {
    const ghost = document.createElementNS('http://www.w3.org/2000/svg', 'svg');
    ghost.setAttribute('class', 'ghost');
    ghost.setAttribute('viewBox', '0 0 100 100');
    ghost.innerHTML = '<use href="#app-icon"/>';
    this.el.append(ghost);
    ghost
      .animate([{ opacity: 0.85, transform: 'scale(1)' }, { opacity: 0, transform: 'scale(2.6)' }], {
        duration: duration(420),
        easing: 'cubic-bezier(.2,.7,.3,1)',
      })
      .finished.then(() => ghost.remove());
  }

  #press(e: PointerEvent) {
    if (e.button !== 0) return;
    this.select(true);
    const d = this.desktop.getBoundingClientRect();
    const r = this.el.getBoundingClientRect();
    this.#drag = { x: e.clientX, y: e.clientY, left: r.left - d.left, top: r.top - d.top + 9, dx: 0, dy: 0 };
    this.hit.setPointerCapture(e.pointerId);
    // Held a moment without moving, the portal opens
    clearTimeout(this.#holdTimer);
    if (this.#portal) this.#holdTimer = window.setTimeout(() => this.#portal!.show(), 400);
  }

  #move(e: PointerEvent) {
    const drag = this.#drag;
    if (!drag) return;
    let dx = e.clientX - drag.x;
    let dy = e.clientY - drag.y;
    if (!drag.ghost) {
      if (Math.abs(dx) + Math.abs(dy) < 4) return;
      drag.ghost = (this.#ghost.content.firstElementChild!.cloneNode(true) as HTMLElement);
      drag.ghost.style.left = `${drag.left}px`;
      drag.ghost.style.top = `${drag.top}px`;
      this.desktop.append(drag.ghost);
      clearTimeout(this.#holdTimer);
      this.#portal?.show();
    }
    if (this.#portal) {
      // Over the portal (the icon's centre within 80px of its centre), it's armed, and the icon is drawn a third of the way in
      // towards its centre
      const centre = this.#portal.centre;
      const x = drag.left + ART_X + dx;
      const y = drag.top + 27 + dy;
      drag.armed = Math.hypot(x - centre.x, y - centre.y) < 80;
      this.#portal.arm(drag.armed);
      if (drag.armed) {
        dx += (centre.x - x) * 0.35;
        dy += (centre.y - y) * 0.35;
      }
    }
    drag.dx = dx;
    drag.dy = dy;
    drag.ghost.style.transform = `translate(${dx}px, ${dy}px)`;
  }

  #release() {
    clearTimeout(this.#holdTimer);
    const drag = this.#drag;
    if (!drag) return;
    this.#drag = null;
    if (!drag.ghost) {
      this.#portal?.hide();
      return;
    }
    if (drag.armed) {
      this.#portal!.pullIn(drag.ghost, drag.dx, drag.dy, drag.left, drag.top);
      return;
    }
    this.#portal?.hide();
    const ghost = drag.ghost;
    ghost
      .animate([{ transform: `translate(${drag.dx}px, ${drag.dy}px)` }, { transform: 'translate(0, 0)' }], {
        duration: duration(260),
        easing: 'cubic-bezier(.3,.7,.3,1)',
        fill: 'forwards',
      })
      .finished.then(() => ghost.remove());
  }
}

/**
 * The download portal: a spinning ring in the icon's colours, which grows when the icon's
 * over it. Dropped in, the icon spins into its centre and vanishes, and the download starts.
 */
class Portal {
  readonly #label: HTMLElement;
  #hideTimer = 0;

  constructor(
    readonly el: HTMLElement,
    readonly download: string,
    readonly appName: string,
  ) {
    this.#label = el.querySelector('.portal-label')!;
  }

  get centre() {
    return { x: this.el.offsetLeft + this.el.offsetWidth / 2, y: this.el.offsetTop + this.el.offsetHeight / 2 };
  }

  show() {
    clearTimeout(this.#hideTimer);
    this.el.classList.remove('gulp');
    this.#label.textContent = `Drop to download ${this.appName}.app`;
    this.el.classList.add('shown');
  }

  hide() {
    this.el.classList.remove('shown', 'armed');
  }

  arm(armed: boolean) {
    this.el.classList.toggle('armed', armed);
  }

  pullIn(ghost: HTMLElement, dx: number, dy: number, left: number, top: number) {
    const centre = this.centre;
    ghost.style.transformOrigin = `${ART_X}px 27px`;
    ghost
      .animate(
        [
          { transform: `translate(${dx}px, ${dy}px) scale(1) rotate(0deg)`, opacity: 0.9 },
          { transform: `translate(${centre.x - (left + ART_X)}px, ${centre.y - (top + 27)}px) scale(0) rotate(540deg)`, opacity: 0.3 },
        ],
        { duration: duration(520), easing: 'cubic-bezier(.55,0,.8,.4)', fill: 'forwards' },
      )
      .finished.then(() => {
        ghost.remove();
        this.el.classList.remove('armed');
        this.el.classList.add('gulp');
        this.#label.textContent = `Downloading ${this.appName}.app…`;
        const link = document.createElement('a');
        link.href = this.download;
        link.download = `${this.appName}.app.zip`;
        document.body.append(link);
        link.click();
        link.remove();
        this.#hideTimer = window.setTimeout(() => this.hide(), reduceMotion ? 800 : 1400);
      });
  }
}
