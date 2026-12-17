// The home page's code, coloured at build time by the same grammars as the docs' examples
// (docs/language-support.md § "This site"): Wrapp's own TextMate grammar, and Shiki's Swift
// and shell. The tokens are given classes, not colours, so the page's stylesheet colours
// them in light and dark alike: kw (keywords), op (options), st (strings), ex (`${…}`
// expressions) and cm (comments).
import { createHighlighter, hastToHtml, type DecorationItem, type Highlighter } from 'shiki';
import wrapp from '../../../../editors/grammar/wrapp.tmLanguage.json';

export type Lang = 'wrapp' | 'swift' | 'sh';

/** A piece of code to wrap in an element of its own, such as a name an arrow points at. */
export interface Mark {
  /** The text to wrap, found from the start of the code (or after `after`). */
  text: string;
  /** Text the mark comes after, when `text` occurs earlier too. */
  after?: string;
  /** The wrapping element's attributes. */
  attrs: Record<string, string>;
}

// Each class's scopes. The theme gives each class a colour of its own, which is read back
// from the tokens as the class.
const classes: Record<string, string[]> = {
  kw: ['keyword', 'entity.name.namespace', 'storage', 'support.type.swift'],
  op: ['variable.parameter.option'],
  st: ['string.quoted'],
  ex: ['variable.other.wrapp', 'variable.language.wrapp', 'punctuation.section.interpolation'],
  cm: ['comment'],
};
const colourOf = (i: number) => '#' + (i + 1).toString(16).padStart(6, '0');
const classOf = new Map(Object.keys(classes).map((name, i) => [colourOf(i).toUpperCase(), name]));

let highlighter: Promise<Highlighter> | undefined;
function load(): Promise<Highlighter> {
  return createHighlighter({
    themes: [
      {
        name: 'classes',
        type: 'light',
        fg: '#000000',
        bg: '#FFFFFF',
        settings: Object.values(classes).map((scope, i) => ({ scope, settings: { foreground: colourOf(i) } })),
      },
    ],
    langs: [{ ...(wrapp as object), name: 'wrapp' } as never, 'swift', 'shellscript'],
  });
}

/**
 * The code as HTML, one string per line: each token a span with its class, and each mark
 * an element of its own around the tokens it covers.
 */
export async function highlight(code: string, lang: Lang, marks: Mark[] = []): Promise<string[]> {
  highlighter ??= load();
  const decorations: DecorationItem[] = marks.map((mark) => {
    const from = mark.after ? code.indexOf(mark.after) + mark.after.length : 0;
    const start = code.indexOf(mark.text, from);
    if (start < 0) throw new Error(`highlight: "${mark.text}" isn't in the code`);
    return { start, end: start + mark.text.length, properties: mark.attrs, alwaysWrap: true };
  });
  const root = (await highlighter).codeToHast(code.replace(/\n$/, ''), {
    lang: lang === 'sh' ? 'shellscript' : lang,
    theme: 'classes',
    decorations,
    transformers: [
      {
        span(node) {
          const colour = String(node.properties.style ?? '').match(/color:\s*(#[0-9a-f]{6})/i)?.[1];
          delete node.properties.style;
          const name = colour && classOf.get(colour.toUpperCase());
          if (name) node.properties.class = name;
        },
      },
    ],
  });
  // <pre><code><span class="line">…</span>\n…</code></pre>
  const pre = root.children[0];
  const codeEl = pre.type === 'element' ? pre.children[0] : undefined;
  if (codeEl?.type !== 'element') throw new Error('highlight: unexpected output');
  return codeEl.children
    .filter((node) => node.type === 'element')
    .map((line) => hastToHtml(line.type === 'element' ? line.children : []));
}
