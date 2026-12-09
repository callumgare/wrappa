# Second Chance parity: the decisions, into the spec

Status: **agreed by Callum, 2026-12-09; written into the spec 2026-12-09.** Frozen: the spec docs, not this plan, say what wrappa does. It writes the outcomes of the
2026-12-06 parity review's decision page (the review is kept
locally, in `.local/reviews/`) into the spec. Callum and Claude.

Each item is marked:

- **Decided**: Callum's answer on the decision page, 2026-12-09.
- **Proposed**: Claude's detail for writing it up. Callum accepted every
  proposal on 2026-12-09, so each Proposed item below is agreed unless an
  item says otherwise.
- **Open**: to be settled before or while writing it up.

This is a spec-only change, as no code exists yet, so there are no tests.
When it's written up, a copy goes to `docs/historical-plans/`.

## 1. What Second Chance gives up for now

- **Decided (P2, P3):** wrappa doesn't support either of these for now.
  Second Chance loses them in the meantime:
  - **Her's optional patches.** A patch that fails fails the build. Second
    Chance's Wrappfiles leave out a patch known to fail on a source.
  - **The installer's silent run, then its wizard if the silent run didn't
    finish.** A code instruction still makes every call it declared. The
    installer module picks one way per game.
- **Decided (P4, P5, P7, P9):** these stay as the spec has them. Second
  Chance loses each:
  - **P4, data files.** A module's tables are inlined as `CONST`s.
  - **P5, locals in a custom instruction.** Nancy Drew games with two
    `PATCH`es in one stage write the second's expressions out.
  - **P7, path functions** (`stage:x:wine:C:\…`). A `stage://` path spells
    out the app's path (`SharedSupport/wine-prefix/drive_c/…`), and schemes
    don't nest.
  - **P9, secrets.** There's no `--secret` input. The caller keeps a secret
    out of the build, such as in a cache store it fills before building.
- **Decided (P6):** a build step whose program waits on the person isn't
  supported. The caller does that first. Since 2026-12-06, a platform's
  sign-in is in its own app. "Which new program is the game" becomes an
  input.
- **Proposed:** each is a row, or an addition to a row, in
  [second-chance.md § "Wrappfile deviations"](../second-chance.md#wrappfile-deviations),
  dated 2026-12-09, and marked "for now" where Callum said so (P2, P3):
  - P2 and P6 extend the row on steps (`--on-failure=ask`, a build never
    asks).
  - P3 is a new row on a code instruction's declared calls.
  - P4 is a new row on data files.
  - P5 extends the `VAR` row.
  - P7 is a new row on path functions.
  - P9 is a new row on secrets.

## 2. `APP --store` (P20)

- **Decided:** an `APP --executable` app's program finds its stores by name
  only if the Wrappfile names them on `APP`.
- **Proposed:** the syntax and its rules.

  ```dockerfile
  APP --executable=MacOS/second-chance-launcher \
      --store=saves --store=wine::prefix-data --store=wine::temp --store=wine::gstreamer
  ```

  - `--store=<name>` is repeatable, and allowed only with `--executable`.
    Without `--executable`, `lint` fails it.
  - Each name is a store declared where the target can see it. A module's
    is written through its namespace. A name that isn't declared fails the
    plan.
  - `launch.json`'s `stores` are those the build uses plus those named.
    `StoreLocation(app:named:)` finds only those.
  - `--store` takes a store, so it's a handle written bare.
- **Decided (Callum, 2026-12-09): a session store can't be named.**
  `lint` fails it. An `APP --executable` app has no launch of wrappa's,
  so nothing makes or removes a session for its program, and the store's
  folder would have no path. If `WrappaRuntime` later lets a program start
  and end a session, this can be allowed.

## 3. Download mirrors (P10)

- **Decided:** `ADD` takes `--mirror=<url>`, repeatable.
- **Proposed:** the rules.
  - The `fetch` mount takes a repeatable `mirror=` setting too.
  - `--mirror` is allowed only with `--checksum`, as the checksum is what
    makes another URL safe. Without it, `lint` fails.
  - The URLs are tried in order: the main one, then each mirror. A mirror is
    tried after a connection failure, an HTTP status that isn't 2xx, or a
    checksum mismatch. The step fails only when every URL has failed, and
    the error lists each URL and why it failed.
  - The download cache is keyed by checksum, so whichever URL filled it,
    any later build finds it.
  - The plan lists the mirrors. They're not in the layer key, as the
    checksum already is.
  - A registered `https` handler handles a mirror's URL as it handles the
    main one.

## 4. `EDIT --ini`: folders, globs and other encodings (P11)

- **Decided:** the target may be a folder or a glob, and a file in another
  encoding is edited byte for byte.
- **Proposed:** the rules.
  - **A folder** means every `*.ini` directly in it, not in its subfolders.
  - **A glob** uses `*` and `?` in the last part of the path only
    (`"C:\Iji\*.ini"`, as `wine::link` takes).
  - **No file matched** fails the step, naming the pattern.
  - Each file is edited as one file would be. `--keys-must-exist` applies
    to each.
  - **A file in another encoding** is one with no UTF-16 byte-order mark
    that isn't valid UTF-8 (Windows-1252, and so on). It's read and written
    as bytes. Sections and keys are matched ignoring ASCII case. A value
    that isn't ASCII fails the step for such a file, as its encoding can't
    be known. Line endings are kept, as they are today.

## 5. A handler's signals while it works (P12)

- **Decided:** a code instruction may declare signals and trigger them
  while it works.
- **Proposed:** how it works.
  - **`describe` lists the signals it may trigger**, each with a data
    schema. These are signals of its own, named through its module's
    namespace (`steam::download`), as a module's own signals are.
  - **While its step runs**, the handler sends `trigger` requests, as a
    watchable's `watch` already does
    ([extension-protocol.md § "Watching"](../extensions/extension-protocol.md)),
    at any point, outside its calls' order. Their data is checked against
    the schema, and a mismatch fails the step.
  - **They're progress, not results**, so they aren't replayed from a
    restored layer. They come as the builder's events like any trigger, and
    an `ON` may listen to them.
  - This removes the item from states-and-signals.md § "Not decided yet".

## 6. A "quiet" watcher (P13)

- **Decided:** a general watcher that triggers when none of a set of
  signals has triggered for a while.
- **Proposed:** the syntax and its rules.

  ```dockerfile
  SIGNAL busy ON WINE::BUSY-SIGNAL
  SIGNAL log-line ON LOG "drive_c/setup.log" MATCHES "."
  SIGNAL growing ON GROWS "drive_c/Program Files/Drift"
  SIGNAL stuck ON QUIET busy log-line growing --for=10m
  RUN --fail-when=stuck wine 'D:\setup.exe'
  ```

  - `QUIET <signal>… --for=<duration>` is one of wrappa's own watchables.
  - It triggers once a duration passes with no trigger of any of its
    signals. Each trigger restarts the count.
  - It triggers once per quiet spell: it triggers again only after one of
    its signals has triggered again.
  - It's armed while any of its signals is, and counts from when it's
    armed. It has no data.
  - It's the first watcher over other signals, so "a signal has one
    watcher" stays true. QUIET is one watcher that reads several signals.
    The general "Combining watchers" item stays open for `--any` and
    `--all` with data.
- **Decided (Callum, 2026-12-09):** `STALLED` stays as it is, as Second
  Chance has it.

## 7. Two libraries: Wine, and its windows (P17)

- **Decided:** there are two libraries. One manages Wine in general. The
  other manages windows, and wraps or extends the first.
- **Proposed:** what each holds.
  - **The Wine library** is as wine.md § "What it is" describes today, plus
    § 10's additions. It has no AppKit.
  - **The window library** depends on the Wine library and adds Wine's host
    mode, copied from Second Chance: the Mach service Wine's Mac driver
    hands a program's windows to (`WINEMAC_HOST_SERVICE`, `WINE_HOST_PID`,
    the prefix's `HostWindows`), and the AppKit host that shows them as the
    app's own. Both are plain Swift, depend on none of wrappa's targets, and
    are products of the package named without "wrappa".
  - Second Chance's launcher links both. wrappa's own launcher would too,
    once its launch shows Wine's windows.
- **Decided (Callum, 2026-12-09):** in Second Chance, the host's AppKit
  behaviour covers fullscreen Spaces, the pointer, the close button, the
  Window menu, unplugged displays, input methods and Metal views. The spec
  gets a short section in wine.md now: what host mode is, its
  wiring, which library holds it, and that a version needs `app-embedded`
  (§ 8). The rest of the behaviour waits until wrappa's launcher uses it,
  with Second Chance's `docs/wine.md` as the reference.
- **Decided (Callum, 2026-12-09): `WineKit` and `WineHostKit`.** The
  names match Second Chance's own `WineKit` and divadretlaw's. That only
  matters if Second Chance links both during its move, and then it's
  Second Chance's to resolve (it drops its own as it moves).

## 8. Wine builds, copied from Second Chance (P18)

- **Decided:** copy Second Chance's model.
- **Proposed:** the details.
  - **Wine comes from `wine-mac-builds`**, our builds of WineHQ's releases
    with CrossOver's, Sikarugir's and our own Mac fixes. Its patches are
    in `wine-mac-binaries`. wine.md says this in place of "Wine comes from
    `wine-mac-binaries`".
  - **The module offers the versions Second Chance does**
    (`macfixes-11.23-build4` and the rest). The examples use 11.23. `wine::v10` and `wine::v11-21`
    go.
  - **Only exact builds have stages, for now** (Callum, 2026-12-09). There's
    no stage for a major version, like Second Chance's `wine@11`, that picks
    the newest build. It may come later. This is a deviation from Second
    Chance, recorded in wine.md's table.
  - **A version may be marked `preview`**, copied from Second Chance. With
    exact builds only, this only says the build is still being tried. It
    matters once a stage for a major version comes.
  - **A version lists its features** (`has`), by name, so nothing guesses
    from a version number. The names are Second Chance's: `msync`,
    `plugin-hook`, `app-embedded`, `activation-policy`, `host-event-time`,
    `color-depth`, `gdi-scaled-centred`, `cocoa-start-wait`,
    `rosetta-fs-addr32`, `rosetta-softice-probes`, plus `view-layer` for
    § 9.
  - **The Wine library acts on them**, reading them from the version record
    (§ 10), and the module's instructions check them when planning. For
    example, a `ColorDepth` registry edit needs `color-depth`.
  - **An update moves an app only to another Wine of the same major
    version**, as in Second Chance, naming the new build exactly. Crossing
    majors builds the app afresh.
- **Decided (Callum, 2026-12-09): a version's stage is named by its
  wine-mac-builds build id without the leading `wine-`**:
  `wine::macfixes-11.23-build6` for the release
  `wine-macfixes-11.23-build6`. The release's platform suffix
  (`-macos-x86_64`) isn't part of the build id. Stage names allow `.`
  ([syntax.md](../wrappfile/syntax.md)).
  - In the prose, a version is written by its build id
    (`macfixes-11.23-build4`), not Second Chance's `11.23-macfixes.4`.

## 9. Direct3D 10 and 11 (P19)

- **Decided:** core wine instructions.
- **Proposed:** three instructions, copying Second Chance's.

  ```dockerfile
  WINE::DXMT                                 # DXMT 0.80 into SharedSupport/dxmt
  WINE::DXVK --into="C:\Program Files\Key Fairy"
  WINE::BUILTIN-DIRECT3D                     # Wine's own d3d8/9/10core/11, dxgi first
  ```

  - **`WINE::DXMT`** lays DXMT 0.80 (its last MIT release) into
    `SharedSupport/dxmt/`, laid out as Wine's own DLLs are. The runner sets
    `WINEDLLPATH_DXMT` whenever that folder is there.
  - **`WINE::DXVK --into=<folder>`** puts DXVK-macOS 1.10.3's 64-bit
    `d3d11.dll` and `d3d10core.dll` in the program's folder.
  - **`WINE::BUILTIN-DIRECT3D`** sets the prefix-wide DLL overrides, for a
    release that ships a DXVK which can't make a device on a Mac (Her's
    Steam releases).
  - Each download is pinned by checksum, through a `fetch` mount.
  - **DXMT and DXVK draw into a Metal layer**, so with host mode the Wine
    version needs `view-layer`. Without it, the app keeps Wine's own
    windows, and planning warns.

## 10. Fixes that follow Second Chance (no decision needed)

The spec copies Second Chance unless Callum decides otherwise. These follow
its changes since 11-16, and the review's findings:

- **The runner's environment** (wine.md § "Running programs"):
  - `WINEDEBUG=-all,err+all,trace+msgbox`, so a message box's text reaches
    the log.
  - In-process helpers load through `WINEMAC_PLUGINS` (with `plugin-hook`).
  - `WINEDLLPATH_DXMT` is set (§ 9).
  - An unattended build gives every Wine program
    `WINEMAC_ACTIVATION_POLICY=accessory`, in Wine's processes only (with
    `activation-policy`).
- **`--colors` goes** from the runner's options and the example at :179.
  A program that needs fewer colours gets `EDIT --registry` of
  `AppDefaults\<exe>\Mac Driver\ColorDepth` (with `color-depth`).
- **Shutdown**: `lsass.exe` is one of Wine's system programs. A session
  ends once only system programs and caller-named leftovers remain (Steam's
  overlay and web helper). The library takes the leftovers' names (wine.md,
  implementation-notes.md § "Shutting Wine down").
- **Every profile's folders are unlinked** when a prefix is created,
  `users/Default/*` included (wine.md § "The prefix").
- **A caller's own launcher** (wine.md, a new short section, as rosetta.md
  has):
  - It finds the wine module's stores by name (§ 2) or by their fixed keys,
    holds their locks through `WrappaRuntime`, and gives the library their
    folders. The library knows nothing of wrappa's stores.
  - Launch-time Wine setup (`wine::link`, `wine::registry`, the runner's
    launch options, `WINE::DRIVE` in a `LAUNCH`) isn't written in the
    Wrappfile of an `APP --executable` app. The caller does it through the
    library.
- **P14 and P15 are decided as library only**: a build gets no
  Windows-process watchable and no runner `--env`. Fix wine.md § "What
  isn't the module's", which says one program's helpers are "its
  Wrappfile's". They're the caller's, through the library.
- **The library's additions**, from the review's list:
  - streamed output
  - Windows processes by exe name
  - the caller's environment variables and plugins
  - shutdown with leftovers
  - drives at launch (§ 11)
  - finding a shadow
  - keeping secondary programs as accessories
  - migrating an older prefix format
- **`--unpack` migrates an older prefix format** when it can, and fails
  clearly when it can't (the library note's plan).
- **GAP-20**: say that a relative path in a module's `REGISTER` body
  resolves in the module's folder, wherever it's used.

## 11. Drives at launch (P16)

- **Callum's question:** do drive links need remaking at each launch?
- **Why they are remade today** (wine.md § "Drives"):
  - The app may have moved since the last launch, and a drive's folder in
    the app moves with it.
  - A signed app may hold no link out of itself.
  - The image is attached at a fixed path outside the app,
    `~/Library/Caches/wrappa/wine/<app id>/prefix`, so a relative link from
    there can't reach into the app.

  A drive inside the prefix already needs nothing remade.
- **Decided (Callum, 2026-12-09): they needn't be.** The library places one link beside the
  attached image, `~/Library/Caches/wrappa/wine/<app id>/app`, pointing at
  the app's `Contents/`. It's remade at each launch, as attaching the image
  already is. Every drive in the app is then a relative link through it,
  baked into the image: `d:` → `../../app/SharedSupport/discs/disc-1`.
  - **At build**, the prefix is a folder at `SharedSupport/wine-prefix`,
    so `SharedSupport/app` → `..` makes the same relative link reach
    `Contents/`. It stays inside the app, so signing allows it.
  - **A store as a drive**: its folder is at a fixed depth under the home
    folder, so a relative link from the mount point reaches it, as a
    store's lock link does.
  - **Only a drive at a path of the Mac's** (`/Volumes/Drift`, the
    author's lookout) still needs a record and a link made at launch. It
    goes in the record below.
- **Decided (Callum, 2026-12-09): a record beside the image**, `SharedSupport/wine-prefix.json`,
  written by the library when it packs. It holds the format version, the
  Wine version and its features (§ 8), the image's hash (which today has
  no stated home, review item 2), and the Mac-path drives.
  - It's readable before the image is attached, which the shadow's name
    needs.
  - It's still the library's, so whoever opens the prefix reads the same
    record.
  - This keeps your lean ("the library writes it"), placed beside the
    image rather than inside it.
- **Decided (Callum, 2026-12-09):** the `drives` state is kept only at
  build, for the Mac-path drives the record lists, and for a session to
  place them while it's open.

## 12. Docs to change

| Doc | Change |
| --- | --- |
| `docs/second-chance.md` | Deviation rows (§ 1) |
| `docs/wrappfile/instructions.md` | `APP --store` (§ 2); `ADD --mirror` and the `fetch` mount's `mirror` (§ 3); `EDIT --ini` (§ 4); `QUIET` in the watchers table (§ 6) |
| `docs/building/planning.md` | `launch.json`'s `stores` (§ 2); mirrors in the plan (§ 3) |
| `docs/app-runtime.md` § "Another executable", `docs/swift-api.md` § "WrappaRuntime" | Stores found by name only when named on `APP` (§ 2) |
| `docs/building/caching.md` | The download cache filled from any mirror (§ 3) |
| `docs/wrappfile/states-and-signals.md` | `QUIET` (§ 6); a handler's signals (§ 5); "Not decided yet" trimmed |
| `docs/extensions/executable-handlers.md`, `extension-protocol.md` | `describe`'s signals, `trigger` during `execute` (§ 5) |
| `docs/extensions/extension-points.md` | `QUIET` among wrappa's own watchables (§ 6) |
| `docs/modules/wine.md` | § 7 to § 11, and its deviations table |
| `docs/swift-api.md` § "Where it lives" | The two libraries (§ 7) |
| `docs/implementation-notes.md` | Shutting Wine down: `lsass`, leftovers (§ 10) |
| `docs/wrappfile/paths.md` | GAP-20's clarification (§ 10) |
| `docs/glossary.md` | Terms for host mode, a Wine version's features, a mirror, if they're used as terms |
| `docs/cli.md` | `lint`'s new checks (§ 2, § 3) |

## 13. Choices made while writing it up

These weren't in the plan. They were made while writing it into the spec, and
Callum hasn't confirmed them yet:

- **A code instruction's signals (§ 5):**
  - `trigger` is an exception to the protocol's "one at a time" rule.
  - A handler the Wrappfile registers names its signals plainly.
  - A name that clashes with a declared signal or state is an error.
  - Two uses that declare one signal must give the same schema.
  - It works the same in a `LAUNCH` block.
  - The `WrappaExtensionKit` names are `step.signal(_:fields:)` and
    `trigger(_:)`.
- **`QUIET` (§ 6):**
  - The plan's example used `WINE::BUSY-SIGNAL`, which returns a signal
    and triggers on idleness, so it was dropped from the example.
  - "Armed while any of its signals is" is written as an exception to the
    rule that a signal with no params is armed from its declaration.
- **`APP --store` (§ 2):**
  - A program finds by name both the stores the build uses and those named.
  - `--store` goes with `--executable` on the same `APP`, the last `APP`
    winning, as `--icon` does.
- **Mirrors (§ 3):**
  - `--mirror` on a source that isn't a download is an error.
  - A 429 or 503 is waited out, as caching.md says, before the next mirror
    is tried.
- **`EDIT --ini` (§ 4):** `--create` with a folder or glob is an error.
- **GAP-20:** a module's `CONST` holding a relative path, read on an
  importer's line, is in the importer's folder, as the folder is that of
  the file whose line takes the path.
- **Wine (§ 8 to § 11):**
  - `view-layer` is taken from Second Chance's `docs/wine.md` (builds 3 to
    6), as its `has` lists don't name it. Its `gl-backing-raw-size` is
    left out.
  - Every build gives Wine's programs `WINEMAC_ACTIVATION_POLICY=accessory`,
    as a wrappa build is always unattended.
  - A missing feature fails the plan, except DXMT or DXVK without
    `view-layer`, which warns.
  - "Same major only" is enforced by `--unpack`.
  - Only a caller of `WineKit` names shutdown's leftovers. The module gets
    no runner option for them.
- **Left open in the spec:**
  - how planning knows which Wine version a stage installed, for feature
    checks (probably a module state);
  - `WINE::INSTALL`'s default `--version`, now that only exact builds have
    stages;
  - whether `SharedSupport/app` → `..` (a folder cycle inside the app)
    upsets signing, copying or a folder's NAR hash;
  - `lint` can't see a code instruction's signals, as `describe` in the
    `lint` phase lists none, so an `ON SIGNAL` naming one can't be checked
    there.
