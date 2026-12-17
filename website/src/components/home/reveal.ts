/** Adds the class `seen` to an element once 40% of it has scrolled into view, for a picture that plays once. */
export function revealOnScroll(el: Element) {
  if (!('IntersectionObserver' in window)) {
    el.classList.add('seen');
    return;
  }
  const observer = new IntersectionObserver(
    (entries) => {
      if (!entries.some((e) => e.isIntersecting)) return;
      el.classList.add('seen');
      observer.disconnect();
    },
    { threshold: 0.4 },
  );
  observer.observe(el);
}
