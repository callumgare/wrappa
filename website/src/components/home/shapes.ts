// The generic app icon's three shapes (assets/GenericWrappIcon.icon), which the home page
// draws as the demo's layers, beside its lines, and blurred behind the glass. Each is
// defined once, in Defs.astro, in the icon's 100-unit box; `box` is the viewBox that frames
// the shape alone.
export const shapes = {
  triangle: { id: 'shape-triangle', fill: '#E5452D', box: '17.7 46.2 37.9 37.9' },
  circle: { id: 'shape-circle', fill: 'url(#shape-circle-shade)', flat: '#30C75A', box: '23.6 11.2 33.3 33.3' },
  square: { id: 'shape-square', fill: '#1F66E0', box: '58.4 40.2 30.7 30.7' },
} as const;

export type ShapeName = keyof typeof shapes;

/**
 * Each shape's geometry, in the icon's 1024-point layout (each layer's offset included).
 * Defs.astro draws them from this, scaled to 100, and stack.ts projects them onto the layers.
 */
export const geometry = {
  triangle: {
    kind: 'path',
    d: 'M233.68 490.68L551.32 808.32C556.008 813.007 558.645 819.371 558.645 826C558.645 839.713 547.363 850.997 533.65 851H216C202.285 851 191 839.715 191 826V508.355C191 494.641 202.285 483.355 216 483.355C222.629 483.355 228.993 485.992 233.68 490.68Z',
  },
  circle: { kind: 'circle', cx: 412, cy: 285, r: 160 },
  square: { kind: 'rect', x: 608, y: 422, width: 294, height: 294, rx: 20 },
} as const;

/** The icon's 1024-point layout scaled to 100. */
export const ICON_SCALE = 100 / 1024;

/** The demo's app.wap, a statement per line, builds the icon's layers in this order. */
export const layerShapes: ShapeName[] = ['triangle', 'circle', 'square'];
