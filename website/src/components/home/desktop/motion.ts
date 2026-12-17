// Timing shared by the desktop's parts. With reduced motion, waits are skipped and
// animations take a millisecond, so everything still ends up where it would.
export const reduceMotion = matchMedia('(prefers-reduced-motion: reduce)').matches;

/** An animation's duration. */
export const duration = (ms: number) => (reduceMotion ? 1 : ms);

export const sleep = (ms: number) => new Promise<void>((resolve) => setTimeout(resolve, reduceMotion ? 0 : ms));

/** An element's centre, in the viewport. */
export function centre(el: Element) {
  const r = el.getBoundingClientRect();
  return { x: r.left + r.width / 2, y: r.top + r.height / 2 };
}

/** A transform that moves an element from its own centre to a point, at a scale. */
export function towards(el: Element, to: { x: number; y: number }, scale: number) {
  const from = centre(el);
  return `translate(${to.x - from.x}px, ${to.y - from.y}px) scale(${scale})`;
}

/** Thrown out of a scripted sequence that's been cancelled, as when Build is pressed again. */
export class Cancelled extends Error {}

/** A scripted sequence that can be cancelled: each of its waits ends it, once it's cancelled. */
export class Run {
  #cancelled = false;

  cancel() {
    this.#cancelled = true;
  }

  get cancelled() {
    return this.#cancelled;
  }

  check() {
    if (this.#cancelled) throw new Cancelled();
  }

  async sleep(ms: number) {
    await sleep(ms);
    this.check();
  }

  async finish(animation: Animation | Promise<unknown>) {
    await ('finished' in animation ? animation.finished : animation);
    this.check();
  }
}
