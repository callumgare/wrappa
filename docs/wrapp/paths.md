# Paths

How a `.wap` file names a file or folder: a path with no scheme, which is in
the app or on the Mac depending on where it's written, or a path with a
scheme (`stage://…`, `store://…`, `https://…`, a module's `wine://…`), which the scheme
says the meaning of. This page lists the schemes wrappa has of its own,
and those its core modules add. How a module or `.wap` file adds one is
[extensions/extension-points.md § "REGISTER PATH-SCHEME"](../extensions/extension-points.md#register-path-scheme).

## Paths without a scheme

- **A relative path is in the app**, from its `Contents/`
  (`Resources/scummvm.icns`, `MacOS/tool`), and `..` is the app's top level:
  a [app-relative path](../glossary.md#app-relative-path).
- **In a slot that reads from the Mac building it, a
  [host-relative path](../glossary.md#host-relative-path), a relative path
  is in the `.wap` file's folder** instead (a module's own folder, in a module), as a
  Dockerfile's sources are in its build context: `ADD`'s source, a `bind`
  mount's `source=`, `USE`'s module ([types.md](types.md#text-with-a-meaning)).
  Planning writes each in full. Unlike a build context, the folder isn't
  readable for being the `.wap` file's: a file in it is read only when it's
  allowed, as any path of the Mac's is, usually with `--allow-path`
  ([isolation.md](../isolation.md)).
- **A relative path written in a module is in the module's folder, wherever
  it's used.** One in a module's `REGISTER` body (a custom instruction's
  `ADD assets/scummvm.icns …`, a block handler's `bind` mount) is read
  from the module's folder when an importer's stage uses it, not from the
  importer's. The folder is that of the file whose line takes the path: a
  module's `CONST` holding a relative path, read in an importer's `ADD`,
  is in the importer's folder.
- **An absolute path is the Mac's** (`/Volumes/Installer/setup.exe`). A
  build reads one outside the app only when it's allowed, pinned by a
  checksum, or inside an input's path, and never writes outside the app
  ([isolation.md](../isolation.md)).

## Paths given to wrappa

A path wrappa is given, not written in a `.wap` file, has every symbolic link
followed as it's given: the `.wap` file's own, each allowed path
(`--allow-path`), `--icon`'s, and an input's path
([INPUT](instructions/input.md)). So a plan is the same however its folder is reached:
from `/tmp/game` or `/private/tmp/game`, or through a link to a project
folder, it holds the real path.

A path written in a `.wap` file is made absolute and has `.` and `..` taken
out, a relative one from the `.wap` file's real folder, and is kept otherwise
as written: a link in it is followed only when the path is checked
([isolation.md § "How a path is resolved"](../isolation.md#how-a-path-is-resolved)).

## Paths with a scheme

A path with a scheme is the scheme's, a way to address something as a URL
does: `stage://prefix/drive_c`, `wine://C:\setup.exe`, `https://…`.

- **Its full form is `<name>://` and the scheme's own path**, written as
  that kind of path is, never percent-encoded, with the scheme's own
  separator: `wine://C:\Program Files\Notepad++`. A path with a space in
  it is quoted, as any word with a space is.
- **A scheme may have a short form**, a pattern a path with no scheme can
  match (`C:\Program Files\Notepad++` for `wine://…`). Several schemes may
  claim the same short form, and the newest that matches wins; the full form
  always says which is meant
  ([extensions/extension-points.md § "Its name and forms"](../extensions/extension-points.md#its-name-and-forms)).
- **A scheme's name is global**, as a URL scheme is, not under a module's
  name: `USE wine` gives the importer `wine://`, not `wine::wine://`.
- **It's resolved while planning** to a path as if written in its place (a
  path in the app, a file of the Mac's, another scheme's path, or the
  scheme's own, to download), so the plan shows what it means
  ([extensions/extension-points.md § "Resolving"](../extensions/extension-points.md#resolving)).
- **A scheme no registration names fails the plan** (`undeclared-name`),
  wherever its path is written: `foo://x` is never read as a relative path
  named `foo:`.

### Where a path can have a scheme

- **Its full form, wherever a path is taken** that it can resolve for: a
  path in the app (`ADD`'s destination, `EDIT`'s file, a mount's target, the
  program `LAUNCH` starts, and the rest), and where something is
  read from (`ADD`'s source, a `bind` or `fetch` mount's source,
  `APP --icon`). That includes a watcher's path (`FILE`, `LOG`, `GROWS`,
  `STALLED`), as a path in the app or the Mac's. It also includes a code
  instruction's options and arguments of a path's kind, resolved before
  its handler is asked: a `app-relative-path` as a path in the app, a
  `host-relative-path` as where something is read from, an `any-path` as
  either ([types.md § "Text with a meaning"](types.md#text-with-a-meaning)).
  So are paths in a list's items, a map's values and a record's fields
  of those kinds, through a `$ref` to a kind
  ([types.md § "REGISTER KIND"](types.md#register-kind)).
- **Its short form, only where a path in the app is taken.** Where a path is
  the Mac's, `C:\…` is just a name.
- **Never `USE`'s or `REGISTER`'s own path**, which are always the Mac's.
- **When planned, or, for a path only a launch knows, when reached.** A
  launch's path read from a state its `ON` sets, known only when reached,
  is resolved when the launch reaches it, through the schemes visible where
  it's written. That's as the plan resolves one it knows: a `--match` and
  `--to` by the launcher, a program by the app's copy of it, sent `resolve`
  in the `launch` phase
  ([extensions/extension-protocol.md § "At launch"](../extensions/extension-protocol.md#at-launch)).
  A scheme nothing registers there fails the step, as it fails a plan. So
  does a path a scheme answers as its own, to download, as a launch
  downloads only what its work declared when the app was built. A
  `store://` path it resolves to fails the step unless it names a store
  the launch already uses, as a store named only by a value never becomes
  the launch's
  ([`store://`](#store)). In v1, that's `EDIT`'s file, the slot of a
  `LAUNCH` block that takes a path in the app and reads one known when
  reached. Any other path known only when reached (a watcher's, read from
  a state) isn't resolved: one with a scheme fails the step, as it's never
  read as a relative path. So does a code instruction's option or argument
  of a path's kind known only when a launch reaches it, any path with a
  scheme in it failing the step before its handler is sent `execute`,
  `https://` too, as a launch downloads only what was declared when
  planned.
- **Never in a `RUN`'s command**, which wrappa doesn't split into words:
  `RUN C:\setup.exe` is handed to the shell as written, or to a
  [command runner](../glossary.md#command-runner)
  ([extensions/extension-points.md § "REGISTER COMMAND-RUNNER"](../extensions/extension-points.md#register-command-runner)).

## wrappa's own schemes

| Scheme | Is | Can be replaced |
| --- | --- | --- |
| [`stage://`](#stage) | A file or folder in another stage's tree | No, and its name can't be registered |
| [`store://`](#store) | A file or folder in a store | No, and its name can't be registered |
| [`http://`, `https://`](#http-and-https) | A download | Registrations stack on wrappa's own, the newest asked first |

### `stage://`

`stage://<stage>/<path>` is a file or folder in another stage's tree,
which nothing registers:

```wrapp
ADD stage://prefix/SharedSupport/wine SharedSupport/wine
ADD stage://wine::macfixes-11.23-build4/SharedSupport/wine SharedSupport/wine      # a module's stage
RUN --mount=type=bind,source=stage://tools/MacOS/convert,target=convert ./convert in.ini
```

- **The stage's name ends at the first `/`**, as no stage's name has one, and
  the path after it is from that stage's `Contents/`. `stage://prefix/.` is
  all of it. A module's stage is named through its namespace
  (`stage://wine::macfixes-11.23-build4/…`). A plan writes it as it's
  written, the stage named as its `STAGE` declares it and the path made
  full, as a path in the app is.
- **It's written wherever a path is read rather than written**: `ADD`'s
  source, as Docker's `COPY --from=<stage>` is, a `bind` mount's
  `source=`, `APP --icon`. As a destination, it's an error: a step only
  writes its own tree.
- **Only files come with it**, not the stage's declarations, as with
  Docker's `COPY --from` ([blocks-and-scope.md § "Inherited scope"](blocks-and-scope.md#inherited-scope)).
- **A stage it names is built first**, and one that
  names itself, directly or through others, is an error.
- **In a layer's key**, it's the key of that stage's last step
  ([building/layers.md § "What a source adds to a key"](../building/layers.md#what-a-source-adds-to-a-key)).

### `store://`

`store://<store>/<path>` is a file or folder in a
[store](../glossary.md#store)'s folder, which nothing registers:

```wrapp
ADD store://defaults/scummvm.ini Resources/scummvm.ini    # a cache store's file
RUN --mount=type=store,source=store://sign-in/config,target=config ./sign-in.sh
LAUNCH
  WINE::DRIVE a store://saves                              # a module's instruction, at launch
END
```

- **The store's name ends at the first `/`**, and is written as the store
  is named where the path is: its short name, or through a module's
  [namespace](../glossary.md#namespace) (`store://wine::temp`).
  `store://saves` is the store's folder: the `contents/` of its folder on
  disk, never what's beside it
  ([stores.md § "Where each lives"](stores.md#where-each-lives)). A `..`
  never leaves it: one that would is an error, in the plan when the path
  is known then, and failing the step when it's reached.
- **It's the store's folder on the Mac it's used on**: the building Mac's
  in a build, and the opening Mac's in a launch, filled in when reached,
  as `${store.<name>}` is
  ([stores.md § "Where each lives"](stores.md#where-each-lives)).
- **Its store is known when planned**, as a store is a
  [handle](../glossary.md#handle), whose name never comes from a value. So
  wherever the path is written, the plan treats the store as used: made or
  checked, locked for as long as what uses it lasts, and in a build, what
  it holds fingerprinted into the step's key
  ([building/layers.md § "What a source adds to a key"](../building/layers.md#what-a-source-adds-to-a-key)).
- **A build reaches only a cache or session store with it**, as it could
  by mounting one: a `store://` path naming a kept store in a build fails
  the plan, and `lint`
  ([stores.md § "What a build may reach"](stores.md#what-a-build-may-reach)). A launch may name any store.
- **It's written where a path is read from**, as `stage://` is: `ADD`'s
  source, a `store` or `bind` mount's `source=`, and an
  [executable handler](../glossary.md#executable-handler)'s options of a
  path's kind and its `stores` need
  ([extensions/extension-protocol.md § "What it needs"](../extensions/extension-protocol.md#what-it-needs)).
  In a launch, it's also `EDIT`'s target and a watcher's path (`ON FILE
  store://flags/done.flag`), each making the store the launch's
  ([stores.md § "At launch"](stores.md#at-launch)). Written with a value
  after the store's name (`store://saves/${state.file}`), it's still the
  store written; with its name from a value (`store://${state.s}/x`), the
  plan fails (`known-when-reached`). A whole path from a value
  (`${state.target}`) names no store the plan can see: it works only with
  a store the launch has for another reason, and otherwise fails the step.
  Whether a use reads the store or writes it is its slot's: `ADD` and a
  `bind` mount read it, a `store` mount and a launch's `EDIT` write it. As
  `ADD`'s destination, or any build step's, it's an error: a build step
  writes a store only through a mount of it.
- **Never in a `RUN`'s or `START`'s command**, as no scheme is: a command's
  text is the shell's, so a `store://` in it is left as written, and never
  makes its store the step's or the launch's. A launch's command takes
  `${store.<name>}`, a real folder, and a build step mounts the store.

### `http` and `https`

`http://…` and `https://…` are downloaded, wherever something is read from
(`ADD`'s source, a `fetch` mount's `url=`, and a
[mirror](../glossary.md#mirror) of either, `ADD --mirror` or `mirror=`).

- **A pinned one is kept in the
  [download cache](../building/caching.md#the-download-cache)**, and checked
  against `ADD`'s `--checksum` or a `fetch` mount's `sha256=`
  ([instructions.md § "ADD"](instructions/add.md)).
- **A request must be allowed or pinned**
  ([isolation.md § "Requests wrappa makes"](../isolation.md#requests-wrappa-makes)).
- **A `.wap` file or module can register for them too** (a download that
  needs signing in to one site): registrations stack on wrappa's own, the
  newest asked first, each able to pass a URL on to the next, down to
  wrappa's
  ([extensions/extension-points.md § "Downloading"](../extensions/extension-points.md#downloading)).

## Schemes the core modules add

A [core module](../glossary.md#core-module)'s schemes are global, as every
scheme is, once the module is imported. Each is specified in its module's
doc, and listed here, a row each, naming the scheme, its module and
what it is.

| Scheme | Module | Is |
| --- | --- | --- |
| `wine://`, short form `C:\…` | [wine](../modules/wine.md#windows-paths) | A Windows path in a Wine prefix: in the tree at build, through a drive's letter from the line after its `WINE::DRIVE` |

A scheme a `.wap` file or another module registers is its own to document.
