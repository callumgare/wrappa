// The layer stack's drawing, worked out at build time. Each layer is a 240px rounded square
// (corners 22.5% of it) with a 1.5px edge, turned 45°, tilted back 57°, 64px above the one
// under it, and seen from 1800px away: what CSS's rotateX(57deg) rotateZ(-45deg),
// translateZ() and perspective: 1800px would draw. It's drawn as SVG paths instead, because
// Firefox draws a 3D-transformed element's edges jagged and an SVG path's smooth.
//
// Coordinates are those of the stack's 240px box, whose centre is the view's centre. A
// straight edge projects to a straight edge, so only curves are sampled.
import { geometry, type ShapeName } from '../shapes';

type Point = [number, number];

const SIZE = 240;
const RADIUS = 0.225;
const EDGE = 1.5;
const RISE = 64;
const TILT = (57 * Math.PI) / 180;
const TURN = (-45 * Math.PI) / 180;
const DISTANCE = 1800;
/** Points per quarter circle, and per cubic Bézier: their facets are well under a hundredth of a pixel deep. */
const STEPS = 24;

/** Where a point of layer `i`, in its own 240px box, lands in the stack's box. */
function project([x, y]: Point, i: number): Point {
  const u = x - SIZE / 2;
  const v = y - SIZE / 2;
  const z = i * RISE;
  // rotateZ, then rotateX (CSS's y points down, so a positive angle turns clockwise)
  const x1 = u * Math.cos(TURN) - v * Math.sin(TURN);
  const y1 = u * Math.sin(TURN) + v * Math.cos(TURN);
  const y2 = y1 * Math.cos(TILT) - z * Math.sin(TILT);
  const z2 = y1 * Math.sin(TILT) + z * Math.cos(TILT);
  const k = DISTANCE / (DISTANCE - z2);
  return [SIZE / 2 + x1 * k, SIZE / 2 + y2 * k];
}

function roundedRect(x: number, y: number, w: number, h: number, r: number): Point[] {
  const corners: [number, number, number][] = [
    [x + w - r, y + r, -90],
    [x + w - r, y + h - r, 0],
    [x + r, y + h - r, 90],
    [x + r, y + r, 180],
  ];
  return corners.flatMap(([cx, cy, from]) =>
    Array.from({ length: STEPS + 1 }, (_, s): Point => {
      const a = ((from + (90 * s) / STEPS) * Math.PI) / 180;
      return [cx + r * Math.cos(a), cy + r * Math.sin(a)];
    }),
  );
}

function circle(cx: number, cy: number, r: number): Point[] {
  return Array.from({ length: STEPS * 4 }, (_, s): Point => {
    const a = (2 * Math.PI * s) / (STEPS * 4);
    return [cx + r * Math.cos(a), cy + r * Math.sin(a)];
  });
}

/** A path of absolute M, L, H, V, C and Z commands (the icon's triangle), its curves sampled. */
function flatten(d: string): Point[] {
  const tokens = d.match(/[A-Za-z]|-?\d*\.?\d+/g) ?? [];
  const points: Point[] = [];
  let at: Point = [0, 0];
  let command = '';
  const num = () => Number(tokens.shift());
  while (tokens.length) {
    if (/[A-Za-z]/.test(tokens[0] ?? '')) command = tokens.shift()!;
    if (command === 'M' || command === 'L') at = [num(), num()];
    else if (command === 'H') at = [num(), at[1]];
    else if (command === 'V') at = [at[0], num()];
    else if (command === 'C') {
      const [p0, p1, p2, p3]: Point[] = [at, [num(), num()], [num(), num()], [num(), num()]];
      for (let s = 1; s < STEPS; s++) {
        const t = s / STEPS;
        const m = 1 - t;
        const b = [m * m * m, 3 * m * m * t, 3 * m * t * t, t * t * t];
        points.push([
          b[0] * p0[0] + b[1] * p1[0] + b[2] * p2[0] + b[3] * p3[0],
          b[0] * p0[1] + b[1] * p1[1] + b[2] * p2[1] + b[3] * p3[1],
        ]);
      }
      at = p3;
    } else if (command === 'Z') continue;
    else throw new Error(`stack.ts: the path command ${command} isn't one it reads`);
    points.push(at);
  }
  return points;
}

/** A shape's outline in the icon's 1024-point layout. */
function outline(name: ShapeName): Point[] {
  const g = geometry[name];
  if (g.kind === 'rect') return roundedRect(g.x, g.y, g.width, g.height, g.rx);
  if (g.kind === 'circle') return circle(g.cx, g.cy, g.r);
  return flatten(g.d);
}

function pathData(rings: Point[][], i: number) {
  const n = (v: number) => v.toFixed(2).replace(/\.?0+$/, '');
  return rings
    .map((ring) => 'M' + ring.map((p) => project(p, i).map(n).join(' ')).join('L') + 'Z')
    .join('');
}

/**
 * Layer `i`'s paths: its glass, its edge (a ring, filled even-odd), the tint inside the edge
 * that shows when it's hovered, and its shape, laid out as CSS lays out the element it
 * replaces: the shape's 100-unit icon box fills the layer inside its edge.
 */
export function layerPaths(shape: ShapeName, i: number) {
  const outer = roundedRect(0, 0, SIZE, SIZE, SIZE * RADIUS);
  const inside = SIZE - 2 * EDGE;
  const inner = roundedRect(EDGE, EDGE, inside, inside, SIZE * RADIUS - EDGE);
  const tint = roundedRect(EDGE, EDGE, inside, inside, inside * RADIUS);
  const toLayer = ([x, y]: Point): Point => [EDGE + (x * inside) / 1024, EDGE + (y * inside) / 1024];
  return {
    glass: pathData([outer], i),
    edge: pathData([outer, inner], i),
    tint: pathData([tint], i),
    shape: pathData([outline(shape).map(toLayer)], i),
  };
}
