import { centre, reduceMotion } from './motion';

/**
 * The desktop's Dock: an item per window, with a dot under each that's running. It fades in
 * when the first build starts, or once a window is closed or minimised.
 */
export class Dock {
  constructor(readonly el: HTMLElement) {}

  show() {
    this.el.classList.add('shown');
  }

  item(name: string) {
    return this.el.querySelector<HTMLButtonElement>(`[data-window="${name}"]`)!;
  }

  centre(name: string) {
    return centre(this.item(name));
  }

  setRunning(name: string, running: boolean) {
    this.item(name).classList.toggle('running', running);
  }

  /**
   * An app's item grows into place, the Dock stretching to fit it, while its icon bounces up
   * and lands as it reaches full size (at its peak, the icon's top meets the Dock's top edge).
   * The running dot fades in over the same time. The negative margin takes back the Dock's
   * 6px gap while the item's narrow.
   */
  grow(name: string) {
    const item = this.item(name);
    item.getAnimations({ subtree: true }).forEach((a) => a.cancel());
    item.hidden = false;
    if (reduceMotion) return;
    const ms = 640;
    item.animate([{ width: '0px', marginLeft: '-6px' }, { width: '44px', marginLeft: '0px' }], {
      duration: ms,
      easing: 'cubic-bezier(.3,.6,.4,1)',
    });
    item.querySelector('svg')!.animate(
      [
        { transform: 'translateY(0)', easing: 'cubic-bezier(.2,.7,.4,1)' },
        { transform: 'translateY(-12px)', offset: 0.5, easing: 'cubic-bezier(.6,0,.8,.4)' },
        { transform: 'translateY(0)' },
      ],
      { duration: ms },
    );
    item.animate([{ opacity: 0 }, { opacity: 0.8 }], { duration: ms, easing: 'ease-in-out', pseudoElement: '::after' });
  }

  /** When the app quits, its item shrinks to nothing and its dot fades. */
  shrink(name: string) {
    const item = this.item(name);
    item.getAnimations({ subtree: true }).forEach((a) => a.cancel());
    if (reduceMotion || item.hidden) {
      item.hidden = true;
      return;
    }
    const ms = 320;
    item.animate([{ opacity: 0.8 }, { opacity: 0 }], { duration: ms, easing: 'ease-in-out', fill: 'forwards', pseudoElement: '::after' });
    item
      .animate([{ width: '44px', marginLeft: '0px' }, { width: '0px', marginLeft: '-6px' }], {
        duration: ms,
        easing: 'cubic-bezier(.4,0,.6,1)',
        fill: 'forwards',
      })
      .finished.then(
        (a) => {
          item.hidden = true;
          a.cancel();
        },
        () => {},
      );
  }
}
