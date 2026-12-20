# The website's home page, from the hero design

> **Post-implementation note (2026-12-20, Claude, at Callum's request):** done. H5 became the Guide's first-app tutorial (`docs/guide/start/first-app.md`) rather than `docs/getting-started.md`. H2, the hero's terminal playing real `wrappa build` output, is carried by the build-output plan's M7. H10's change is on the site; the claude.ai design file itself wasn't updated (another account).


Date: 2026-12-13. Status: design agreed in part (below); not built.

The design is the claude.ai artifact *Wrappa Build Hero*
(https://claude.ai/artifact/U8zjJtuPnsDwkLdmFH5ZNQ). The live site's home page
(`website/src/content/docs/index.md`) is still Starlight's stock splash page,
so none of the design is built yet. The design's example is
`.local/examples/site-demo/` (`app.wap` and `site-demo.sh`). Its `app.wap` names
the app's id itself (H10), so it's built with:

```text
wrappa build app.wap --out Demo.app --allow-path site-demo.sh
```

## Decisions (Callum, 2026-12-13)

Made on the decision page *Website hero integration*
(https://claude.ai/artifact/3e6ZyVbYVmf2P153Zu7cTX).

| # | Question | Decision |
| --- | --- | --- |
| H1 | The hero shows three lines as three slabs, but only `ADD` is a step | **Keep it as it is.** The picture abstractly shows statements, not the layers steps make (see `.local/plans/in-progress/2026-12-13-statements-model.md`). |
| H2 | What the hero's terminal shows | **Leave it for now.** `wrappa build`'s own progress output is being reworked to match it more closely; the two are synced once that's done. |
| H3 | Headline | **"Wrappa"**, with the tagline **"Like `docker build` but for making macOS apps"**. |
| H4 | The header | **A custom header on every page**, docs pages included (below). |
| H5 | "Wrap your first app" | **A short getting-started page** is written, and the button links to it. |
| H6 | The example's files | **Both files are tabs in the hero's editor**, in one panel, with `app.wap` selected by default (first asked for as two panels, then changed to tabs the same day). Installing goes in the getting-started page. |
| H7 | Below the hero | **Feature bands.** |
| H8 | The logo | **The stacked-slab mark everywhere**: Starlight's logo and the favicon (simplified to read at 16 px). |
| H9 | The docs pages' look | **The hero's accent and fonts site-wide**, self-hosted: accent `#1F63E0` (`#4A8DFF` at night), Manrope, JetBrains Mono, with Caveat on the home page only, from `@fontsource`. |
| H10 | Where the app's id is given | **In the `APP` line**: `APP --name=Demo --default-id=com.example.demo`, so the command needs no `--app-id`. Still three lines. |

### H4: a custom header everywhere

Starlight lets a site replace its `Header` component on every page
(`starlight({ components: { Header: './src/components/Header.astro' } })`). A
replacement can still use Starlight's own parts, as its built-in header does
(`virtual:starlight/components/Search`, `ThemeSelect`, `SocialIcons`,
`SiteTitle`), so search, the theme picker and the GitHub link stay. The mobile
menu's toggle is outside the header (in `PageFrame`), so the sidebar keeps
working on phones. The cost is a component override to check at each Starlight
upgrade (0.43.3 today).

The design's nav now has that shape: the mark and "wrappa", then Guide,
Reference, Modules and API, then search, the theme picker and GitHub.

## What the design now shows

- The headline and tagline (H3); the buttons link to `/getting-started/` and
  `/wrapp/overview/`.
- The editor with `app.wap` and `site-demo.sh` as tabs in one panel, `app.wap`
  selected by default and brought back to the front when a build starts (H6). The
  command is `wrappa build app.wap …`, after the language's rename to Wrapp.
- The line pop-ups link to `/wrapp/instructions/#add`, `#launch` and `#app`.
- Feature bands (H7), each with a snippet that `wrappa lint` passes:
  Windows games through the wine module (`/modules/wine/`), cached steps
  (`/building/layers/`), sandboxed builds (`/isolation/`), stores
  (`/wrapp/stores/`) and the Swift API (`/swift-api/`).
- A footer: macOS 15 or later and nothing else, and links to the docs.

## To build

- [ ] The design itself (H10): line 3 of `app.wap` becomes
      `APP --name=Demo --default-id=com.example.demo`, the terminal's
      command and its `[3/3]` step drop `--app-id`, and `APP`'s pop-up says
      it also gives the app its id. Not yet made: the design belongs to
      another claude.ai account than the one this session was signed in to
      when H10 was decided.

- [ ] `docs/getting-started.md` (H5): installing, then site-demo's two files,
      the build command and opening the app, then a next step into the spec.
      Published: an entry in `website/scripts/sync-docs.mjs`'s `published`
      list, a sidebar entry, and a row in AGENTS.md's docs table. Installing
      depends on the release plan (`2026-12-13-releasing.md`); until 0.1.0
      ships it says to build from source.
- [ ] The home page as an Astro page in the site's own style, holding the
      hero (its script and styles), the bands and the footer, in place of
      the splash page's `index.md`.
- [ ] The header (H4): a `Header` override, on every page, with the design's
      nav and Starlight's search, theme picker and GitHub link.
- [ ] The mark (H8) as Starlight's `logo` and as `website/public/favicon.svg`.
- [ ] The accent and fonts (H9), in a custom CSS file named in
      `starlight({ customCss })`, with the `@fontsource` packages.
- [ ] The terminal's output synced with `wrappa build`'s progress (H2), once
      that work is done.
- [ ] docs/documentation-tooling.md: the home page is no longer only
      `index.md`, and the header is overridden.
