/*
 * Exports each top-level layer of the open Affinity document as an SVG into the Icon
 * Composer document beside it, and updates that document's icon.json to match.
 *
 * For assets/GenericWrappIcon.af: each layer becomes
 * assets/GenericWrappIcon.icon/Assets/<layer name, lower case>.svg, drawn on the
 * document's whole canvas, so each layer keeps its place in the icon. In icon.json, the
 * group whose layer shows that SVG (or, failing that, the group named after the Affinity
 * layer) keeps its name and all its settings; a layer with no group gets a new one at the front.
 * Groups with no Affinity layer are left alone and listed at the end. Run
 * Scripts/rebuild-icon afterwards to compile the icon.
 *
 * Needs Affinity 3.3 or later (tested with 3.3.4), run from its Script Editor:
 *   1. Settings › Scripting: turn on "Enable Affinity Scripting" and, under Default
 *      Permissions, "Access the file system"; under File System access, Add the assets
 *      folder.
 *   2. Window › Scripting › Script Editor: paste this file into it (a script made before
 *      step 1 needs "File System" ticked in the ⚙ menu next to Run), and Save As… to
 *      keep it in the script library.
 *   3. With the .af document open and saved, click Run.
 *
 * Each layer is exported on its own by hiding the others for a moment; their visibility
 * is put back afterwards, which leaves some steps in the document's history.
 */

'use strict';

const { Application } = require('/application.js');
const { Document, FileExportArea, FileExportOptions } = require('/document.js');
const { File } = require('/fs.js');
const { Selection } = require('/selections.js');
const { FileSystemApi } = require('affinity:fs');

// A preset's name depends on the app's language: the first SVG preset matching this is
// used, else the first SVG preset of all.
const PREFERRED_SVG_PRESET = /export/i;

// --- Pure helpers (no Affinity API), so they can be checked outside Affinity ---------

/** A layer's name without a file extension it may have kept: "triangle.svg" → "triangle". */
function layerName(name) {
  return String(name).trim().replace(/\.svg$/i, '') || 'Layer';
}

/** A layer's name as a file name: "Big Circle" → "big-circle". */
function slug(name) {
  return (
    layerName(name)
      .toLowerCase()
      .replace(/[^a-z0-9]+/g, '-')
      .replace(/^-+|-+$/g, '') || 'layer'
  );
}

/**
 * Affinity's SVG made plain: no XML prolog or DOCTYPE, no Affinity or Serif attributes,
 * and a root sized by its viewBox. The root's style is kept, as it sets the fill rule
 * and line joins its shapes inherit.
 */
function cleanSvg(svg) {
  let text = svg
    .replace(/<\?xml[^>]*\?>\s*/g, '')
    .replace(/<!DOCTYPE[^>]*>\s*/g, '')
    .replace(/\s(?:affinity|serif):[\w-]+="[^"]*"/g, '');

  const root = /<svg\b[^>]*>/.exec(text);
  if (!root) throw new Error('the export has no <svg> element');
  const attr = (name) => {
    const m = new RegExp(`\\s${name}="([^"]*)"`).exec(root[0]);
    return m ? m[1] : null;
  };
  const viewBox = attr('viewBox');
  if (!viewBox) throw new Error('the export has no viewBox');
  const [, , width, height] = viewBox.trim().split(/[\s,]+/);
  const usesXlink = /\sxlink:/.test(text.slice(root.index + root[0].length));
  const style = attr('style');

  const opening =
    `<svg xmlns="http://www.w3.org/2000/svg"` +
    (usesXlink ? ` xmlns:xlink="http://www.w3.org/1999/xlink"` : '') +
    ` width="${width}" height="${height}" viewBox="${viewBox}"` +
    (style ? ` style="${style}"` : '') +
    '>';
  text = text.slice(0, root.index) + opening + text.slice(root.index + root[0].length);
  return text.trim() + '\n';
}

/** JSON as Icon Composer writes it: keys sorted, " : ", two-space indent. */
function iconComposerJSON(value, indent = '') {
  const inner = indent + '  ';
  if (Array.isArray(value)) {
    if (!value.length) return '[]';
    return `[\n${value.map((v) => inner + iconComposerJSON(v, inner)).join(',\n')}\n${indent}]`;
  }
  if (value && typeof value === 'object') {
    const keys = Object.keys(value).sort();
    if (!keys.length) return '{}';
    const items = keys.map((k) => `${inner}${JSON.stringify(k)} : ${iconComposerJSON(value[k], inner)}`);
    return `{\n${items.join(',\n')}\n${indent}}`;
  }
  return JSON.stringify(value);
}

/**
 * icon.json updated for the exported layers ([{ name, file }], back to front): each
 * layer's group found by its SVG, then by name, keeping its settings; a missing one
 * added at the front. Returns the new document, and the groups that matched no layer.
 */
function updateIcon(icon, exported) {
  const groups = (icon.groups || []).slice();
  const used = new Set();
  const findGroup = (layer) => {
    let i = groups.findIndex((g, i) => !used.has(i) && (g.layers || []).some((l) => l['image-name'] === layer.file));
    if (i < 0)
      i = groups.findIndex((g, i) => !used.has(i) && String(g.name).toLowerCase() === layer.name.toLowerCase());
    return i;
  };

  const added = [];
  for (const layer of exported) {
    const i = findGroup(layer);
    if (i >= 0) {
      used.add(i);
      const g = groups[i];
      const shown = (g.layers || []).find((l) => /\.svg$/i.test(l['image-name'] || ''));
      if (shown) {
        shown['image-name'] = layer.file;
        shown.name = layer.file.replace(/\.svg$/i, '');
      } else {
        g.layers = [{ 'image-name': layer.file, name: layer.file.replace(/\.svg$/i, '') }, ...(g.layers || [])];
      }
    } else {
      const title = layerName(layer.name);
      added.push({
        layers: [{ 'image-name': layer.file, name: layer.file.replace(/\.svg$/i, '') }],
        name: title[0].toUpperCase() + title.slice(1),
      });
    }
  }
  const unmatched = groups.filter((_, i) => !used.has(i)).map((g) => g.name);
  // Affinity gives its back layer first; Icon Composer is assumed, not yet checked, to
  // list its front group first.
  return { icon: { ...icon, groups: [...added.reverse(), ...groups] }, unmatched };
}

// --- Affinity -------------------------------------------------------------------------

function svgPreset() {
  const names = (FileExportOptions.allPresetNames || []).filter((n) => /svg/i.test(n));
  if (!names.length) throw new Error('Affinity has no SVG export preset.');
  return names.find((n) => PREFERRED_SVG_PRESET.test(n)) || names[0];
}

/** The document's layers, back to front, and the area that exports its whole canvas. */
function layersAndArea(doc) {
  const top = [...doc.layers];
  const artboards = top.filter((n) => {
    try {
      return !!n.isArtboardEnabled;
    } catch (e) {
      return false;
    }
  });
  if (artboards.length > 1) throw new Error('The document has more than one artboard: leave it one, or none.');
  if (artboards.length === 1) {
    const artboard = artboards[0];
    return { layers: [...artboard.children], area: () => FileExportArea.createForArtboard(artboard) };
  }
  return { layers: top, area: () => FileExportArea.createForWholeDocument() };
}

function setVisible(doc, node, visible) {
  doc.setVisible(visible, Selection.create(doc, node));
}

function readText(path) {
  return File.readAll(path).toString();
}

function writeText(path, text) {
  const f = File.create(path, 'w');
  try {
    f.writeString(text);
  } finally {
    f.close();
  }
}

function main() {
  const doc = Document.current;
  if (!doc) throw new Error('Open the .af document first.');
  const docPath = doc.path;
  if (!docPath) throw new Error('Save the document first: the .icon is found beside it.');

  const iconDir = docPath.replace(/\.[^./]+$/, '') + '.icon';
  const iconJSONPath = `${iconDir}/icon.json`;
  if (!FileSystemApi.exists(iconJSONPath)) throw new Error(`No Icon Composer document at\n${iconDir}`);
  const icon = JSON.parse(readText(iconJSONPath));

  const preset = svgPreset();
  const { layers, area } = layersAndArea(doc);
  if (!layers.length) throw new Error('The document has no layers.');

  const names = layers.map((n) => layerName(n.description));
  const files = names.map((n) => `${slug(n)}.svg`);
  const clash = files.find((f, i) => files.indexOf(f) !== i);
  if (clash) throw new Error(`Two layers would both be exported as ${clash}: rename one.`);

  const wasVisible = layers.map((n) => n.isVisible);
  const exported = [];
  try {
    layers.forEach((n, i) => {
      if (wasVisible[i]) setVisible(doc, n, false);
    });
    layers.forEach((node, i) => {
      const path = `${iconDir}/Assets/${files[i]}`;
      setVisible(doc, node, true);
      try {
        const records = doc.export(path, FileExportOptions.createWithPresetName(preset), area());
        for (const r of (records && records.all) || []) {
          if (!r.isSuccess) throw new Error(`Exporting “${names[i]}” failed: ${r.errorMessage || 'no reason given'}`);
        }
      } finally {
        setVisible(doc, node, false);
      }
      writeText(path, cleanSvg(readText(path)));
      exported.push({ name: names[i], file: files[i] });
    });
  } finally {
    layers.forEach((n, i) => {
      if (wasVisible[i]) setVisible(doc, n, true);
    });
  }

  const { icon: updated, unmatched } = updateIcon(icon, exported);
  writeText(iconJSONPath, iconComposerJSON(updated));

  Application.alert(
    `Exported ${exported.length} layers into\n${iconDir}\n\n` +
      exported.map((l) => `${l.name} → Assets/${l.file}`).join('\n') +
      (unmatched.length ? `\n\nGroups with no layer here, left as they were: ${unmatched.join(', ')}` : '') +
      '\n\nNow run Scripts/rebuild-icon.',
    'Icon exported'
  );
}

// A test outside Affinity defines __ICON_EXPORT_TEST__ to get the pure helpers.
if (typeof __ICON_EXPORT_TEST__ !== 'undefined') {
  Object.assign(__ICON_EXPORT_TEST__, { layerName, slug, cleanSvg, iconComposerJSON, updateIcon });
} else {
  try {
    main();
  } catch (e) {
    Application.alert(String((e && e.message) || e), 'Icon export failed');
  }
}
