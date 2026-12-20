// The home page's terminal (website/src/components/home/desktop/cast.ts) draws a recording of a
// build as a terminal would: run by Scripts/build-website, with Node's test runner. The recording
// of the demo's build that build-website makes is checked too: nothing in it the player can't
// draw.
import assert from 'node:assert/strict';
import { existsSync, readFileSync } from 'node:fs';
import { test } from 'node:test';
import { parseCast, Screen, tokenize } from '../src/components/home/desktop/cast.ts';

const here = new URL('.', import.meta.url);
const read = (path) => readFileSync(new URL(path, here), 'utf8');

/** The screen after the recording's first `count` frames (all of them by default). */
function play(recording, count = Infinity) {
  const cast = parseCast(recording);
  const screen = new Screen(cast.width);
  for (const frame of cast.frames.slice(0, count)) {
    for (const token of tokenize(frame.data)) {
      assert.notEqual(token.kind, 'unknown', `the player can't draw ${JSON.stringify(token.sequence)}`);
      screen.apply(token);
    }
  }
  return screen;
}

test("the demo's build: its live row redrawn, then the rows it ends with", () => {
  const recording = read('fixtures/demo-build.cast');
  const live = play(recording, 2).text().split('\n');
  assert.equal(live.length, 5);
  assert.match(live[4], /^ {3}⠋ 0\.1s │  Signing \(ad hoc\)\.\.\.$/);
  assert.equal(
    play(recording).text(),
    [
      '──────────┬─ Building app.wap',
      '          │',
      '     0.0s │  ADD site-demo.sh Resources/site-demo.sh',
      '          │',
      '     0.2s │  Signed (ad hoc)',
      '     0.0s │  Moved to ~/site-demo/Demo.app',
      '          │',
      '──────────┴─ Built in 0.2s (1 step ran, 0 restored from cache)',
    ].join('\n'),
  );
});

test("the demo's build: its colours and links", () => {
  const [header, , add] = play(read('fixtures/demo-build.cast')).lines;
  assert.deepEqual(header, [
    { text: '──────────┬─', classes: 'f', link: null },
    { text: ' Building ', classes: '', link: null },
    { text: 'app.wap', classes: 'b', link: 'file:///Users/demo/site-demo/app.wap' },
  ]);
  assert.deepEqual(add.find((span) => span.text === 'ADD'), { text: 'ADD', classes: 'b c34', link: null });
});

test('a live row the terminal wrapped is gone back over as the rows it took', () => {
  const screen = play(read('fixtures/wrapped-live-row.cast'));
  assert.equal(screen.text(), ['first', 'failed [check]', 'last'].join('\n'));
  assert.deepEqual(screen.lines[1], [
    { text: 'failed', classes: 'b c31', link: null },
    { text: ' ', classes: '', link: null },
    { text: '[check]', classes: '', link: 'https://example.com/check' },
  ]);
});

test('a row that adds to the screen is told from one that redraws a live row', () => {
  const screen = new Screen(80);
  assert.ok(screen.grows({ kind: 'text', text: 'a' }));
  for (const token of tokenize('a\r\nlive\r\n')) screen.apply(token);
  assert.ok(!tokenize('\u001b[1Flive again\r\n').some((token) => {
    const grows = screen.grows(token);
    screen.apply(token);
    return grows;
  }));
  assert.ok(screen.grows({ kind: 'text', text: 'next' }));
});

const generated = new URL('../src/generated/demo-build.cast', here);
test("the demo's build as Scripts/build-website recorded it", { skip: !existsSync(generated) && 'not recorded' }, () => {
  assert.match(play(readFileSync(generated, 'utf8')).text(), /\n──────────┴─ Built in [\d.]+s \(1 step ran, 0 restored from cache\)$/);
});
