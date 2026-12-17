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

/** The demo's app.wap, a statement per line, builds the icon's layers in this order. */
export const layerShapes: ShapeName[] = ['triangle', 'circle', 'square'];
