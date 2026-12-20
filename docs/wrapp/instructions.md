# Instructions

| Instruction | Is | Does |
| --- | --- | --- |
| [`ADD`](#add) | step | Puts a file or folder in the tree, from the `.wap` file's folder, another stage, an input or a download, unpacked if asked. |
| [`APP`](#app) | record | Says what the app is: its id, name and icon. |
| [`BREAK`](#break) | control | Leaves the loop around it, at launch. |
| [`CONST`](#const) | declaration | A fixed value. |
| [`EDIT`](#edit) | step | Changes settings in `.ini` files or a property list. |
| [`FOR`](#for) | block | Runs its body once for each item of a list. |
| [`FROM`](#from) | base | Builds the top level on a stage or a folder, in place of an empty tree. |
| [`IF`](#if) (`ELSE IF`, `ELSE`) | block | Steps for some builds only. |
| [`INPUT`](#input) | declaration | A value from outside. |
| [`LAUNCH`](#launch) | record, or block | How the app starts its program, or the steps it runs, and the stores they see. |
| [`LAYER-HINT`](#layer-hint) | block | Where a layer is worth keeping. |
| [`LOCK`](#lock) | declaration | A lock stores are used under. |
| [`MOUNT`](#mount) | declaration | Places a store, a file or a download in the tree until its `UNMOUNT`. |
| [`ON`](#on) | block | Listens for a signal, a state changing, a condition or a watcher, and runs its body each time it's triggered. |
| [`REGISTER`](#register) | block, or declaration | Registers a handler: a custom instruction (`REGISTER INSTRUCTION`), an unpacker, a path scheme, an editor for `EDIT`, a command runner, a mount type or a kind of thing `ON` can watch (`WATCHABLE`) ([Extension points](../extensions/extension-points.md)); or declares a kind (`REGISTER KIND`). |
| [`REPEAT`](#repeat) (`UNTIL`) | block | Runs its body until a condition holds, at launch. |
| [`RETURN`](#return) | control | The handle a custom instruction gives the statement that uses it. |
| [`RUN`](#run) | step | Runs a shell command, sandboxed. |
| [`SET`](#set) | change | A new value for a `STATE`. |
| [`SIGNAL`](#signal) | declaration, or block | Names a signal: its watcher, its parameters and its data. |
| [`STAGE`](#stage) | block | A stage: a tree to build on, copy from or build. |
| [`START`](#start) | declaration | Starts a process that runs beside the steps after it. |
| [`STATE`](#state) | declaration | A value that can change. |
| [`STOP`](#stop) | declaration | Stops a started process. |
| [`STORE`](#store) | declaration | A store: data kept outside the app. |
| [`TRIGGER`](#trigger) | event | Triggers a signal by hand, with its data. |
| [`TRY`](#try) (`ELSE`) | block | Runs its body, and its `ELSE` if a step in it fails, at launch. |
| [`UNMOUNT`](#unmount) | declaration | Removes a `MOUNT`'s mount. |
| [`USE`](#use) | import | Imports a module. |
| [`WAIT`](#wait) | declaration | Waits for a started process to end by itself. |
| [`WHILE`](#while) | block | Runs its body while a condition holds, at launch. |

What the "Is" column means:

- **step**: changes the [tree](../glossary.md#tree), and its result can be
  kept as a layer ([step](../glossary.md#step)).
- **record**: written into the plan and the app, and runs nothing
  ([record](../glossary.md#record)).
- **declaration**: names something the statements after it use, such as a
  value, a store, or a process or mount that lasts until it's ended.
- **block**: holds a body of statements ([block](../glossary.md#block)).
- **control**: decides where a body goes next. **change**: gives a `STATE` a
  new value. **event**: triggers a signal. **import**: brings in a module.
  **base**: what the top level's tree starts from.

> **How to read this page.** Each section starts with what the instruction
> does, its synopsis and a few examples, then its options and what's good to
> know. The precise rules and the errors it can give are in the collapsed
> parts after them.

A step that fails fails the build. A build never asks anything: what it
needs is given before it starts.

Besides these, a `.wap` file can use the instructions it defines with
[`REGISTER INSTRUCTION`](#register-instruction), its modules', and [code instructions](../extensions/executable-handlers.md).

**A `.wap` file is made of [statements](../glossary.md#statement)**, each a
use of an instruction. Which instructions a statement may use depends on
its [context](../glossary.md#context), the kind of body it's in:

- A stage, a handler, a launch and the top level take the instructions
  listed here.
- A [signature](../glossary.md#signature) takes [`PARAM`](#param).
- A kind or a signal takes [`FIELD`](#field), and a `SIGNAL`'s body its
  [watcher](../glossary.md#watcher)'s `ON` too
  ([Instructions of other contexts](#instructions-of-other-contexts)).

Each instruction's signature lists the contexts it may be used in. One used
in another context fails the plan, and `lint`
([Blocks and scope](blocks-and-scope.md)).

**How a statement is written** (its words, quoting, options, `=` and `AS`) is
in [syntax.md](syntax.md). What kinds of value there are, and `--kind`, are
in [types.md](types.md), and when each value is known is in
[execution-model.md § "When a value is known"](../execution-model.md#when-a-value-is-known).
An input is read as `${input.<name>}` inside a word, and as `input.<name>`
where a whole expression is expected (after `=`, or as a condition).

**What runs a process or changes the tree needs one**: the steps (`ADD`,
`RUN`, `EDIT`), and `START`, `STOP`, `WAIT`, `MOUNT` and `UNMOUNT`. Where
there's no tree, they're skipped, as the top level's [`FROM`](#from) is:
at the top level when a target is given, and in a module's top level. Everything else takes effect, in the run order
([execution-model.md § "The top level and the tree"](../execution-model.md#the-top-level-and-the-tree)).

A block instruction (`IF`, `REGISTER`, `LAUNCH` and `SIGNAL` in their block
forms, `FOR`, `LAYER-HINT`, `ON`, `STAGE`, `TRY`, `WHILE`) ends with `END`,
which is part of it rather than a statement of its own
([Ending a block](blocks-and-scope.md#ending-a-block)). `REPEAT` ends with
its `UNTIL <condition>` instead.

## ADD

Puts a file or folder in the app: from beside the `.wap` file, from another
stage, from the Mac or an input, or from a download, which it can unpack.

```wrapp
ADD [--checksum=sha256:<hash>] [--mirror=<url>]… [--unpack[=<path in archive>]]… [--accept-license] [--chmod=<mode>] [--rebuild-on-contents-change=false] <src> <dest>
```

```wrapp
ADD stay-awake.sh MacOS/stay-awake.sh                 # a file beside the .wap file
ADD ${input.installer} Resources/installer.exe        # a file given as an input
ADD stage://prefix/SharedSupport/wine SharedSupport/wine  # a folder from another stage
ADD --chmod=755 --checksum=sha256:9e2a… https://example.com/tool MacOS/  # a program, made runnable
ADD --checksum=sha256:5614… --unpack=ScummVM.app \
    https://downloads.scummvm.org/frs/scummvm/2026.4.0/scummvm-2026.4.0-macosx.dmg \
    Resources/ScummVM.app                             # one folder from a disk image
ADD --checksum=sha256:928fcf34efd0719a3560cbab6821d71ce686b6315e8825360fba87a7a94d7846 --unpack=opengfx-7.1.tar --unpack \
    https://cdn.openttd.org/opengfx-releases/7.1/opengfx-7.1-all.zip \
    Resources/baseset/                                # a tar inside a zip, both unpacked
ADD --checksum=sha256:5320… --mirror=https://mirror.example.org/bass-cd-1.2.zip --unpack \
    "https://downloads.scummvm.org/frs/extras/Beneath%20a%20Steel%20Sky/bass-cd-1.2.zip" \
    Resources/                                        # a second place to get the same file
```

| Option | Does |
| --- | --- |
| `--checksum=sha256:<hash>` | Pins the source: the step fails if it differs. `wrappa hash <path>` prints one. |
| `--mirror=<url>` | Another URL for the same pinned download, tried when the ones before it fail. |
| `--unpack[=<path in archive>]` | Unpacks an archive into `<dest>`, or takes one file out of it. |
| `--accept-license` | Accepts the licence agreement a disk image asks for when it's attached. |
| `--chmod=<mode>` | Sets the mode of what's added, in octal (`755`). |
| `--rebuild-on-contents-change=false` | For a source in a store: the step isn't run again when only the store's contents change. |

**Good to know**

- A `<dest>` ending in `/` is a folder, and the file keeps its name inside it.
- **A download is `644`**, so a downloaded program needs `--chmod=755` to run.
- A download without `--checksum` is fetched again every time the step runs,
  and never kept in the download cache.
- A file from the Mac is read only when it's allowed: pinned by a checksum,
  inside an input, or given with `--allow-path`
  ([isolation.md § "Paths outside the app"](../isolation.md#paths-outside-the-app)).
- Nothing is unpacked unless the step asks, with `--unpack`.

> **Familiar with Docker?** Docker's `ADD` unpacks a local tar archive whether
> or not you meant it to, which is why Docker recommends `COPY` for plain
> files. wrappa's unpacks only with `--unpack`, so it's safe for plain files
> too, and there's no `COPY`. Where a Dockerfile writes
> `COPY --from=<stage> <path>`, a `.wap` file names the stage's file as a
> path: `ADD stage://<stage>/<path>`.

<details>
<summary>Full rules: sources, destinations, checksums, mirrors and unpacking</summary>

**One source and one destination**, the destination in the app. A
download's [mirrors](../glossary.md#mirror) are other places to get the same
source, not more sources.

- **`<src>` says what's added**:
  - **A URL** (`https://…`) is downloaded, a pinned one found in the
    [download cache](../building/caching.md#the-download-cache) first. So is
    a path in a registered scheme that downloads (`ftp://…`), by its
    handler ([extensions/extension-points.md § "Downloading"](../extensions/extension-points.md#downloading)).
  - **A path scheme's other paths** are resolved first, and added as what
    they resolve to (`gog://…` to `https://…`).
  - **`stage://<stage>/<path>`** is a path in another stage's tree
    (`stage://prefix/SharedSupport/wine`), from its `Contents/`, and checked
    against that stage. A module's stage is named as anywhere else:
    `stage://wine::macfixes-11.23-build4/SharedSupport/wine`. Only its files come, not its
    declarations ([paths.md § "`stage://`"](paths.md#stage)).
  - **Any other path** is a file or folder of the Mac's, read only if it's
    allowed ([isolation.md](../isolation.md#paths-outside-the-app)). A
    relative one is in the `.wap` file's folder (a module's own folder, in a
    module). An input's path (`${input.disc-1}`, or
    `${input.disc-1}/setup.exe` for a file in it) is allowed by the input.
  - **A folder's contents are added** into the folder `<dest>`, as `COPY`'s
    are in a Dockerfile.
- **Where it goes follows `<dest>`, as for Docker's `COPY`**: a file is put
  at `<dest>`, or, when `<dest>` ends in `/`, into that folder under its own
  name. A download's name is the last segment of its URL's path,
  percent-decoded (`https://example.com/dl/bass%20cd%201.2.zip` is
  `bass cd 1.2.zip`); one whose path ends in `/` has none, so its `<dest>` must
  name the file, and one ending in `/` too fails the plan
  (`download-needs-a-name`). It's always the main URL's, never a mirror's, so `<dest>`
  means the same whichever URL gave the file. A missing folder is made.
- **It replaces what's there**: a file of the same name is overwritten, and a
  folder's contents are merged into a folder already there, file by file.
- **`--checksum=sha256:<hash>`** pins the source, in hex. It's optional.
  What's hashed follows from the source, so a `.wap` file never says which:
  - **A file** (downloaded or read) is hashed as its bytes, as
    `shasum -a 256` hashes it.
  - **A folder** is hashed as Nix hashes one: its NAR serialisation (the
    folder checksum, below).
  - **A source that doesn't match it fails the step**, naming the source as
    written, with the checksum expected and the one found. A folder is checked as
    it's added: what's hashed is what was added alone, before it's merged
    into a folder already at `<dest>` and before `--chmod` changes it.
  - **It allows what it pins**: a URL pinned by one may be requested, and a
    path pinned by one read, wherever it is.
  - **Without it, the source must be allowed some other way**: a URL by
    [isolation.md § "Network access"](../isolation.md#network-access) (an
    allowed request, or beneath an input's URL), a path by
    [§ "Paths outside the app"](../isolation.md#paths-outside-the-app) (an
    allowed path, or inside an input's path), and a stage's always is. One
    that isn't allowed fails the plan.
  - **Without it, a URL is downloaded every time the step runs**, as Docker's
    `ADD` of a URL is, and never kept in the download cache, since nothing
    names it there. Its layer key includes the hash of what was downloaded, so
    a file that changed upstream makes the step, and every step after it,
    fresh. The file downloaded while the keys are worked out is the one the
    step adds, so it's never downloaded twice in one build
    ([building/layers.md § "What a source adds to a key"](../building/layers.md#what-a-source-adds-to-a-key)).
- **`--mirror=<url>`**, as many as needed, is another URL for the same
  download, tried when the ones before it have failed.
  - **Only with `--checksum`**, as the checksum is what makes another URL
    safe: whatever a mirror serves is used only if it's the file pinned.
    Without it, `lint` fails ([cli.md § "What it checks"](../cli.md#what-it-checks)).
    The source must be a download too.
  - **The URLs are tried in order**: the main one (`<src>`), then each
    mirror as written. The next is tried after a connection failure, an
    HTTP status that isn't 2xx (once a 429 or 503 has been waited on, as
    [caching.md § "The download cache"](../building/caching.md#the-download-cache)
    says), or a file that doesn't match the checksum.
  - **The step fails only when every URL has failed**, and its error lists
    each URL and why it failed.
  - **The download cache is looked in first**, by the checksum, so a file
    any of them put there is found by every later build, and no URL is
    tried.
  - **A mirror is downloaded as the main URL would be**: a registered
    `https` handler handles a mirror's `https://…` as it handles the main
    one ([paths.md § "`http` and `https`"](paths.md#http-and-https)), and a
    mirror needs no other allowing, as the checksum pins it.
  - **The plan lists the mirrors**, in order
    ([building/planning.md](../building/planning.md)). They're not in the
    step's layer key, as the checksum already is.
- **`--chmod=<mode>`** sets the mode of what's added, in octal (`755`,
  `0644`), as Docker's `ADD --chmod` does, written as text so a leading
  `0` is kept: of each file and folder, an
  unpacked archive's contents included. Without it, a file from the Mac, an
  input or a stage keeps its mode, an unpacked file the one its archive
  gives, and a download is `644`, so a downloaded program needs
  `--chmod=755` to run. Only the permission bits are taken: a mode above
  `0777` is an error when it's planned (`wrong-kind`).
- **`--unpack[=<path in archive>]`** unpacks the archive. Without it, a file
  is put at `<dest>` as it is: nothing is unpacked unless the step asks.
  The source must be a file, not a folder.
  - **On its own, it unpacks all of the archive** into the folder `<dest>`;
    **given a path, just that file or folder**, put at `<dest>`, a folder
    with everything beneath it.
  - **Each `--unpack` unpacks one level**: an archive inside the archive stays
    packed unless another `--unpack` follows, so unpacking several levels
    takes an `--unpack` for each.
  - **Each further `--unpack` unpacks what the one before it gave**, in order.
    So every `--unpack` except the last names one file, which the next unpacks
    (a bare one before another is an error when it's planned, `wrong-kind`):
    in the OpenTTD graphics example above, `opengfx-7.1.tar` is taken out of
    the download, then all of it is unpacked into `Resources/baseset/`.
  - **Each archive is unpacked by the newest unpacker that matches it**:
    one the `.wap` file or a module registered
    ([extensions/extension-points.md § "REGISTER UNPACKER"](../extensions/extension-points.md#register-unpacker)),
    and otherwise wrappa's own. wrappa's own recognise an archive from its
    contents, not its name, and are the formats macOS unpacks itself, with
    its own libarchive and `hdiutil`, so nothing needs installing:
    - zip, including a self-extracting one (an `.exe` with a zip inside), 7z,
      RAR and Microsoft Cabinet (`.cab`);
    - tar, plain or compressed with gzip, bzip2 or xz (`.tar.gz`, `.tgz`,
      `.tar.bz2`, `.tar.xz`), and cpio;
    - a single file compressed with gzip, bzip2 or xz (`.gz`, `.bz2`, `.xz`),
      which unpacks to that one file, named as the archive is without its
      `.gz`, `.bz2` or `.xz` (`readme.txt.gz` is `readme.txt`);
    - xar (`.xar`, and the archive inside a flat `.pkg`), and ISO 9660 disc
      images (`.iso`);
    - a disk image (`.dmg`), attached read-only and out of sight, copied
      from, and detached, whatever happens. One with several volumes gives
      its first; macOS's own hidden files at a volume's top (`.Trashes`,
      `.fseventsd`, `.Spotlight-V100`, `.DS_Store`) are left out. One that
      asks for a licence agreement to be accepted when it's attached is
      unpacked only with `--accept-license`, below.

    zstd (`.zst`, `.tar.zst`) isn't one: macOS's libarchive can unpack it only
    by running a `zstd` program, which macOS doesn't have, so it takes a
    registered unpacker. One nothing can
    unpack, or a path it doesn't hold, fails the step. macOS's libarchive
    unpacks tar with each compressor, 7z, zip and a self-extracting zip, xar,
    cpio, ISO 9660, and single gzip, bzip2 and xz files. It reads RAR and
    `.cab` too.
  - **An entry is never put outside `<dest>`**: an entry with an absolute
    path, or with `..` in its path, fails the step, naming the entry. A
    symlink is kept as it is, and one leading out of the app fails the
    build as any does ([cli.md § "Signing"](../cli.md#signing)).
- **`--accept-license`** accepts the licence agreement a disk image
  (`.dmg`) asks to be accepted when it's attached, as clicking Agree would,
  so it can be unpacked. Nobody is there to read an agreement during a
  build, so wrappa never accepts one unasked: without the option, an image
  that asks fails the step, its error naming the option. The `.wap` file's
  author, who chose the image, accepts it by writing the option. An image
  that asks for none is unpacked either way. Only with `--unpack`
  (`accept-license-without-unpack` when it's planned, as without it nothing
  is attached).
- **`--rebuild-on-contents-change=false`**, for a source in a store
  (`store://<store>/…`), keys the step on the store without what it holds,
  so the step isn't run again when only the store's contents change. What
  it adds is copied from the store, so a layer may then hold a stale copy:
  that's the author's to accept
  ([stores.md](stores.md), [building/layers.md](../building/layers.md)).
  With any other source it's an error (`rebuild-without-store`).
- **No layer is kept after it**: a download is in the download cache
  already, and the rest is a copy or an unpack, quick to do again
  ([The layer cache](../building/layers.md)).

</details>

<details>
<summary>How a folder is hashed: the folder checksum (NAR)</summary>

**The folder checksum** is Nix's NAR hash, borrowed rather than invented:
hashing a folder needs one fixed way to write it out as bytes, and NAR is a
published one
([Nix Archive (NAR) format](https://nix.dev/manual/nix/latest/protocols/nix-archive)).
`wrappa hash <path>` prints it ([cli.md § "wrappa hash"](../cli.md#wrappa-hash)),
as does `nix-hash --type sha256 <path>` where Nix is installed.

- **What it covers**: each file's name and contents and whether it's
  executable (a file in the folder: a file given as the source is hashed
  as its bytes alone), each symlink's target, and each folder's entries, empty
  folders included, sorted by name.
- **What it leaves out**: every other permission, owners, timestamps,
  extended attributes, resource forks and ACLs. A change to only those
  still matches.
- **Names are compared as bytes**, as they're stored: two names that
  differ only in Unicode normalisation are two names.
- **Why not another**: SWHID (ISO/IEC 18670) is Git's tree hash, SHA-1 in
  its published version and blind to empty folders; Go's `h1:` hash leaves
  out the executable bit and symlinks, which an app depends on.

</details>

<details>
<summary>Errors</summary>

| Check id | When |
| --- | --- |
| `download-needs-a-name` | A URL whose path ends in `/` is added to a `<dest>` that ends in `/` too. |
| `mirror-without-checksum` | `--mirror` is given without `--checksum`. |
| `mirror-not-a-download` | `--mirror` is given and the source isn't a download. |
| `accept-license-without-unpack` | `--accept-license` is given without `--unpack`. |
| `rebuild-without-store` | `--rebuild-on-contents-change=false` is given and the source isn't in a store. |
| `wrong-kind` | A `--chmod` mode is above `0777`, or a bare `--unpack` comes before another. |
| `unpack-not-a-file` | `--unpack` is given and the source is a folder. |
| `path-not-allowed` | A source outside the app the build may not read. |
| `request-not-allowed` | A URL no checksum pins and nothing allows. |

</details>

## APP

Says what the app is: its bundle id, its name, its icon and its
entitlements. It runs nothing: the build writes its values into the app's
`Info.plist` after the last step.

```wrapp
APP [--default-id=<id>] [--name=<name>] [--icon=<path>] [--icon-checksum=sha256:<hash>] [--entitlement=<key>]… [--executable=<path> [--store=<store>]…]
```

```wrapp
APP --name="Stay Awake" --default-id=com.example.stay-awake
APP --icon=Resources/scummvm.icns                # an icon already in the app
APP --icon=/Users/me/icons/putty.icns \
    --icon-checksum=sha256:7be0…                  # an icon copied in from the Mac

# Part of the wine module's WINE::INSTALL
APP --entitlement=com.apple.security.cs.allow-unsigned-executable-memory \
    --entitlement=com.apple.security.cs.allow-dyld-environment-variables

# A caller's own launcher, and the stores it finds by name
APP --executable=MacOS/my-launcher \
    --store=saves --store=wine::prefix-data --store=wine::temp --store=wine::gstreamer
```

| Option | Does |
| --- | --- |
| `--default-id=<id>` | The app's bundle id, when whoever runs the build gives none. |
| `--name=<name>` | The app's name. |
| `--icon=<path>` | The app's icon, an `.icns`. |
| `--icon-checksum=sha256:<hash>` | Pins the icon, as `ADD --checksum` pins a file. |
| `--entitlement=<key>` | Gives the app an entitlement, set to `true`. |
| `--executable=<path>` | A program in `MacOS/` that runs in place of wrappa's launcher. |
| `--store=<store>` | With `--executable`: a store that program can find by its name. |

**Good to know**

- **An app needs an id**: the caller's (`wrappa build --app-id`), or
  `--default-id`. With neither, the build fails.
- Each `APP` changes only what it gives, so several can build up one app.
  Entitlements add up; for every other value, the last one wins.
- An icon outside the app's `Resources/` is copied into it, as macOS looks
  for a bundle's icon only there.
- Without an icon, the app has wrappa's generic app icon.
- The icon's artwork needs a transparent margin around it, as on macOS's
  icon grid. macOS shows artwork that fills the whole image shrunk, on a
  grey rounded square.

<details>
<summary>Full rules: the icon, the id, entitlements, another executable, and Info.plist</summary>

- **`--icon=<path>`** is the app's icon, an `.icns`. The build sets it as the
  app's icon: `CFBundleIconFile` in `Info.plist`, its path from
  `Resources/` (`scummvm.icns`, `icons/scummvm.icns`). Its path is an
  [any path](../glossary.md#any-path): relative, in the app from its
  `Contents/`; absolute, the Mac's; a scheme's (`stage://…`); or an
  input's (`--icon=${input.icon}`).
  - **One in the app's `Resources/`**, or a folder in it, is used where it is.
  - **Any other is copied in** to `Resources/<its file name>`, replacing a
    file already there. One elsewhere in the app is copied, not moved. One
    outside the app is read only if it's allowed, as an `ADD`'s source is:
    an allowed path, inside an input's path, or pinned by `--icon-checksum`
    ([isolation.md](../isolation.md#paths-outside-the-app)). It's checked
    when planned, as a step's path is: one that isn't allowed fails the
    plan at the `APP`.
  - **Why `Resources/`**: it's a limit of macOS, not a choice. The
    system looks for a bundle's icon only in its `Resources/` folder
    ([Apple's Information Property List Key Reference, `CFBundleIconFile`](https://developer.apple.com/library/archive/documentation/General/Reference/InfoPlistKeyReference/Articles/CoreFoundationKeys.html)).
    An icon in a folder inside `Resources/` is shown, but one elsewhere in
    `Contents/`, or named by an absolute path, gives the generic icon.
  - **The `.icns` is used as it is.** macOS expects each of its images to
    hold the artwork in a square 824/1024 of the image's width, centred,
    with a transparent margin around it
    ([Apple's Human Interface Guidelines, App icons](https://developer.apple.com/design/human-interface-guidelines/app-icons)).
    Xcode's `actool` makes an `.icns` that way from an Icon Composer
    document. macOS shows artwork that fills the whole image as a legacy
    icon: shrunk, on a grey rounded square.
  - **The caller's icon wins** (`wrappa build --icon`), as its id does.
  - **Without either**, the app has wrappa's generic app icon, which ships
    with the launcher.
- **`--icon-checksum=sha256:<hash>`** pins the icon, the SHA-256 of its bytes,
  as `ADD --checksum` pins a file. An icon that doesn't match fails the
  build, naming it, with the code an `ADD --checksum` mismatch has
  (`step-failed`), and one outside the app that it pins needs no other
  allowing. It pins `APP`'s icon only, never the caller's.
- **`--name=<name>`** is the app's name.
- **`--default-id=<id>`** is the app's bundle id when whoever runs the build
  gives none.
  - **The caller's id always wins** (`wrappa build --app-id`).
  - **With neither, the build fails** rather than name an app by accident.
  - **`wrappa` isn't one**, in any case (`Wrappa` too), whether it's given
    by `--default-id` or by the caller, as it would share the folders wrappa
    keeps stores shared by key in ([stores.md § "Where each lives"](stores.md#where-each-lives)).
    It isn't a reverse-DNS bundle id anyway. An `APP` giving it fails `lint`
    and the plan at the `APP`; the caller giving it fails the plan, so a
    build fails before its first step.
- **`--entitlement=<key>`** gives the app an entitlement, set to `true`,
  as many as needed: what the hardened runtime otherwise refuses, such as
  Wine's need to write code into memory
  (`com.apple.security.cs.allow-unsigned-executable-memory`). Every
  executable the build signs is signed with them, the launcher included
  ([cli.md § "Signing"](../cli.md#signing)).
  - **They add up, rather than the last winning**: each `APP` adds to the
    set, through `FROM` and from the top level, so `wine::macfixes-11.23-build4` declares
    what Wine needs and a stage built from it adds its own. None is ever
    taken away.
  - **The plan lists the whole set**
    ([building/planning.md](../building/planning.md)), so what the app is
    allowed is seen before it's built.
- **`--executable=<path>`** makes a program in the app the app's executable
  (`CFBundleExecutable`) in place of wrappa's
  [launcher](../glossary.md#launcher), which is then not put in the app at
  all. It's for a [caller](../glossary.md#caller)'s own launcher that runs the app itself
  (`APP --executable=MacOS/my-launcher`), until wrappa's launch
  can do what it does
  ([app-runtime.md § "Another executable"](../app-runtime.md#another-executable)).
  - **It's a path in the app's `MacOS/`**, as macOS looks for a bundle's
    executable only there, once `.` and `..` are taken out
    (`MacOS/../Resources/x` isn't), and must be an executable file once the
    app is built, or the build fails.
  - **The app then holds nothing of wrappa's launcher**: no
    `MacOS/wrappa-launcher` and no launcher revision in its `Info.plist`,
    even when its tree was cloned from an app that had them (`FROM <path>`),
    so nothing reading the app takes it for one wrappa's launcher runs.
  - **A target that has one has no `LAUNCH`**: nothing would run it, so
    both together fail the plan, and `lint`.
  - **Without it, the app's executable is always wrappa's launcher**,
    written fresh by every build. A `CFBundleExecutable` already in the
    tree's `Info.plist` (one cloned from an app with `FROM <path>`) never
    counts, so an update never keeps an old launcher by accident.
- **`--store=<store>`**, as many as needed, names a
  [store](../glossary.md#store) the app's program can find by its name
  ([app-runtime.md § "Another executable"](../app-runtime.md#another-executable)).
  It takes a store, so it's a [handle](../glossary.md#handle) written bare.
  - **Only with `--executable`**, on the same `APP`: without it, `lint`
    fails. wrappa's launcher finds the stores its `LAUNCH` uses already.
  - **Each is a store declared where the target can see it**, a module's
    written through its namespace (`--store=wine::prefix-data`). One that
    isn't declared fails the plan.
  - **Never a session store**: `lint` fails it. An `APP --executable` app
    has no launch of wrappa's, so nothing makes or removes a session for
    its program, and the store's folder would have no path.
  - **The app records each one**, with the stores the build uses, in its
    `launch.json` ([building/planning.md § "Its schema"](../building/planning.md#its-schema)),
    and those are the only stores its program finds by name.
- **For each other value, the last `APP` a stage reaches wins** (`--icon` and
  `--icon-checksum` together, as one, and `--executable` and its `--store`s
  together, as one), inherited
  through `FROM`. So `APP --name=PuTTY --icon=a.icns` then `APP --icon=b.icns`
  keeps the name `PuTTY` and the icon `b.icns`. The top level reaches its
  [`FROM`](#from) stage's `APP`s where its `FROM` is, so its own `APP`s
  below it win, and those above it lose, which `lint` warns of.
- **It isn't a step**: the plan records it, so it changes no layer key, and
  the build writes its values into the app's `Info.plist`, copying the icon
  in first if it needs to, after the last step. It merges them in: an
  `Info.plist` the tree already has (one a step made with
  `EDIT Info.plist --create --plist=…`, or one cloned with `FROM <path>`)
  keeps its other keys, and only the keys `APP` and wrappa set are
  replaced (`CFBundleIdentifier`, `CFBundleName`, `CFBundleIconFile`,
  `CFBundleExecutable` and wrappa's own).
  - **The other keys a bundle needs are set only when missing**:
    `CFBundlePackageType` (`APPL`), `CFBundleInfoDictionaryVersion` and
    `LSMinimumSystemVersion`, which is raised to `15.0` when it's lower
    (compared as a version, so `10.13` is lower), as the launcher needs
    macOS 15.
  - **`CFBundleIconName` is removed whenever an icon is given** (by `APP`
    or the caller), as macOS would show the icon it names, the generic one,
    in place of `CFBundleIconFile`'s.
  - **The file keeps its format**: a binary `Info.plist` stays binary, and
    an XML one XML. One in the old OpenStep format, which can be read but
    not written, is written as XML.

</details>

<details>
<summary>Errors</summary>

| Check id | When |
| --- | --- |
| `no-app-id` | The app has no id: neither the caller's nor `--default-id`. |
| `reserved-app-id` | The app's id is `wrappa`, the caller's or `--default-id`. |
| `path-not-allowed` | An icon outside the app isn't allowed. |
| `app-store-needs-executable` | `--store` is given on an `APP` with no `--executable`. |
| `app-store-session` | `--store` names a session store. |
| `undeclared-name` | `--store` names no store declared above. |
| `launch-and-executable` | A target reaches a `LAUNCH` and has an `APP --executable`. |
| `no-launch` | A target reaches no `LAUNCH` and has no `APP --executable`. |
| `overridden-by-from` | A warning: a top-level `APP` value above `FROM` that the stage's `APP` replaces. |

</details>

## BREAK

Leaves the loop around it, [`FOR`](#for), [`REPEAT`](#repeat) or
[`WHILE`](#while), going on from the statement after the loop's end.

```wrapp
BREAK
```

```wrapp
LAUNCH
  WHILE true
    TRY
      RUN Resources/ScummVM.app/Contents/MacOS/scummvm --path=Resources/bass-cd-1.2 --auto-detect
      BREAK                        # it quit cleanly, so stop starting it again
    ELSE
      RUN sleep 1                  # it crashed: wait, then start it again
    END
  END
END
```

- **At launch only**, in any of the three: in a build, a loop always runs
  its whole list
  ([execution-model.md § "What may be computed when"](../execution-model.md#what-may-be-computed-when)).
- **In a [`TRY`](#try), it leaves the loop around the `TRY`**, not only the
  `TRY`.
- **Outside a loop it's an error**, as there's nothing for it to leave.

<details>
<summary>Errors</summary>

| Check id | When |
| --- | --- |
| `wrong-context` | `BREAK` is outside a loop. |

</details>

## CONST

A fixed value, read as `${const.<name>}` in a word, or `const.<name>` in an
expression. It can't be set, or declared again by a stage that already has
it ([Values](value-expressions.md),
[Inherited scope](blocks-and-scope.md#inherited-scope)).

```wrapp
CONST <name> [--kind=<kind>…] = <expression>
```

```wrapp
CONST games = "Resources/games"
CONST sizes = [640, 800, 1024]
CONST no-icon --kind=text = null        # null has no kind of its own
RUN mkdir -p ${const.games}
```

- **Its value is an expression after `=`**, a JSON value or one worked out
  from others ([syntax.md](syntax.md)). Its options come before the `=`.
- **With no `--kind`, it takes its value's kind; with one, the value must
  match it**, an error naming both otherwise. `null` has no kind of its own,
  so needs `--kind`, and so does an empty list, or one whose items differ in
  kind ([types.md](types.md#a-states-or-constants-kind)).
- **A [`FOR`](#for)'s name is read as a `CONST`** too, ending at the `FOR`'s
  `END`.

<details>
<summary>Errors</summary>

| Check id | When |
| --- | --- |
| `kind-needed` | Its value's kind can't be told (`null`, `[]`, mixed items) and there's no `--kind`. |
| `wrong-kind` | Its value isn't of its `--kind`. |
| `declared-twice` | The name is declared already where it's declared. |

</details>

## EDIT

Changes settings in a file: keys in an `.ini` file or a property list, or
what a module's editor edits, such as Windows' registry with the wine
module.

```wrapp
EDIT <file, folder or glob> --ini=<section>.<key>=<value>… [--keys-must-exist] [--create]
EDIT <file> --plist=<key>[:<type>]=<value>… [--create]
EDIT [<target>] --<editor option>=<value>… [--create]
```

```wrapp
EDIT Resources/dosbox.conf --ini=sdl.fullscreen=true --ini=cpu.cycles=max
EDIT Resources/scummvm.ini --ini=scummvm.language=en  # the [scummvm] section's language key
EDIT Resources/configs/ --ini=sdl.fullscreen=false    # every .ini directly in the folder
EDIT "C:\Iji\*.ini" --ini=Options.Fullscreen=0        # with the wine module, each match
EDIT Info.plist --plist=LSMinimumSystemVersion=15.0 --plist=NSHighResolutionCapable:bool=true
```

| Option | Does |
| --- | --- |
| `--ini=<section>.<key>=<value>` | Sets a key in an `.ini` file's section, adding the key or section if it's missing. |
| `--keys-must-exist` | With `--ini`: fails the step when a key isn't in the file already. |
| `--plist=<key>[:<type>]=<value>` | Sets a top-level key of a property list; `<type>` is `bool`, `int`, `real` or `string`. |
| `--create` | Makes the file if it isn't there. |

**Good to know**

- **What `EDIT` changes is decided by its options**, each an editor's
  ([extensions/extension-points.md § "REGISTER EDITOR"](../extensions/extension-points.md#register-editor)).
  `--ini` and `--plist` are wrappa's own; a module can register more, as
  the wine module does for Windows' registry
  (`EDIT --registry="HKCU\Software\…\DllOverrides\comdlg32=native,builtin"`).
- Everything the step doesn't change in an `.ini` file is kept as it was:
  comments, blank lines, order, line endings and encoding.
- A property list is rewritten, so an XML file's comments and layout
  aren't kept.
- In a `LAUNCH` block, it edits only files in the launch's stores, as the
  app is never written to once built.

<details>
<summary>Full rules: editors, targets, <code>--ini</code>, <code>--plist</code>, <code>--create</code> and launches</summary>

- **An `EDIT` uses one editor**: options of two (`--ini` and `--plist`) are
  an error, as is an option no editor in the stage takes.
- **Its target is a file or a folder**, as its editor takes (or a glob,
  for `--ini`), and a path in the app as everywhere. It may be left out when the editor has a default
  target, which the plan shows; otherwise it's required. `--ini` and
  `--plist` have none.
- **`--create`** is `EDIT`'s own, given to every editor.

- **`--ini=<section>.<key>=<value>`** changes each setting of an `.ini` in
  its section, or adds it at the section's end, adding the section at the
  file's end if it has none. How the file is read, and how an untidy one is
  edited, is below ("The `.ini` dialect").
  - **Its target is a file, a folder or a glob**:
    - **A file** is edited as it is, whatever its name.
    - **A folder** means every `*.ini` directly in it, not in its
      subfolders, the extension matched ignoring case (`.INI`), and a name
      starting with `.` (an AppleDouble `._dosbox.ini`) left out, as a glob
      leaves it.
    - **A glob** uses `*` and `?` in the last part of the path only
      (`Resources/configs/*.conf`, `"C:\Iji\*.ini"`), as a `wine::link` mount's
      target does ([modules/wine.md § "Links"](../modules/wine.md#links)).
      Each matches as a shell's does: `*` any run of characters, `?` any
      one, case as written, a name starting with `.` only by a pattern
      starting with `.`; and only files match.
    - **No file matched** fails the step, naming the pattern, or the
      folder for a folder with no `*.ini` in it.
    - **Each file is edited as one file would be**, by the rules below.
      `--keys-must-exist` applies to each.
  - **It's split at the first `.` and the first `=` after it**: the section
    is what's before the `.`, the key what's between, and the value the
    rest, `=`s and `.`s included. So a section's name can't hold a `.`, and a
    key's can't hold a `=`. An empty section (`--ini=.language=en`) is the
    keys above the first section.
  - **`--keys-must-exist`**: each setting must already be in the file, or the
    step fails naming those that aren't. It's `--ini`'s alone: with
    `--plist` it's an error.
- **`--plist=<key>[:<type>]=<value>`** sets each top-level key of a
  property list, split at the first `=`, and the key at its last `:` when
  a type follows it: `bool`, `int`, `real` or `string`.
  - **A key that's already in the file keeps its type**: a boolean takes
    `true` or `false`, an integer or real a number, and a string any text;
    one that doesn't parse as its type fails the step, and so does a
    `:<type>` that isn't the key's. One of another type (an array, a
    dictionary, a date, data) can't be set.
  - **A number is read strictly**: an integer key or `:int` takes a whole
    number only (`1.0` fails the step), and a real key or `:real` takes an
    integer too (`1` is `1.0`).
  - **The file's top level must be a dictionary**: one whose top level is
    anything else fails the step.
  - **A new key is set as its `:<type>` says**:
    `--plist=NSHighResolutionCapable:bool=true` writes `<true/>`. Without
    one, it's a string.
  - **The file keeps its format**: an XML property list stays XML, a binary
    one binary. It's rewritten, not edited line by line: an XML file's
    comments, layout and order of keys aren't kept.
  - **A real that can't be stored fails the step**: one too large or too
    small for a double (`1e400`, `1e-400`).

  > **Not yet supported:** setting a nested key, or a value of a type other
  > than these four.
- **`--create`** makes the file if it isn't there, and any folders above
  it in the app: an empty `.ini`, or an XML property list holding an empty
  dictionary. Without it, the file must exist. It takes a file only: with
  an `--ini` folder or glob there's no one file to make, so it's an error,
  found when the build is planned for a glob, which the statement shows, and
  failing the step for a folder, which only the tree does.
- **A read-only file is edited all the same**, made writable for the
  write and its mode put back, as a `RUN` as root could edit it.
- **In a `LAUNCH` block, it edits a file in one of the launch's stores**,
  as the app is never written to once built
  ([The block form](#the-block-form)):

  ```wrapp
  STORE settings --key=com.example.dosbox.settings
  LAUNCH
    RUN [ -e "${store.settings}/dosbox.conf" ] || cp Resources/dosbox.conf "${store.settings}/dosbox.conf"
    EDIT ${store.settings}/dosbox.conf --ini=sdl.fullscreen=true
    RUN "Resources/DOSBox Staging.app/Contents/MacOS/dosbox" --conf "${store.settings}/dosbox.conf"
  END
  ```

  - **A target known when planned fails the plan**: a path in the app
    (`launch-writes-app`), or an absolute path on the Mac
    (`launch-edit-outside-stores`), as neither can be in a store, whose
    folder is known only when the app is opened.
  - **A target known when reached** (`${store.settings}/dosbox.conf`,
    `store://settings/dosbox.conf`) must be inside the folder (`contents/`) of
    one of the launch's stores when it's reached, a folder's or a glob's
    matches included, or the step fails, naming it. That's so of one in the
    app, known only when reached (`Resources/${platform.arch}.ini`), too: it
    fails the step, never the plan. Its failure isn't a command's, so a
    `TRY`'s `ELSE` reads `${error.exit-code}` as `null`, and outside one the
    launcher exits 1.
  - **`store://<store>/…` makes its store the launch's**, as
    `${store.<name>}` does, and a `..` in it that leaves the store's
    folder fails the plan when known then (`launch-edit-outside-stores`),
    or the step when reached
    ([paths.md § "`store://`"](paths.md#store)).
  - **The file is replaced whole**, here and in a build: the new contents
    are written beside it and renamed over it, so a program reading it
    never sees half an edit, keeping its mode. A file with other hard links
    is written in place, so each link still sees it.
  - **An editor's default target** (a module's, when the `EDIT` names
    none) is the editor's to place, as its module says.

</details>

<details>
<summary>The <code>.ini</code> dialect: sections, encodings and untidy files</summary>

- **The dialect is the common one**: a section is a line starting
  (after any spaces) with `[` and holding a `]`. Its name is what's between
  them, ending at the first `]`, and anything after it is ignored
  (`[Video] ; display` is `Video`). A setting is a line `<key>=<value>`,
  with spaces around the `=` and at either end ignored. A line starting with
  `;` or `#` is a comment. Sections and keys
  are matched ignoring case, as Windows reads an `.ini`, so
  `--ini=video.width=1280` changes `Width` in `[Video]`; a setting it adds
  is written as the option gives it. Everything the step doesn't change
  is kept as it was, comments, blank lines and order included; a setting it
  changes keeps its line, written `<key>=<value>`, the key as the file
  had it and the line's indent kept. A setting holding a line break (as
  a `${…}` can give it) fails the step.
- **The file keeps its form**: its line endings and its encoding. Its line
  endings are `\r\n`, `\n` or `\r` (as an old Mac file has), each line
  keeping its own, and the file's first line ending deciding for the lines
  it adds. Its encoding is UTF-8, or UTF-16 with a byte-order mark, little-
  or big-endian, its mark kept (a UTF-8 byte-order mark is kept too). Lines
  it adds follow them, a file whose
  last line has no line ending getting one before them. A new file
  (`--create`) is UTF-8 with `\n`.
- **Text it can't edit fails the step**: a file with a UTF-32 byte-order
  mark, a UTF-16 one of an odd number of bytes, or one holding NUL bytes
  with no UTF-16 mark ("isn't text wrappa can edit: UTF-16 without a
  byte-order mark?").
- **A file in another encoding is edited byte for byte**: one with no
  UTF-16 byte-order mark that isn't valid UTF-8 (Windows-1252, and so
  on). It's read and written as bytes, and its line endings are kept as
  any file's are, as is a UTF-8 byte-order mark it starts with.
  - **Sections and keys are matched ignoring ASCII case** only, as
    nothing says what its other bytes mean.
  - **A value that isn't ASCII fails the step** for such a file, as the
    bytes to write it in can't be known.
- **A file need not be tidy**:
  - **A section or key that appears more than once** has every match
    changed.
  - **A setting that's missing** is added at the end of the last section
    that matches, after its last setting (before any blank lines and
    comments that end the section), or straight after its `[<name>]` line
    when it has none. Above every section (`--ini=.<key>=<value>`), it's
    added after the last setting there in the same way. With no setting
    there, it's added after the other lines there (comments and the like),
    before any blank lines ending them. A section
    added at the file's end has no blank line before it.
  - **A line with no `=` in a section** is kept as it is, and never
    matches a key.
  - **Quotes are part of a value**: `Name="PuTTY"` has the value
    `"PuTTY"`, quotes included, and a value given is written as it is.

</details>

<details>
<summary>Errors</summary>

| Check id | When |
| --- | --- |
| `two-editors` | Options of two editors are given (`--ini` and `--plist`). |
| `unknown-option` | An option no editor in the stage takes. |
| `create-with-glob` | `--create` is given with an `--ini` glob, so there's no one file to make. |
| `launch-writes-app` | In a launch, the target is a path in the app. |
| `launch-edit-outside-stores` | In a launch, the target is an absolute path on the Mac, or a `store://` path whose `..` leaves its store. |

</details>

## FOR

Runs its body once for each item of `<list>`, in order, with the item read
as `${const.<name>}`.

```wrapp
FOR <name> IN <list>
  …
END
```

```wrapp
FOR patch IN input.patches
  ADD patches/${const.patch}.diff Resources/game/patches/   # one ADD per patch given
END
```

- **`<list>` is an expression**, written bare, as a condition is
  ([syntax.md](syntax.md)).
- **It may be written anywhere**, over a list known where it's reached:
  known when planned, in a build, so the plan holds each pass; known when
  reached, at launch
  ([execution-model.md § "What may be computed when"](../execution-model.md#what-may-be-computed-when)).
- **Its name is read as `${const.<name>}`, ending at its `END`.** A name an
  outer `CONST` already has is an error.
- **Its body may not declare anything** (`CONST`, `STATE`, `SIGNAL`, …), an
  error, as a declaration there would be made again on each pass. It may
  [`SET`](#set) a state, which changes one rather than declaring it.
- **At launch, [`BREAK`](#break) leaves it** before its list's end.

<details>
<summary>Errors</summary>

| Check id | When |
| --- | --- |
| `wrong-kind` | `<list>` isn't a list. |
| `declared-twice` | Its name is one an outer `CONST` already has. |
| `wrong-context` | Its body declares something. |

</details>

## FROM

Builds the top level on a stage, or on a folder on the Mac, in place of an
empty tree. The top level is one stage, so it's written once, above the
top level's first step. A stage of its own gives its base with
[`STAGE … FROM`](#stage).

```wrapp
FROM <stage or path>
```

```wrapp
STAGE scummvm
  ADD --checksum=sha256:5614… --unpack=ScummVM.app \
      https://downloads.scummvm.org/frs/scummvm/2026.4.0/scummvm-2026.4.0-macosx.dmg \
      Resources/ScummVM.app
END

FROM scummvm                               # the default build is scummvm, and what follows
ADD --checksum=sha256:5320… --unpack \
    "https://downloads.scummvm.org/frs/extras/Beneath%20a%20Steel%20Sky/bass-cd-1.2.zip" \
    Resources/
LAUNCH Resources/ScummVM.app/Contents/MacOS/scummvm --path=Resources/bass-cd-1.2 --auto-detect
```

```wrapp
USE wine

FROM wine::macfixes-11.23-build4           # the app starts with Wine in it
WINE::PREFIX --create
ADD --checksum=sha256:16cb… \
    https://the.earth.li/~sgtatham/putty/0.83/w64/putty.exe "C:\Program Files\PuTTY\putty.exe"
LAUNCH
  RUN wine 'C:\Program Files\PuTTY\putty.exe'
END
```

**Good to know**

- **It shapes only the default build.** With a `--target`, it's skipped,
  as the top level's steps are, and no stage starts from it.
- Statements above it, such as `USE`, `CONST` and `APP`, can't read what
  the stage declares. Steps can't be above it.
- A top level of `FROM` and no step builds that stage as the default
  build: `FROM bass` alone builds what `--target bass` would.
- A `FROM` with a `/` in it is a folder on the Mac; any other is a stage's
  name, as for `STAGE … FROM`.

> **Familiar with Docker?** It's a Dockerfile's last `FROM`: the stage the
> image is built from. The stages before it are `STAGE` blocks, and wrappa
> builds a file's top level by default, never a stage it guesses.

<details>
<summary>Full rules: where it's written, what it passes on, with a target, and records</summary>

- **It's the top level's own, outside every block**: in a stage, a block
  or any other context it's an error, as a stage names its base in its
  `STAGE` line, and what the tree starts from never depends on a value.
  Written twice, it's an error, as the top level is one stage.
- **It's written above the first step.** A step here is what `wrappa fmt`
  counts as one ([cli.md § "The style"](../cli.md#the-style)): `ADD`,
  `RUN`, `EDIT`, `START`, `STOP`, `WAIT`, `MOUNT`, `UNMOUNT`, a use of a
  custom, module or code instruction, which may change the tree, and an
  `IF`, `FOR` or `LAYER-HINT` holding any of them. `ON BUILD END`, whose
  body holds steps, counts too. `USE`, declarations, `SET`, `APP`,
  `LAUNCH`, `REGISTER`, `TRIGGER`, an `IF` holding no step and any other
  `ON` may come before it.
- **`<stage or path>` is what `STAGE … FROM` takes**, by the same rules
  ([STAGE](#stage)): a stage of the file or a module's
  (`FROM wine::macfixes-11.23-build4`), or a folder on the Mac, which must
  be allowed. A value may give a path, never a stage's name.
- **The stage runs where `FROM` is reached**, in the default build, and
  sees the top level as it stands there, as a stage a top-level step needs
  does at that step. A stage reading a top-level declaration below `FROM`
  is an error, whether or not a target is given
  ([blocks-and-scope.md § "The top level"](blocks-and-scope.md#the-top-level)).
- **It passes on what `STAGE … FROM` does**: the stage's tree, what it
  declares and registers, its records (`APP`, `LAUNCH`) and its
  `ON BUILD END` blocks ([Inherited scope](blocks-and-scope.md#inherited-scope)).
  A state is one [handle](../glossary.md#handle) along the run order, so a
  top-level step below `FROM` reads a state as the stage's last `SET` left
  it. A path passes on its folder's files only.
- **It passes them on to the top level alone.** Another stage starts from
  the top level's own declarations, never from what `FROM` passes on, so
  it sees the same names with a target or without one.
- **Records combine in the run order**: the stage's `APP`s and `LAUNCH`
  are reached at `FROM`. A top-level `APP` value or `LAUNCH` below it wins
  over the stage's. One above it loses to the stage's, which `lint` warns
  of, as the top of a file is where an `APP` usually goes
  ([APP](#app), [LAUNCH](#launch)).
- **With a `--target`, it's skipped**, as a step is: the stage isn't
  built for it, and nothing the top level passes on to the stages comes
  from it. So a top-level statement that takes effect with a target may
  not use a name that only `FROM` gives, whether or not a target is
  given, as the same `.wap` file can be built either way: it reads no such
  value, and names no such signal, store or lock. Such a statement
  is a declaration, `SET`, an `IF`'s condition, a `FOR`'s list, `APP`,
  `LAUNCH` wherever it's written, `ON`, `TRIGGER`, a `USE`'s params, or a
  body whose steps run with a target: `ON BUILD END`'s (the target's end
  steps) and a `REGISTER` block's (run wherever its handler is used). A
  step may use one.
- **A use of an instruction only the stage registers** is read with the
  stage's [signature](../glossary.md#signature), known when planned, and
  with a target skipped whole, as a step is.
- **A module's top level may have one**: it shapes the module's own
  default build, and is skipped where the module is used, as its steps
  are, which `lint` warns of ([modules/overview.md](../modules/overview.md)).
- **A file whose top level has a `FROM` has something to build**, steps or
  none: its default build is that stage and what the top level adds.

</details>

<details>
<summary>Errors</summary>

| Check id | When |
| --- | --- |
| `wrong-context` | A `FROM` in a stage, a block or any context but the top level. |
| `from-twice` | The top level has a second `FROM`. |
| `from-below-step` | A `FROM` below the top level's first step. |
| `read-only-through-from` | A top-level statement that takes effect with a target uses a name only `FROM` gives. |
| `overridden-by-from` | A warning: a top-level `APP` value or `LAUNCH` above `FROM` that the stage's replaces. |
| `module-top-level-step` | A warning: a `FROM` in a module's top level, skipped where the module is used. |
| `path-not-allowed` | `FROM` a folder the build may not read. |

</details>

## IF

Runs a branch only when its condition holds: in a build, steps for some
builds only; in a launch, decided when the app reaches it.

```wrapp
IF <condition>
  …
ELSE IF <condition>
  …
ELSE
  …
END
```

```wrapp
IF platform.arch == "arm64"
  ADD --checksum=sha256:9a1f… --unpack https://example.com/wine-arm64.tar.xz SharedSupport/
END
IF input.patches HAS "taffy-sort"
  RUN ./apply-patch.sh taffy-sort
END
IF param.pack
  RUN ./pack.sh
END
```

- **A condition is an expression, written bare**, with no `${…}` around it,
  that's `true` or `false`. It compares with `==` and `!=` (`=` only
  assigns), and combines with `AND`, `OR` and `NOT`; `IN` asks whether an
  item is in a list or a key in an object, `HAS` whether text holds text
  or a list an item. Operators are case-insensitive,
  upper case by convention. Comparison is by value, so `"0" == 0` is false
  ([syntax.md](syntax.md), [types.md](types.md)). This is the only grammar
  for a condition: [`ON CONDITION`](#on)'s, `--when=`'s, `WHILE`'s and
  `UNTIL`'s are written the same way.
- **It's decided when its values are known**: when planning in a stage, so a
  branch not taken is dropped from the plan; when the app reaches it in a
  `LAUNCH` block ([The block form](#the-block-form))
  ([execution-model.md § "When a value is known"](../execution-model.md#when-a-value-is-known)).
- **It makes no scope**: what's declared in a branch belongs to the stage,
  or top level, around it ([Plain blocks](blocks-and-scope.md#plain-blocks)).
- **As the last statement of a custom instruction's body**, each branch ends with
  a [`RETURN`](#return).

<details>
<summary>Errors</summary>

| Check id | When |
| --- | --- |
| `wrong-kind` | A condition isn't `true` or `false`. |
| `bad-expression` | A condition doesn't parse, such as `=` where `==` was meant. |
| `declared-in-branch-not-taken` | A value is read that's declared only in a branch the build doesn't take. |

</details>

## INPUT

Declares an input, a value from outside read as `${input.<name>}` below it
([Inputs](input.md)). It has inherited scope. A custom instruction's
parameters are `PARAM`s, not inputs ([PARAM](#param)).

```wrapp
INPUT <name> [--kind=<kind>…] [--default=<value>]
```

```wrapp
INPUT installer --kind=host-relative-path    # wrappa build … --input installer=~/Downloads/putty.msi
INPUT fullscreen --kind=bool --default=false
ADD ${input.installer} Resources/installer.msi
```

- **`--kind`** says what its value is, in the schema language, `text` by
  default ([types.md](types.md)). Only an input whose kind names somewhere
  (`host-relative-path`, `url`) allows the build to reach what it names
  ([input.md § "Its value"](input.md#its-value)).
- **`--default=<value>`** is its value when nothing gives it one.

<details>
<summary>Errors</summary>

| Check id | When |
| --- | --- |
| `missing-input` | The target reads it, and neither `--input` nor `--default` gives it a value. |
| `undeclared-input` | An `--input` names no `INPUT` the file declares. |
| `input-in-module` | An `INPUT` in a module, which is given params instead. |
| `wrong-kind` | The value given isn't of its `--kind`. |

</details>

## LAUNCH

Says what the app does when someone opens it: start one program, or, as a
block, run steps.

```wrapp
LAUNCH <program> [<argument>…]
```

```wrapp
LAUNCH
  <steps>
END
```

```wrapp
LAUNCH MacOS/stay-awake.sh                       # a program in the app
LAUNCH Resources/ScummVM.app/Contents/MacOS/scummvm --path=Resources/games/bass --auto-detect
LAUNCH /usr/bin/open -e Resources/readme.txt     # a program of the Mac's

STORE saves
LAUNCH                                           # the block form: steps, with a store
  RUN Resources/ScummVM.app/Contents/MacOS/scummvm --path=Resources/bass-cd-1.2 \
      --savepath=${store.saves} --auto-detect
END
```

**Good to know**

- **The program is a path in the app** (`MacOS/…`, `Resources/…`) or an
  absolute path on the Mac, and it starts in the app's `Contents/`.
- A launch never writes to the app, which is signed when it's built.
  A program keeps its data in a [store](stores.md), whose folder a
  `LAUNCH` block's `RUN` passes it as `${store.<name>}`.
- The last `LAUNCH` a stage reaches wins, and a target must reach one, or
  have an `APP --executable` instead.
- A `LAUNCH <program>` takes no stores, and sets environment only through
  `/usr/bin/env`. A program that needs a store's folder is started by the
  block form.

> **Familiar with Docker?** It does the job of `CMD` and `ENTRYPOINT`: what
> runs when the app is opened. As Docker
> keeps `CMD` in the Dockerfile, how the app starts its program is decided
> by the build, as it depends on where the build put the program.

<details>
<summary>Full rules: arguments, the program, stores, which one wins, and launch.json</summary>

- **Its arguments are text**, as a program's are: a word with no `${…}` is
  its text (`3` is the text `3`). A value read alone that's a number or a
  boolean is written as JSON writes it, a list is one argument for each
  item, and an object is an error.
- **What it reads is known when planned**, except for `${platform.…}` in an
  argument, worked out on the Mac the app is opened on. A state, in its
  program or its arguments, is read at its value at the build's end. Its
  program's path reading anything known only when reached
  (`LAUNCH Resources/${platform.arch}/dosbox`) fails the plan
  (`known-when-reached`), as a launch that works its program out is a block
  ([states-and-signals.md § "Known when planning"](states-and-signals.md#known-when-planning)).
  So does an argument reading anything known only when reached except
  `${platform.…}`, `${store.…}` among them, as it takes no stores (below).
- **The program is a path in the app** (`LAUNCH MacOS/tool`), **or an
  absolute path, a program of the [host](../glossary.md#host)'s**
  (`LAUNCH /usr/bin/env WINEPREFIX=… MacOS/tool`), started by the app's
  launcher itself ([app-runtime.md](../app-runtime.md#launching)). One
  outside the app is checked for when the app is opened, not built, as the
  Mac that opens an app may not be the one that built it. Everything after
  it is its arguments. It starts
  in the app's `Contents/`, as a `LAUNCH` block's `RUN` does. It takes no
  environment and no stores of its own, except through `/usr/bin/env` as above,
  which sets variables before starting the program. A program that needs a
  store's folder, or that writes to the folder it starts in, is started by a
  `LAUNCH` block's `RUN`. That `RUN` sets its environment as any shell
  command can, passes it a store's folder, or starts it there
  ([The block form](#the-block-form)):

  ```wrapp
  STORE data
  LAUNCH
    RUN cd ${store.data} && exec "$$OLDPWD/Resources/game/start.sh"   # writes ./saves/ in the store
  END
  ```

- **A launch changes nothing in the app.** The app is signed when it's
  built, so wrappa's own mounts, which place something in the app, aren't
  taken in a launch; a module's [mount type](../glossary.md#mount-type)
  usable at launch is, as its target is outside the app (in a disk image
  the launch attached). A program reaches a store through its folder's
  path, `${store.<name>}`, given to it by a `LAUNCH` block's `RUN`
  ([Stores](stores.md#at-launch)).
- **The last `LAUNCH` a stage reaches wins**, counting what it inherits
  through `FROM`, after `IF`s are decided; a stage with none has its
  parent's. The top level reaches its [`FROM`](#from) stage's `LAUNCH`
  where its `FROM` is, so one above it that the stage's replaces is a
  warning. Each one reached is checked at its statement, those a later one
  replaces too. The target must reach one, or have an
  `APP --executable` instead ([APP](#app)), which planning checks,
  and a build fails when a program in the app it runs isn't there once
  it's built (`program-missing`,
  [swift-api.md § "Failing"](../swift-api.md#failing)).
- **It isn't a step**: the plan records it, so it changes no layer key, and
  the build writes it into the app, as `Resources/wrappa/launch.json`, which
  the launcher reads ([building/planning.md § "Its schema"](../building/planning.md#its-schema),
  [app-runtime.md](../app-runtime.md)). A launch records its format, so the
  app can tell one recorded before an option it reads. A launch the
  launcher can't read, or of a format's major it doesn't know, fails, shown
  in the error window and the log, and the launcher exits with 1
  ([app-runtime.md § "Before the first step"](../app-runtime.md#before-the-first-step)).

</details>

### The block form

Written as a block, `LAUNCH` runs steps when the app is opened, in place of
one program:

```wrapp
STORE settings

LAUNCH
  RUN [ -e "${store.settings}/dosbox.conf" ] || cp Resources/dosbox.conf "${store.settings}/dosbox.conf"
  RUN "Resources/DOSBox Staging.app/Contents/MacOS/dosbox" --conf "${store.settings}/dosbox.conf"
END
```

The first `RUN` starts the person's settings from the default the build put
in the app, the first time only.

**Good to know**

- **It takes only what can run when the app is opened**: steps such as
  `RUN`, `START`, `STOP`, `WAIT` and `EDIT` of a file in a store, `IF`,
  `TRY` and loops, its own `CONST`, `STATE` and `SIGNAL`, and mounts and
  code instructions usable at launch. `ADD`, `APP`, `STORE`, `LOCK`,
  `INPUT` and `USE` aren't taken.
- Its steps run in order, and a step that fails fails the launch, unless
  it's in a [`TRY`](#try).
- A `RUN` in it ends when its command and everything the command started
  have ended.
- It's planned when the app is built, and runs unsandboxed, as the person
  who opened the app.

<details>
<summary>Full rules: the launch context, planning, the build's end, steps, mounts and quitting</summary>

- **Its body is the launch context**, the instructions whose signatures take
  it: `RUN`, `START`, `STOP` and `WAIT`, `EDIT` (of a file in a store,
  `${store.<name>}/…`, as the app isn't written to: [EDIT](#edit)), and code
  instructions that can be used in a launch
  ([extensions/executable-handlers.md § "Where it can be used"](../extensions/executable-handlers.md#where-it-can-be-used)).
  It also takes `SET`, `ON`, `TRIGGER`, `TRY`, the loops (`FOR`, `REPEAT`,
  `WHILE` and `BREAK`), the declarations `CONST`, `STATE` and `SIGNAL`, `MOUNT`,
  `UNMOUNT` and `RUN --mount` of a mount type usable at launch, and `IF`s
  and custom instructions made only of these.
  - **The rest aren't taken there**: `ADD`, every record (`APP`, `LAUNCH`), the
    other declarations (`STORE`, `LOCK`, `INPUT`, …), a mount of wrappa's
    own types, `USE`, `STAGE` and `LAYER-HINT`. What a launch may reach,
    and what the app is, are decided when it's built.
  - **One reached any way fails the plan**: written in the block, in a custom
    instruction's block it uses, or among a code instruction's steps or
    calls in it, however deep. The error names the instruction and the
    chain that reached it (`LAUNCH` › `SETUP` › `ADD`).
  - **A code instruction whose signature takes only the launch context** can
    only be used here: anywhere else, it fails the plan the same way.
- **It's planned when the app is built**, as a build's steps are: what's
  known when planned worked out, custom instructions' blocks expanded, and
  each step checked. The
  build records it, planned, so the app runs it without reading the
  `.wap` file
  ([building/planning.md § "The plan as JSON"](../building/planning.md#the-plan-as-json)).
  What's known only when reached (a `${state.…}`, `${signal.…}`,
  `${process.…}`, `${store.…}`, `${platform.…}` or `${error.…}`, an `IF`, a
  loop) is left for the app
  ([execution-model.md § "When a value is known"](../execution-model.md#when-a-value-is-known)).
  A `${platform.…}` is the Mac the app is opened on, which may not be the
  one that built it, so `IF platform.arch == "arm64"` in a launch picks the
  program for the Mac it runs on.
- **It runs after the whole build, so it starts from the build's end**, as if
  it were written there: with everything the target has at its end, each
  state at its value there, not at the `LAUNCH` statement. What it declares is the
  launch's own, read below it in the launch; the build never sees it. A
  process the build started can't be named in it: it was stopped by its
  stage's end
  ([processes-and-mounts.md](processes-and-mounts.md#what-ends-them)).

  ```wrapp
  STATE mode = "a"
  STAGE base
    LAUNCH
      RUN echo ${state.mode}   # "b" when the target is game: the launch starts from game's end
    END
  END
  STAGE game FROM base
    SET mode = "b"
  END
  ```

- **Its steps run in order**, each when the one before it ends. A step that
  fails fails the launch, as a program that fails does
  ([app-runtime.md § "Launching"](../app-runtime.md#launching)), unless it's
  in a [`TRY`](#try). A process
  it `START`s runs beside the steps after it, until its `STOP` or the
  launch's end ([processes-and-mounts.md § "In a `LAUNCH` block"](processes-and-mounts.md#in-a-launch-block)).
- **The launch is all of them**: quitting the
  app ends the step running and every started process, and the launch ends
  when its last step does
  ([app-runtime.md § "Launching"](../app-runtime.md#launching)).
- **Its `ON`s react as the app runs**, their bodies beside its steps
  ([states-and-signals.md § "Where `ON` can be written"](states-and-signals.md#where-on-can-be-written)),
  but don't keep it running: when the launch ends by itself, an `ON` body that's
  running finishes, and the triggers still waiting are dropped. A quit
  gives a body's running step ten seconds to finish
  ([app-runtime.md § "Quitting"](../app-runtime.md#quitting)).
- **A `RUN` in it starts in the app's `Contents/`**, so its paths mean what
  they do when the app is built, and runs with the launcher's environment, as
  the program does, plus `WRAPPA_LAUNCH`
  ([app-runtime.md § "The launch's processes"](../app-runtime.md#the-launchs-processes)).
  It ends when its command and everything the command started have ended:
  what's left when the command exits isn't stopped after ten seconds, as in
  a build, but waited for
  ([processes-and-mounts.md § "In a `LAUNCH` block"](processes-and-mounts.md#in-a-launch-block)). It must not write to the app, which is never written to
  once built: a step writes to a store, through its folder,
  `${store.<name>}`.
- **A mount in it is of a module's mount type usable at launch**, by a
  `RUN`'s `--mount` or a `MOUNT`, lasting until its step ends, its
  `UNMOUNT`, or the launch's end. Its target is outside the app, so it
  changes nothing signed, and it may name a kept store
  (`source=store://saves`). wrappa's own types (`store`, `bind`, `fetch`)
  fail the plan there: each places something in the app, and a `bind` or
  `fetch` mount reads what only the Mac that builds has
  ([extensions/extension-points.md § "REGISTER MOUNT-TYPE"](../extensions/extension-points.md#register-mount-type)).
- **It's a launch like any other**: the last `LAUNCH` a stage reaches wins,
  so a `LAUNCH <program>` after it replaces its steps, and it replaces a
  program before it. A `RUN` in it sets its own environment ([RUN](#run)).
- **It isn't a step of the build**, and keeps no layer.

- **It's unsandboxed**, in wrappa's first version: its steps run as the
  person, as the program does
  ([isolation.md § "At launch"](../isolation.md#at-launch)).

</details>

<details>
<summary>Errors</summary>

| Check id | When |
| --- | --- |
| `no-launch` | A target reaches no `LAUNCH` and has no `APP --executable`. |
| `launch-and-executable` | A target reaches a `LAUNCH` and has an `APP --executable`. |
| `known-when-reached` | A `LAUNCH <program>`'s program, or an argument, reads a value known only when reached (except `${platform.…}` in an argument). |
| `wrong-context` | A `LAUNCH` block reaches an instruction the launch context doesn't take. |
| `mount-type-not-at-launch` | A launch mounts one of wrappa's own types (`store`, `bind`, `fetch`). |
| `launch-writes-app` | A launch edits a path in the app. |
| `overridden-by-from` | A warning: a top-level `LAUNCH` above `FROM` that the stage's `LAUNCH` replaces. |

</details>

## LAYER-HINT

Where a layer is worth keeping: once, after its last step, and none inside it.
It's a hint: where layers are kept is wrappa's to decide, and changes
nothing a build makes, only what a later build can restore
([The layer cache](../building/layers.md)). It's for steps written apart
that are better cached together, such as one that removes what an earlier
one made, so the file is never in a layer, as a Dockerfile would chain them
with `&&` in one `RUN`.

```wrapp
LAYER-HINT
  <steps>
END
```

```wrapp
LAYER-HINT
  ADD --checksum=sha256:9a1f… --unpack https://example.com/sdk.tar.xz Resources/sdk/
  RUN Resources/sdk/install.sh Resources/engine
  RUN rm -rf Resources/sdk            # the SDK is never kept in a layer
END
```

> **Familiar with Docker?** Where a Dockerfile chains commands with `&&` in
> one `RUN` to keep a file out of every layer, a `.wap` file writes them as
> separate steps in a `LAYER-HINT`.

## LOCK

A lock that every store naming it with `--exclusive=<name>` shares, so they're
used one user at a time together. It's shared as a store is, and named by a
[store key](../glossary.md#store-key) as a store is: `--key` defaults to its
name when it's shared by `app-bundle-id`, and is required when it's shared
by `key`. Every `LOCK` and store with the same key and sharing is one lock,
so a store's own lock (`--exclusive` on its own) and a `LOCK` with the
store's key are the same lock
([stores.md § "How a lock is held"](stores.md#how-a-lock-is-held)). A
store shared by `key` can't name one shared by `app-bundle-id`: it fails
the plan, and `lint`, as every app's declaration shares the store's one
link to its lock.

```wrapp
LOCK <name> [--shared-by=app-bundle-id|key] [--key=<key>]
```

```wrapp
LOCK prefix                                 # one user at a time, for both stores
STORE prefix-data --exclusive=prefix
STORE settings --exclusive=prefix
```

<details>
<summary>Errors</summary>

| Check id | When |
| --- | --- |
| `store-key-needed` | It's shared by `key` with no `--key`. |
| `lock-shared-differently` | A store shared by `key` names it, and it's shared by `app-bundle-id`. |

</details>

## MOUNT

Places a mount in the tree until its [`UNMOUNT`](#unmount), reachable by what
runs while it's in place, as a `RUN`'s `--mount` is for its step
([processes-and-mounts.md](processes-and-mounts.md)).

```wrapp
MOUNT type=<type>,<settings> [AS <name>]
MOUNT = <object> [AS <name>]
```

```wrapp
MOUNT type=bind,source=installer,target=installer AS installer   # a folder beside the .wap file
RUN installer/setup.sh --prefix=Resources/engine
RUN installer/setup.sh --verify Resources/engine
UNMOUNT installer                     # gone before the build's end, so never in the app
```

With the wine module, a mount and a server can each end at a statement of
their own:

```wrapp
USE wine      # its command runner runs `wine C:\…`
MOUNT type=bind,source=assets/setup.iss,target=setup.iss AS answers
START wineserver --foreground --persistent AS wineserver
UNMOUNT answers
RUN wine C:\game\config.exe
STOP wineserver
```

- **Its types and settings are a `RUN`'s `--mount`'s** (`store`, `bind`,
  `fetch`, and a module's, `rebuild-on-contents-change` included), with the same rules for its target ([RUN](#run)): one that already
  exists fails the step (`step-failed`), naming it. It's written the
  same two ways: as a word, or as an object after `=`
  (`MOUNT = {type: "store", source: "downloads", target: "downloads/"} AS downloads`).
- **A `bind` or `fetch` mount is a clone in the tree**, reachable by every
  step and started process while it's in place. **A `store` mount** is a
  link to a folder outside the tree, which a sandbox allows as its process
  starts, so only the steps and processes started after the `MOUNT` reach
  it.
- **`AS <name>` names it**, a [handle](../glossary.md#handle), for its
  `UNMOUNT`. The name has inherited scope, and is never a stage's, a store's
  or a process's. **Without it**, the mount can't be unmounted, and lasts
  until its stage's end.
- **It isn't a step**, and keeps no layer: no layer is kept while it's in
  place ([processes-and-mounts.md § "Layers"](processes-and-mounts.md#layers)).
- **In a launch, only a mount of a type usable there**, whose target is
  outside the app ([The block form](#the-block-form)). It lasts until its
  `UNMOUNT` or the launch's end.

<details>
<summary>Errors</summary>

| Check id | When |
| --- | --- |
| `rebuild-without-store` | `rebuild-on-contents-change=false` is given and its source isn't a store. |
| `kept-store-in-build` | A build mounts a kept store. |
| `mount-type-not-at-launch` | A launch mounts one of wrappa's own types. |
| `mounts-collide` | Two mounts in place at once write the same path, or one inside the other. |
| `alive-at-stage-end` | A warning: a named mount is still in place at its stage's end. |

</details>

## ON

Runs its body each time what it names is
[triggered](../glossary.md#trigger)
([states-and-signals.md § "Signals"](states-and-signals.md#signals)): a
signal, a state changing, a condition becoming true, or something a watcher
watches for, such as a line in a log.

```wrapp
ON SIGNAL <signal> [--when=<condition>] [--latest]
  …
END

ON STATE CHANGE <state> [--when=<condition>] [--latest]
  …
END

ON CONDITION <expression>
  …
END

ON <watcher> [--when=<condition>] [--latest]
  …
END

ON BUILD END
  …
END
```


| `ON` … | Is triggered when |
| --- | --- |
| `SIGNAL <signal>` | the [signal](../glossary.md#signal), declared with [`SIGNAL`](#signal), is: `ON SIGNAL copying`, `ON SIGNAL wine::busy` |
| `STATE CHANGE <state>` | the state's value changes |
| `CONDITION <expression>` | the expression becomes true, a condition as [`IF`](#if) takes one: `ON CONDITION state.copied == state.total` |
| a watcher written in place | it finds what it watches for: `LOG`, `FILE`, `GROWS`, `PROCESS`, `STALLED`, `QUIET` (none of several signals triggering for a while, [states-and-signals.md § "`QUIET`: nothing for a while"](states-and-signals.md#quiet-nothing-for-a-while)), or a module's |

```wrapp
SIGNAL installed
  PARAM installer --kind=process
  ON LOG "${param.installer.output}" CONTAINS "Installation complete"
END

SIGNAL phase
  ON MANUAL TRIGGER
  FIELD name --kind=text
END

ON SIGNAL installed
  TRIGGER phase --name=installed
END

RUN --monitor-process=installed wine setup.exe      # with the wine module
```

**Good to know**

- **In a build, its body may only hold `TRIGGER`s**, and `IF`s around
  them, so nothing a step reads depends on when a trigger comes.
  `ON BUILD END` is the exception: its body holds steps.
- In a `LAUNCH` block, its body may hold anything the launch may run,
  except another `ON`.
- It only listens: it never arms its signal.

<details>
<summary>Full rules: listening, where it's written, data, <code>--when</code> and <code>--latest</code>, order</summary>

- **It only listens**: it hears its signal's triggers from its statement on,
  whenever the signal is [armed](../glossary.md#armed), and never arms it.
  What arms a signal is in [`SIGNAL`](#signal)
  ([states-and-signals.md § "Arming a signal"](states-and-signals.md#arming-a-signal)).
- **An `ON` with its watcher written in place** is an unnamed signal with
  no parameters, armed from its statement. Its data can't be read.
- **Its signal, state or watcher is written by its name**, bare, as any
  handle is; a value is read with `${…}` ([syntax.md](syntax.md)). A
  `PARAM` of a handle's kind is written by its name too:
  `ON PROCESS installer --end` ([PARAM](#param)).
- **In a build, in a stage or at the top level, its body may only hold
  [`TRIGGER`](#trigger)s, and `IF`s around them**, except for
  [`ON BUILD END`](#on-build-end)'s, as nothing a step reads
  may depend on when a trigger comes
  ([states-and-signals.md § "Where `ON` can be written"](states-and-signals.md#where-on-can-be-written)).
  It listens from its statement to the end of its stage, in the
  [run order](../glossary.md#run-order), and hears whatever happens in that
  time, in any stage. At the top level, with a target given, it listens from
  its statement to the end of the whole build. This is how a build reports its progress, and how a
  `.wap` file publishes a state it wants followed:

  ```wrapp
  SIGNAL progress
    ON MANUAL TRIGGER
    FIELD percent --kind=number
  END

  STAGE game
    ON STATE CHANGE copied
      TRIGGER progress --percent=${state.copied}
    END
    …
  END
  ```

- **An `ON STATE CHANGE`'s body is handed no data**: it reads the state as
  `${state.<name>}`, its value where the body is reached, not the one
  before. In a build, its body runs at the `SET`, before the next statement, so it
  reads the value that `SET` gave.
- **In a build, an `ON CONDITION` triggers at the `SET` that makes its
  condition true**, before the next statement, as an `ON STATE CHANGE` does at
  its `SET`. Both follow the run order, so what their bodies trigger is
  replayed from a restored layer
  ([execution-model.md § "What a restored layer replays"](../execution-model.md#what-a-restored-layer-replays)).
- **Its body never holds an `ON`**, in a build or a launch
  ([blocks-and-scope.md § "Contexts"](blocks-and-scope.md#contexts)).
- **In a `LAUNCH` block, its body may hold anything the launch may run** except an `ON`,
  and it listens until the launch ends. Its body runs beside the launch's
  steps, a `SET` in it taking effect at once, and a step that fails in it
  fails the launch unless it's in a `TRY`
  ([states-and-signals.md § "Where `ON` can be written"](states-and-signals.md#where-on-can-be-written)).
  An `ON` whose body sets the state it
  listens to is allowed, and loops if written to: an `ON` hears its own
  body's changes.
- **In a [`SIGNAL`](#signal) block, `ON <watcher>` is one line**, with no body
  and no `END`: it names the signal's watcher.
- **A named signal's data** is read in it as `${signal.<name>.<field>}`, if
  it listens to that signal; a watcher written in place, or a state
  changing, gives none
  ([states-and-signals.md § "A trigger's data"](states-and-signals.md#a-triggers-data)).
- **`--when=<condition>`** runs it only for the triggers for which the
  condition holds, a condition as [`IF`](#if) takes one. An option's value is
  a word, so its condition is written in `${…}`:
  `--when=${state.phase != "done"}`.
  **`--latest`** keeps at most one trigger waiting for it, the newest.
- **For one trigger, `ON`s run in the order they're written**, each finishing
  before the next.
- **`ON BUILD END` isn't a trigger**, but steps run at the end of the
  build ([below](#on-build-end)).

</details>

### `ON BUILD END`

Steps run once the [target](../glossary.md#target)'s last step has run, on
the finished tree, before the app is signed: clean-up that has to come
last, and what packs up what earlier steps made, such as a Wine prefix
packed into a disk image.

```wrapp
REGISTER INSTRUCTION make-prefix
  RUN ./make-prefix.sh
  ON BUILD END
    RUN ./pack-prefix.sh          # packing, which has to come last
  END
END

STAGE game
  MAKE-PREFIX
  RUN ./install.sh
  ON BUILD END
    RUN rm -rf prefix/drive_c/setup
  END
END
# the build's end: the game's clean-up, then the prefix packed
```

**Good to know**

- **They run last-registered first**, as Swift's and Go's `defer` do.
- Only the target's chain of stages counts: a stage that's only copied from
  runs none of its own.
- A build that fails runs none.

<details>
<summary>Full rules: where it's written, order, what it holds, and its layer</summary>

- **It's written wherever a step can be**, a `REGISTER INSTRUCTION` block
  included, so an instruction registers what must come last for it, and
  the `.wap` file using it never writes it.
- **It belongs to the stage it's reached in, and is inherited through
  `FROM`**, as a declaration is
  ([blocks-and-scope.md § "Inherited scope"](blocks-and-scope.md#inherited-scope)).
  Only the target's chain counts: a stage that's only copied from
  (`ADD stage://…`) runs none of its own, so a stage that installs with
  Wine, copied from for its files, never packs its prefix. A top-level one
  is every stage's.
- **They run last-registered first**, as Swift's and Go's `defer` do: a
  `.wap` file's clean-up, registered after an instruction's packing, runs
  before it.
- **When**: after what's still alive at the target's end is stopped or
  unmounted
  ([processes-and-mounts.md § "What ends them"](processes-and-mounts.md#what-ends-them)),
  and before `APP`'s values are written into `Info.plist` and the app is
  signed. A process an end step starts is stopped, and a mount removed,
  when its body ends. A build that fails runs none.
- **Its body holds what a stage's does except a declaration**: steps, `SET`,
  processes and mounts, `TRIGGER`, and `IF` and `FOR` around them; never
  `APP`, `LAUNCH`, an `ON`, or a declaration
  ([blocks-and-scope.md § "Contexts"](blocks-and-scope.md#contexts)).
- **It may change states**, by `SET` or a code instruction's, as the
  [run order](../glossary.md#run-order) carries on through the end steps.
  One end step's state is read by those after it, and a `LAUNCH` starts
  from after the last, so it sees the states they leave
  ([states-and-signals.md § "The run order"](states-and-signals.md#the-run-order)).
- **It's planned like any step**, and the plan lists the end steps after
  the stages', in the order they'll run
  ([building/planning.md](../building/planning.md)).
- **The end steps keep one layer**, of the finished tree, keyed on the
  target's last step's key and their own, so a build restored entirely
  from the cache runs none of them again
  ([building/layers.md](../building/layers.md)).
- **It isn't a trigger.** `BUILD END` is a fixed point in the run order,
  not something that comes at an unknown time, so, unlike any other `ON` in
  a build, its body holds steps, and the build stays deterministic.
  `BUILD` is reserved, as wrappa's own watchables are, so no
  `REGISTER WATCHABLE BUILD` can make it ambiguous
  ([extensions/extension-points.md § "REGISTER WATCHABLE"](../extensions/extension-points.md#register-watchable)).
  In a `LAUNCH` block, it fails the plan, and `lint`.

</details>

<details>
<summary>Errors</summary>

| Check id | When |
| --- | --- |
| `wrong-context` | In a build, an `ON`'s body holds more than `TRIGGER`s and `IF`s; an `ON` is in an `ON`'s body; or `ON BUILD END` is in a `LAUNCH` block. |
| `signal-data-outside-on` | A trigger's data is read outside an `ON` listening to that signal. |
| `top-level-watcher-reads-tree` | A top-level `ON` with its watcher written in place reads the tree. |
| `wrong-kind` | A `--when` condition, or an `ON CONDITION`'s, isn't `true` or `false`. |

</details>

## REGISTER

Registers a handler for an extension point. The extension points are a
custom instruction (`INSTRUCTION`), a way to unpack archives (`UNPACKER`), a
kind of path (`PATH-SCHEME`), and a kind of change `EDIT` makes (`EDITOR`).
They are also a way to run a command (`COMMAND-RUNNER`), a kind of mount
(`MOUNT-TYPE`), a module's command-line tool (`TOOL`), and a kind of thing
`ON` can watch (`WATCHABLE`). The handler is the block's body or, on one
line, a program at `<path>`. It has inherited scope
([extensions/extension-points.md](../extensions/extension-points.md)).
[`REGISTER KIND`](#register-kind) registers no handler: it declares a kind.

```text
REGISTER <extension point> [<options>]… [--checksum=sha256:<hash>] <path>

REGISTER <extension point> [<options>]…
  <statements>
END
```

### REGISTER INSTRUCTION

Defines a custom instruction, used like any other: a name for steps a
`.wap` file repeats.

```wrapp
REGISTER INSTRUCTION <name>
  [PARAM <name> [--kind=<kind>…] [--option] [--default=<value>]]…
  <statements>
  [RETURN …]
END

REGISTER INSTRUCTION [--checksum=sha256:<hash>] <name> <path>
```

The block form, which this section describes,
is made of the statements in its body. The second form's implementation
is a program at `<path>`, an executable handler, which can do its own work
and call instructions: a **code instruction** ([extensions/executable-handlers.md](../extensions/executable-handlers.md)).

What a `.wap` file repeats in several stages it writes once: a `CONST` for a
path (the program, which each `LAUNCH` names), and a custom instruction for steps.

```wrapp
# What the app has whichever stage it's built from
REGISTER INSTRUCTION pre-install-setup
  ADD assets/putty.icns Resources/putty.icns
  APP --name=PuTTY --icon=Resources/putty.icns
END

STAGE download
  PRE-INSTALL-SETUP
END

# With parameters, given as options where it's used
REGISTER INSTRUCTION add-game
  PARAM url --option
  PARAM checksum --option
  ADD --checksum=${param.checksum} --unpack ${param.url} Resources/games/
END

ADD-GAME --checksum=sha256:5320… \
    --url="https://downloads.scummvm.org/frs/extras/Beneath%20a%20Steel%20Sky/bass-cd-1.2.zip"
```

**Good to know**

- **It's defined in lower case and used in upper case**, by convention, as
  any instruction is: `add-game` is used as `ADD-GAME`.
- It's planned where it's used, as if its body were written there.
- It reads the names declared where it's defined, not where it's used. A
  value of the stage using it reaches it only as a parameter.

<details>
<summary>Full rules: its name, its signature, scope, and where it can be used</summary>

- **`<name>` is an instruction's name**: an ASCII letter followed by ASCII
  letters, digits and `-`, as the core's are (`LAYER-HINT`), and case-insensitive, as every
  instruction's is.
  - **By convention it's written in lower case here**, and in upper case
    where it's used, as any instruction is.
  - **It can't be `PARAM`, `RETURN` or a closing word** (`END`, `ELSE`,
    `ELSE IF`, `UNTIL`) (`reserved-name`), nor one the stage already has: defined
    above, inherited, or brought in with `USE … DIRECTLY`.
  - **It may share a core instruction's name**, but where that instruction's
    contexts take it, the core one is used: a custom `TRY` is used in a
    stage, where `TRY` isn't taken, and never in a launch. A custom `FROM`
    is used in a stage, and never at the top level. Such a name is a
    warning (`name-of-another-context`)
    ([blocks-and-scope.md § "Contexts"](blocks-and-scope.md#contexts)).
- **It's used like any instruction**,
  `<NAME> [<argument>]… [--<option>=<value>]… [AS <name>]`, and planned
  where it's used, as if its body were written there. What its body records
  (its `APP`, its `LAUNCH`) is the using stage's, and its steps change that
  stage's tree. `AS` names the handle it returns, if
  it returns one ([RETURN](#return)).
- **Its signature comes from its `PARAM`s and its body**: its parameters,
  the contexts it may be used in (those every statement in its body may
  be), and what it returns. A code instruction's comes from its answer to
  `signature`, asked of the program, which says where it's used as `build`
  and/or `launch`
  ([extensions/extension-protocol.md](../extensions/extension-protocol.md#signatures)).
- **Its `PARAM`s are its parameters**, first in its body, each given as an
  argument or an option, or falling back to its default ([PARAM](#param)).
- **What else its body declares has inherited scope, as anywhere**: it's
  declared in the stage using the instruction, where it's used, so using one
  that declares a `CONST` twice in a stage is an error
  ([In a `REGISTER` block](blocks-and-scope.md#in-a-register-block)). A
  handle it returns is the exception: its name in the body is the body's
  own ([RETURN](#return)).
- **It reads the names declared where it's defined, not where it's used**:
  its `PARAM`s, what its body declares above, and what its stage has above
  it, or, for one defined at the top level, the top level as a stage sees it. A value of the stage
  using it reaches it only as a parameter, never by sharing a name.
- **A state it reads has its value where the instruction is used**, in the
  run order: the name is found where it's defined, and a state has one
  value along the run order
  ([In a `REGISTER` block](blocks-and-scope.md#in-a-register-block)).
- **It can be defined anywhere, and has inherited scope**: it can be used below
  it in its stage and in every stage built `FROM` that one, or, at the top
  level, by every stage. One defined in another's body is declared in the
  stage using that body. Its name is declared once in what a stage has
  ([extensions/extension-points.md § "Which one is used"](../extensions/extension-points.md#which-one-is-used))
  ([Inherited scope](blocks-and-scope.md#inherited-scope)). A module's is used with
  the module's name in front: `WINE::PREFIX --create`
  ([modules/overview.md](../modules/overview.md#its-namespace)).
- **One whose body uses itself**, directly or through others, is an error.

</details>

<details>
<summary>Errors</summary>

| Check id | When |
| --- | --- |
| `reserved-name` | Its name is `PARAM`, `RETURN` or a closing word. |
| `declared-twice` | Its name is one the stage has already. |
| `bad-name` | Its name breaks the rule for an instruction's name. |
| `name-of-another-context` | A warning: it's named like an instruction of a context it isn't used in. |
| `recursive-instruction` | Its body uses itself, directly or through others. |

</details>

### REGISTER KIND

Declares a kind of its own, a record made of [`FIELD`](#field)s.

```wrapp
REGISTER KIND <name>
  [FIELD <name> [--kind=<kind>…] [--default=<value>]]…
END
```

```wrapp
# A module's kind, for a Wine session it hands its callers
REGISTER KIND session
  FIELD prefix --kind=app-relative-path
  FIELD drives --kind=list --of=text --default=["C:"]
END

STATE current --kind=session = {prefix: "SharedSupport/prefix"}   # drives takes its default
```

A `PARAM`, `FIELD`, `STATE` or `RETURN` can then name the kind in its `--kind`
(`--kind=session`, or `--kind=wine::session` from the module's importer).
A value of it is an object with those fields, each of its own kind.

- **Its body holds only `FIELD`s, each of a value's kind**: a record is a
  value, and a handle isn't one, so a `FIELD` of a handle's kind is an error
  ([types.md § "Handles"](types.md#handles)). Something that takes a record
  and a process takes them as two `PARAM`s.
- **It has inherited scope**, as any declaration.
- **What a kind may say, and its JSON form**, are in [types.md](types.md).

<details>
<summary>Errors</summary>

| Check id | When |
| --- | --- |
| `wrong-context` | Anything but a `FIELD` in its body. |
| `wrong-kind` | A `FIELD` of a handle's kind, or a `--default` not of its field's kind. |
| `unknown-kind` | A `FIELD`'s `--kind` naming no kind. |
| `bad-name` | A name that breaks the rule for names. |
| `declared-twice` | A kind already declared where it can be named. |

</details>

## REPEAT

Runs its body, then again until `<condition>` holds, checked after each
pass, so the body runs at least once.

```wrapp
REPEAT
  …
UNTIL <condition>
```

```wrapp
LAUNCH
  STATE attempt = 0
  STATE launched = false
  REPEAT
    SET attempt = state.attempt + 1
    TRY
      RUN "Resources/DOSBox Staging.app/Contents/MacOS/dosbox"
      SET launched = true
    END
  UNTIL state.launched OR state.attempt >= 3     # up to three tries
END
```

- **`UNTIL <condition>` is its closing line**, in place of `END`, a
  condition as [`IF`](#if) takes one.
- **At launch only**: a build's loops always end, and `REPEAT` doesn't have
  to, as a person or a process ends it
  ([execution-model.md § "What may be computed when"](../execution-model.md#what-may-be-computed-when)).
- **Its body may not declare anything** (`CONST`, `STATE`, `SIGNAL`, …), an
  error, as a declaration there would be made again on each pass, as in a
  [`FOR`](#for).
- **[`BREAK`](#break) leaves it** before its condition holds.

<details>
<summary>Errors</summary>

| Check id | When |
| --- | --- |
| `wrong-context` | It's used in a build, or its body declares something. |
| `wrong-kind` | Its condition isn't `true` or `false`. |
| `missing-until` | It's closed by `END`, not `UNTIL <condition>`. |

</details>

## RETURN

The handle a custom instruction gives the statement that uses it, which
names it with `AS`. It's how something to reuse is defined: a module's
"busy" signal, a started server.

```wrapp
RETURN [--kind=<kind>] <handle>
RETURN [--kind=<kind>] <a use that makes one>
```

```wrapp
# Part of the wine module
REGISTER INSTRUCTION busy-signal
  PARAM idle-after --option --kind=duration --default=10s
  RETURN SIGNAL
    PARAM process --kind=process
    ON CPU-IDLE ${param.idle-after}
  END
END

USE ./modules/net.wap

REGISTER INSTRUCTION server
  SIGNAL server-up ON NET::PORT-OPEN 8123
  START --ready-when=server-up Resources/server/run --port=8123 AS server
  RUN ./seed-database.sh
  RETURN --kind=process server
END
```

```wrapp
WINE::BUSY-SIGNAL --idle-after=10s AS installer-busy
WINE::BUSY-SIGNAL AS patcher-busy
SERVER AS api
```

**Good to know**

- **It's the last statement of the body**, or of each branch of a final
  `IF`, never an early exit.
- What the instruction returns is worked out from its `RETURN` without
  running anything, so `lint` and editors know it.
- It returns handles only: a signal, a state, a process, a store, a lock
  or a mount, not a value.

<details>
<summary>Full rules: its two forms, kinds, names and scope, and returned stores</summary>

- **It has two forms**: `RETURN <handle>`, one the body made and named; or
  `RETURN <a use that makes one>`, an instruction's use that's part of the
  `RETURN` statement, with its name left out wherever it
  would be (`RETURN SIGNAL …`, `RETURN START …`,
  `RETURN STORE --retention=cache`), a one-line `SIGNAL`'s too
  (`RETURN SIGNAL ON MANUAL TRIGGER`). Returning what another instruction
  returns composes: `RETURN WINE::BUSY-SIGNAL --idle-after=10s`.
  A word naming a handle the body declares is that handle, even where an
  instruction has the same name (`RETURN server` in `SERVER`'s own body).
- **What the instruction returns is worked out from its `RETURN`**: from
  the use it returns (`RETURN SIGNAL …` is a signal), the declaration it
  names (`RETURN server`), or the instruction it uses
  (`RETURN WINE::BUSY-SIGNAL …`, worked out first, as nothing recurses).
  It's known without running the `.wap` file, so `lint`, the plan, an editor
  and generated docs show it as if it were declared, and check its uses
  (a `--monitor-process` given a process is an error). A code instruction,
  having no body, gives it in its `signature` answer, and says which of its
  steps makes it
  ([extensions/extension-protocol.md](../extensions/extension-protocol.md)).
- **`RETURN --kind=<kind>` may state it as well**, as `PARAM`'s and
  `FIELD`'s `--kind` may: if what's returned differs, it's an error at the
  `RETURN`, in the module, rather than at a use in someone else's
  `.wap` file. It's worth writing where the kind isn't in the statement
  (`RETURN --kind=process server`,
  `RETURN --kind=signal WINE::BUSY-SIGNAL …`). `RETURN`'s own options come
  before the use it returns, which has options of its own.
- **It's the last statement of the body, or of each branch of a final `IF`**, so
  it's never an early exit: every path returns one handle, and every branch
  the same kind, checked whether it's taken or not.
  A final `IF` returning in some branches returns in every one, with an
  `ELSE` ([`missing-return`](../check-ids.md#missing-return)).
- **A returned handle's name in the body is the body's own**, with lexical
  scope ([Lexical scope](blocks-and-scope.md#lexical-scope)). Only the
  caller's `AS` name is declared in the using stage, so an instruction
  whose only declaration is what it returns can be used any number of
  times in one stage. What else its body declares keeps inherited scope, so
  using one that declares more than it returns twice in a stage declares
  that twice, an error.
  The plan, and a launch, know it by the caller's name too: a process
  started as `server` in `SERVER AS api`'s body is `api`, and a signal or
  state returned by a module's instruction is the caller's (`up`, not
  `m::up`). A use with no `AS` leaves it with no name the caller can
  write: what it returns is named by the use, `<instruction>#<n>`, which
  no `.wap` file can write, and that's the plan's name for it, a process's
  or mount's as a signal's, state's or lock's. The body still names it by
  its own name, whether or not the use has an `AS`: `STOP server`,
  `WAIT server`, `ON PROCESS server` and a watcher of it work in its body,
  in a build and in a launch.
- **The caller's `AS` name is declared as if the caller had declared the
  handle itself**, with the same rules: one the caller has already is
  `declared-twice`, in a build and in a launch, as `STATE mode` then
  `MODE AS mode` would be, since nothing is ever shadowed
  ([blocks-and-scope.md § "Finding a name"](blocks-and-scope.md#finding-a-name)).
  It's declared as the kind of handle the use returns, so whatever the
  caller may declare beside that handle it may have beside the use, and the
  reverse. `START … AS m` then `MODE AS m` (`MODE` returning a state) is
  fine, as `START … AS m` then `STATE m` is. `START … AS p` then
  `SERVE AS p` (`SERVE` returning a process) is `declared-twice`. A
  returned signal and a state, or a returned state and a signal, named
  alike are `signal-and-state-share-name`, as declaring them would be.
  A returned param is the handle it was given: `PASS phase AS other` sets
  and reads `phase` wherever the caller writes `other`, and a store's is
  the store it was given, in the plan's `stores` by that name. A build's
  names for its processes and mounts never reach a launch.
- **`RETURN <name>` takes any statement in the body that makes a
  handle**: a `STATE`, `SIGNAL`, `STORE` or `LOCK` as well as a `START`'s
  or `MOUNT`'s `AS` name, a `PARAM` of a handle's kind, or a use's `AS`
  name, of the kind that use returns (`INNER AS x` then `RETURN x`). So a
  handle of any kind is passed on through any number of instructions.
  A name the body declares as more than one kind of handle (`STATE server` and
  `START … AS server`) is ambiguous: `RETURN server` is an error at `lint`
  (`ambiguous-return`), unless `--kind` says which
  (`RETURN --kind=process server`); the other keeps inherited scope, as
  anything else the body declares does.
- **A returned store must give `--key`**, which says which store it is;
  the caller's `AS` name is its name in the caller's file. One without
  fails `lint`
  ([stores.md § "A returned store"](stores.md#a-returned-store)). So must
  a returned `LOCK` made by the `RETURN` (`RETURN LOCK --key=…`), as its
  key would otherwise be its name (`store-key-needed`).
- **A custom instruction returns handles only**, never a value.

> **Not yet supported:** a custom instruction returning a value.

</details>

<details>
<summary>Errors</summary>

| Check id | When |
| --- | --- |
| `return-not-last` | It isn't the last statement of its body, or of a branch of a final `IF`. |
| `missing-return` | A final `IF` returns in some branches but not every one, or has no `ELSE`. |
| `ambiguous-return` | `RETURN <name>` names a handle the body declares as two kinds, with no `--kind`. |
| `wrong-kind` | What it returns isn't its `--kind`, or its branches return different kinds. |
| `declared-twice` | The caller's `AS` name is declared already. |
| `signal-and-state-share-name` | The caller's `AS` name makes a signal and a state share a name. |
| `store-key-needed` | A returned store, or a `LOCK` the `RETURN` makes, has no `--key`. |

</details>

## RUN

Runs a shell command, sandboxed, as a Dockerfile's `RUN` does: what it
changes in the app is kept, and a step that exits non-zero fails the build.

```wrapp
RUN [--network=none|default] [--uses=<program>]… [--mount=…]… [--monitor-process=<signal>]… [--fail-when=<signal>]… [--done-when=<signal>]… [--timeout=<duration>] [--<runner option>[=<value>]]… <command>
```

```wrapp
RUN chmod +x MacOS/stay-awake.sh
RUN mkdir -p Resources/games && cp -R Resources/bass-cd-1.2 Resources/games/bass
RUN --network=default ./fetch-translations.sh          # a command that needs the network
RUN --mount=type=fetch,url=https://cdn.openttd.org/opengfx-releases/7.1/opengfx-7.1-all.zip,sha256=928fcf34efd0719a3560cbab6821d71ce686b6315e8825360fba87a7a94d7846,target=opengfx.zip \
    unzip -q opengfx.zip -x '__MACOSX/*' -d Resources/baseset
RUN --fail-when=stuck --timeout=2h wine setup.exe      # with the wine module, and a SIGNAL stuck
```

| Option | Does |
| --- | --- |
| `--network=none\|default` | Whether the command may reach the network: `none`, the default, or all of it. |
| `--uses=<program>` | Allows a program the command runs, other than its first word. |
| `--mount=…` | Puts a store, a file of the Mac's, a download or a module's mount in the app for the step. |
| `--monitor-process=<signal>` | Arms a signal with the step's process for as long as it runs. |
| `--fail-when=<signal>` | Ends the process and fails the step when the signal is triggered. |
| `--done-when=<signal>` | Ends the process and lets the step succeed when the signal is triggered. |
| `--timeout=<duration>` | Ends the process and fails the step after that long (`30m`). |
| `--<runner option>` | An option of the command runner that runs the command, such as the wine module's. |

**Good to know**

- **A `RUN` has no network unless it's given `--network=default`.** A
  download is better made by `ADD --checksum` or a `fetch` mount, which
  wrappa caches.
- It starts in the app's `Contents/`, so a relative path is in the app.
- It reads the app, macOS's own files and what the build may read, and
  writes only the app, its mounts and a temporary folder.
- Its environment is only `PATH`, `HOME`, `TMPDIR` and `LANG`, nothing of
  yours. A command sets more with `env` or `export`.
- A `$` starts a `.wap` file's value, so a shell variable in braces is
  written `$${HOME}`. `$HOME` works as it is.
- A layer is kept after it, unless a process is alive or a mount in place,
  keyed on its command as planned, not on what it downloaded.

> **Familiar with Docker?** It's the shell form, `/bin/sh -c "<command>"`.
> Unlike Docker's, `--network=none` is the default, so what a build reaches
> is written in the `.wap` file, and Docker's `host` isn't taken.

<details>
<summary>Full rules: the shell, the sandbox, programs, environment, processes and ending early</summary>

**`RUN` runs its command with a shell**, as a Dockerfile's shell-form
`RUN` does: `/bin/sh -c "<command>"`. The command is everything after
`RUN`'s options, handed to the shell as written once `${…}` values are
read in, each quoted so the shell gets exactly the value, and continued lines
joined, so the shell does the word splitting, quoting, pipes and `&&`. A `#`
in the command is the shell's: a comment is only a line of its own, as in a
Dockerfile ([syntax.md § "A raw command"](syntax.md#a-raw-command)). It's raw: the line grammar reads
no further into it ([syntax.md](syntax.md)).

- **The step starts in the tree's `Contents/`**, so a relative path is in the
  app, as everywhere in a `.wap` file ([syntax.md](syntax.md)), and an absolute path
  is the Mac's. Nothing in the command is rewritten.
- **A sandbox (`sandbox-exec`) keeps it to the build**: it may read and write
  the app, its mounts and its temporary folder. It may read and run the Mac's
  own system files, what the build may read outside the app, and the programs
  it uses. It may reach the network only with `--network=default`. It may
  reach nothing else, not the person's files
  ([isolation.md § "RUN's sandbox"](../isolation.md#runs-sandbox)).
- **`--network=none|default`** says whether the command may reach the
  network, as Docker's `RUN --network` does. `none`, the default, refuses
  every request; `default` allows the whole network, as the sandbox can't
  allow one host and refuse another
  ([isolation.md § "Programs' own requests"](../isolation.md#programs-own-requests)).
  A download the step needs is better pinned, with a `fetch` mount or an
  `ADD`, which wrappa makes and needs no `--network`.

  A `RUN` never shares more of the Mac than `default` gives.
- **A command runner may rewrite its command, or run it itself**, when
  one is registered that takes it
  ([extensions/extension-points.md § "REGISTER COMMAND-RUNNER"](../extensions/extension-points.md#register-command-runner)).
- **An option `RUN` doesn't have is the command runner's**, for the runner
  that runs the command itself, which must declare it: `RUN
  --display-mode=640x480 wine setup.exe`. One no such runner declares fails
  the plan, and `lint`
  ([extensions/extension-points.md § "Its options"](../extensions/extension-points.md#its-options)).
  Its options come before the command, each a single word
  (`--<name>` or `--<name>=<value>`), as `RUN`'s own are.
- **The program its command starts is allowed**, when its first word is a
  path or a name on the search path (after any rewrite): the program, a
  script's interpreter, their installations and the libraries they load
  ([isolation.md § "Programs a step uses"](../isolation.md#programs-a-step-uses)).
  `RUN node build.js` runs Homebrew's `node` with no folder allowed.
- **`--uses=<program>`**, as many as needed, allows another the same way: a
  path, or a name on the search path. It's for a program the first word
  isn't: `RUN --uses=node cd tools && node build.js`.
- **Its environment** is a `PATH` of macOS's folders, the folders of the
  search path that are allowed, and those of the programs it uses
  ([isolation.md § "The search path"](../isolation.md#the-search-path)).
  Its `HOME` and `TMPDIR` are a temporary folder of its own (removed after
  the step), and it has `LANG=en_US.UTF-8`, and nothing of the builder's own.
- **A command sets its own environment variables**, as any shell command can:
  start it with `env`, or `export` them first.

  ```wrapp
  RUN env GAME_DIR=Resources/game LANG=C ./install.sh
  RUN export GAME_DIR=Resources/game && ./install.sh && ./patch.sh
  ```

- **`$` is the `.wap` file's first.** `${…}` reads a `.wap` file value, so a shell
  variable in braces is written `$${HOME}`; `$HOME` (no braces) and `$$` are
  left for the shell as they are, `$$` becoming `$`.
- **A value is quoted for the shell**: `${input.disc}` is one argument even
  when it holds a space, and a list is one argument for each item
  ([syntax.md § "A raw command"](syntax.md#a-raw-command)).
- **A non-zero exit fails the step**, as for any step.
- **Its processes are its own**: in a build, when its command exits, wrappa waits up to
  ten seconds for the rest of what it started to end, then stops what's
  left as [`STOP`](#stop) does, so nothing it starts outlives the step. A process that should is
  [`START`](#start)ed ([processes-and-mounts.md](processes-and-mounts.md)).
  In a launch, the step waits for all of it to end instead, with no limit
  ([processes-and-mounts.md § "In a `LAUNCH` block"](processes-and-mounts.md#in-a-launch-block)).
- **`--monitor-process=<signal>`**, as many as needed, arms a signal with
  parameters for as long as the step runs, giving it one argument, the
  process the step runs, of kind `process`. Its parameters must take that:
  a first of kind `process`, and any after it with defaults. Otherwise the
  plan, and `lint`, fail. A signal with no parameters is always armed, so
  giving it one is an error `lint` explains
  ([states-and-signals.md § "Arming a signal"](states-and-signals.md#arming-a-signal)).
- **`--fail-when=<signal>`**, as many as needed, ends the process when the
  signal is triggered and fails the step, naming the trigger.
  **`--done-when=<signal>`** ends it and lets the step succeed: an installer
  that's finished but won't exit. Each arms its signal as
  [`START --ready-when`](#start) does: one with parameters with the process,
  for as long as the step runs; one with none is armed already, and its next
  trigger is waited for.
- **`--timeout=<duration>`** ends the process and fails the step when it
  has run for that long, a [duration](types.md#text-with-a-meaning)
  (`--timeout=30m`). The failure isn't the command's own: in a launch, a
  `TRY`'s `ELSE` reads `${error.exit-code}` as `null`, and outside a `TRY`
  the launcher exits 1
  ([app-runtime.md § "When a launch ends"](../app-runtime.md#when-a-launch-ends)). For a step that's stopped
  making progress, rather than one that's taken too long in all, a signal
  watching with `STALLED` (or `QUIET`, for progress other signals report) is given to `--fail-when`
  ([processes-and-mounts.md § "Ending a process early"](processes-and-mounts.md#ending-a-process-early)):

  ```wrapp
  STAGE install
    SIGNAL stuck ON STALLED "drive_c/Program Files/PuTTY" --for=10m
    RUN --fail-when=stuck --timeout=2h wine setup.exe
  END
  ```

- **A layer is kept after it**, unless a process is alive or a mount in place
  ([processes-and-mounts.md § "Layers"](processes-and-mounts.md#layers)),
  keyed on its command as planned
  ([The layer cache](../building/layers.md)). Like Docker's, a `RUN` that
  downloads is cached on its text, not on what it downloaded.

</details>

<details>
<summary>Mounts: <code>--mount</code>'s types and settings</summary>

- **`--mount=…`**, as many as needed, puts something in the tree for the
  step: a [`MOUNT`](#mount) before it and an [`UNMOUNT`](#unmount) after it,
  written in one.
  - **It's placed before the shell starts and removed after**, whatever
    happens, so the command reaches it at its `target` (`opengfx.zip`
    above). A process started beside the step can reach a `bind` or `fetch`
    mount while it's in place, as it can a `MOUNT`'s, and lint warns of a
    `RUN --mount` while one is alive.
  - **Its target is a path in the app**, and one that already exists is an
    error, so a mount never hides a file: it fails the step
    (`step-failed`), naming the target, as only the tree shows it. The one exception is a module's
    mount type that replaces its target (a link to a store in place of a
    folder): wrappa sets what's there aside while the mount is in place,
    and puts it back when it's removed, whatever happens
    ([extensions/extension-points.md § "REGISTER MOUNT-TYPE"](../extensions/extension-points.md#register-mount-type)).
  - **It's a word, or an object**: `type=…,<setting>=<value>,…` split at
    commas, or, when the value starts with `{`, an
    [expression](../glossary.md#expression), an object with a field for
    each setting ([syntax.md § "Options"](syntax.md#options)). The object is
    for a setting the word can't hold, one with a comma in it, or a list: a
    setting given more than once in the word is a list in the object, and
    one given bare (`snapshot`) is `true`.

    ```wrapp
    RUN --mount={type: "bind", source: "assets/setup, v2.iss", target: "setup.iss"} \
        wine 'C:\setup.exe' /s
    ```
  - **`type=store,source=<store>,target=<path>`**: a cache or session store,
    never a kept one, which a build doesn't reach, with `snapshot` for a
    clone of what it holds rather than the store itself
    ([Stores](stores.md)).
  - **`rebuild-on-contents-change=false`**, on a mount whose source is a
    store (`store`, a `bind` of a `store://` path, or a module's mount
    type), keys the step on the store without what it holds, so it isn't
    run again when only the store's contents change (a sign-in whose tokens
    are refreshed). wrappa reads it before a mount type sees its settings,
    so no mount type has a setting of that name ([stores.md](stores.md)).
    On a `bind` of anything else, or a `fetch`, it's an error
    (`rebuild-without-store`).
  - **`type=bind,source=<path>,target=<path>`**: a file or folder of the
    Mac's, cloned in. It may be one the build may read
    ([isolation.md § "Paths outside the app"](../isolation.md#paths-outside-the-app));
    a relative one is in the `.wap` file's folder. It may be another stage's
    (`stage://<stage>/<path>`), or a cache or session store's
    (`store://<store>/<path>`), with the store's lock held while the clone
    is in place, as for a mount of the store
    ([paths.md § "`store://`"](paths.md#store)). It may also be a path
    scheme's that resolves to one of these.
  - **`type=<module>::<name>,…`**: a module's
    [mount type](../glossary.md#mount-type), with settings of its own
    (`type=wine::drive,letter=d,source=${input.disc-1}`), registered with
    [`REGISTER MOUNT-TYPE`](../extensions/extension-points.md#register-mount-type).
  - **`type=fetch,url=<url>,sha256=<hash>,target=<path>`**: a download (a
    URL, or a path in a scheme that downloads) by its
    hash, through the
    [download cache](../building/caching.md#the-download-cache), cloned in.
    `unpack=true` unpacks all of it, as a lone `ADD --unpack` would, and
    `unpack=<path in archive>` just that file or folder, put at the target, as
    `ADD --unpack=<path in archive>` does. `mirror=<url>`, given as many
    times as needed (`mirror=https://a.example/x.zip,mirror=https://b.example/x.zip`),
    is another URL for the same file, tried in order after `url=` as
    [`ADD --mirror`](#add)'s are; as the mount always has its `sha256=`,
    it needs nothing more.

  > **Familiar with Docker?** Unlike Docker's `RUN --mount`, the target is a
  > path in the app, relative, and mustn't exist, where Docker's is an
  > absolute path that a mount may cover. `bind` is a writable clone, so what
  > the step changes there is thrown away rather than written to the source,
  > and it needs no `rw`. The types are wrappa's. `store` is close to Docker's `cache`,
  > but it's named, declared and can outlive the app; `fetch` is wrappa's
  > own; Docker's `secret`, `ssh` and `tmpfs` aren't taken. Docker reads
  > `--mount` as CSV, so a quoted field may hold a comma; wrappa's quotes
  > only join a word, so a mount that needs one is written as an object.

</details>

<details>
<summary>Errors</summary>

| Check id | When |
| --- | --- |
| `unknown-option` | An option neither `RUN` nor the command runner that runs its command takes. |
| `not-a-process-signal` | A `--monitor-process`, `--fail-when` or `--done-when` signal's parameters don't take the step's process. |
| `rebuild-without-store` | `rebuild-on-contents-change=false` is on a mount whose source isn't a store. |
| `kept-store-in-build` | A build's step mounts a kept store. |
| `mount-type-not-at-launch` | A launch mounts one of wrappa's own types. |
| `run-mount-while-alive` | A warning: a `RUN --mount` while a process is alive. |
| `value-not-quotable` | A list inside the shell's quotes, or an object, is read into the command. |
| `program-not-found` | The command's first word, a `--uses` or a script's interpreter isn't found. |
| `developer-tool-by-path` | One of Apple's `xcrun` stubs is named by its path (`/usr/bin/git`). |
| `mounts-collide` | Two mounts in place at once write the same path, or one inside the other. |

</details>

## SET

Gives a [`STATE`](#state) a new value, from the next statement in the run
order, in whichever stage, or for the rest of a launch. A state has one value
along the run order, as a variable in a script does
([states-and-signals.md § "States"](states-and-signals.md#states)).

```wrapp
SET <name> = <expression>
```

```wrapp
STATE mode = "a"
SET mode = "b"                       # every step after this one reads "b"

STATE attempt = 0
SET attempt = state.attempt + 1      # an expression, worked out when planned
```

**Good to know**

- **A caller isn't told of a `SET`.** A caller follows a build's signals, not
  its states. To have one followed, trigger a signal from an
  [`ON STATE CHANGE`](#on).
- Only a launch's `ON` can `SET`; a build's `ON` can't.

<details>
<summary>Full rules: its value, callers, ON and modules</summary>

- **Its value is an expression after `=`**, which must match the state's
  kind, an error naming both otherwise ([types.md](types.md)). In a build,
  it's known when planned; at launch, it may be any expression
  ([execution-model.md § "What may be computed when"](../execution-model.md#what-may-be-computed-when)).
- **A caller isn't told of it**: a caller follows a build's signals, not its
  states. A `.wap` file publishes a state it wants followed with an
  [`ON STATE CHANGE`](#on) that triggers a signal
  ([execution-model.md § "Following a build"](../execution-model.md#following-a-build)).
- **In a launch's `ON` body, it sets the state each time the `ON` runs**, so
  the state is known only when reached from there. A build's `ON` can't
  `SET` ([ON](#on)).
- **A module's state can't be set** by its importer.

</details>

<details>
<summary>Errors</summary>

| Check id | When |
| --- | --- |
| `missing-assignment` | No `= <expression>`. |
| `undeclared-name` | The name isn't a state declared above. |
| `wrong-kind` | The value doesn't match the state's kind. |
| `known-when-reached` | In a build, a value known only when reached, such as a started process's `${process.…}`. |
| `wrong-context` | A `SET` in a build's `ON` body. |

</details>

## SIGNAL

Names a signal: a [watchable](../glossary.md#watchable) written with its
arguments, which is its watcher. [`ON SIGNAL`](#on)s listen to it by its
name and read its data as `${signal.<name>.<field>}`. Its parameters are what
it's given when it's armed
([states-and-signals.md § "Declaring a signal"](states-and-signals.md#declaring-a-signal)).

```wrapp
SIGNAL <name> ON <watcher>

SIGNAL <name>
  [PARAM <name> [--kind=<kind>…] [--option] [--default=<value>]]…
  ON <watcher>
  [FIELD <name> [--kind=<kind>…] [--default=<value>]]…
END
```

```wrapp
STAGE game
  # One statement: no parameters, so it's armed from here to the stage's end.
  SIGNAL stuck ON STALLED "Resources/games" --for=10m   # the folder's size hasn't changed in ten minutes
END

# A block: armed by whatever runs an installer, such as RUN --monitor-process=copying.
SIGNAL copying
  PARAM installer --kind=process
  ON LOG "${param.installer.output}" MATCHES "Copying (?<done>\d+) of (?<total>\d+)"
  FIELD done --kind=number                 # each trigger's data: ${signal.copying.done}
  FIELD total --kind=number
END

# Triggered only by TRIGGER statements.
SIGNAL progress ON MANUAL TRIGGER
```

**Good to know**

- **A signal with no `PARAM`s is armed from its declaration; one with `PARAM`s
  is unarmed until something arms it**, such as `RUN --monitor-process` or
  `START --ready-when`.
- A top-level signal with no parameters can't watch the tree (a `FILE` path,
  say), as the top level has no tree. Declare it in a stage.

<details>
<summary>Full rules: the block, arming, fields and scope</summary>

- **On one line**, for a signal with no parameters and no fields. A `SIGNAL`
  with nothing after its name starts a block.
- **The block holds its [`PARAM`](#param)s, then one `ON`**, a single line
  naming its watcher, **then any [`FIELD`](#field)s**, and nothing else. The
  watcher reads each parameter as `${param.<name>}`, and one of a handle's
  kind by its name (`ON PROCESS installer --end`).
- **It's one signal, armed or unarmed**: armed, it can be triggered;
  unarmed, it can't, until something arms it
  ([states-and-signals.md § "Arming a signal"](states-and-signals.md#arming-a-signal)).
  - **With no `PARAM`s, it's armed from its declaration** until the end of
    its scope. In a launch, that's the launch's end. In a build, it's while
    anything that can see it is built (a top-level one for the whole build,
    one declared in a stage while that stage and the stages built `FROM` it
    are). Every
    stage that can see it hears the same triggers.
  - **With `PARAM`s, it's unarmed until something arms it** with its
    arguments: `RUN --monitor-process`, `START --monitor-process`,
    `START --ready-when`, `--fail-when` or `--done-when`, or a code
    instruction run as a process. It's disarmed when that thing ends, and
    may be armed again later, with other arguments.
  - **Arming it while it's armed is an error** naming both causes. Two at
    once are two signals, each named, each given to its own `RUN` or
    `START`.
- **`ON MANUAL TRIGGER`** is the watcher of a signal triggered only by
  [`TRIGGER`](#trigger), its data declared by its `FIELD`s. One with
  `PARAM`s is an error, as nothing would arm it.
- **Its `FIELD`s say what its data is**: a `MANUAL TRIGGER` signal's, given
  by each `TRIGGER`, or the kind of a watcher's (a regex group is text
  unless its `FIELD` says otherwise, and is converted, or it's an error
  naming the line).
- **One with no parameters, at the top level, whose watcher reads the tree**
  (a `FILE` path) is an error, whether or not a target is given, as the top
  level has no tree with one
  ([execution-model.md § "The top level and the tree"](../execution-model.md#the-top-level-and-the-tree)).
  One with parameters watches the tree of the stage that arms it.
- **It has inherited scope**, and a signal and a state are never named alike.
- **What's known when planned is substituted at its statement, a `${param.…}`
  where it's armed, and a `${state.…}` as it's watched.**

</details>

<details>
<summary>Errors</summary>

| Check id | When |
| --- | --- |
| `missing-watcher` | A block with no `ON` statement. |
| `wrong-context` | A block holding anything but its `PARAM`s, one `ON` and its `FIELD`s. |
| `manual-trigger-with-params` | A `MANUAL TRIGGER` signal with `PARAM`s. |
| `armed-twice` | Armed where it's armed already. |
| `not-a-process-signal` | Given to `--monitor-process`, `--ready-when`, `--fail-when` or `--done-when` when its parameters don't take the one process those give. |
| `top-level-watcher-reads-tree` | A top-level signal with no parameters whose watcher reads the tree. |
| `signal-and-state-share-name` | A signal and a state named alike. |
| `declared-twice` | A signal already declared where it can be named. |

</details>

## STAGE

A stage: a tree that can be built on, copied from or built as the target,
made by the statements in its body. It's a scope block, written only at the
top level ([Blocks and scope](blocks-and-scope.md#scope-blocks)). What's
declared in it is passed on to the stages built `FROM` it
([Inherited scope](blocks-and-scope.md#inherited-scope)).

```wrapp
STAGE <name> [FROM <stage or path>]
  …
END
```

```wrapp
STAGE scummvm                              # starts from an empty tree
  ADD --checksum=sha256:5614… --unpack=ScummVM.app \
      https://downloads.scummvm.org/frs/scummvm/2026.4.0/scummvm-2026.4.0-macosx.dmg \
      Resources/ScummVM.app
END

STAGE game FROM scummvm                    # starts from scummvm's tree; build it with --target=game
  ADD --checksum=sha256:5320… --unpack \
      "https://downloads.scummvm.org/frs/extras/Beneath%20a%20Steel%20Sky/bass-cd-1.2.zip" \
      Resources/
  LAUNCH Resources/ScummVM.app/Contents/MacOS/scummvm --path=Resources/bass-cd-1.2 --auto-detect
END

STAGE update FROM ./last-build/Contents    # starts from a folder on the Mac, which must be allowed
  ADD stay-awake.sh MacOS/stay-awake.sh
END
```

**Good to know**

- **A stage is built only when it's needed**: as the target (`--target`), or
  because a stage being built is built on or copies from it.
- With `--target`, the top level runs first, so its declarations and `SET`s are
  in place before any stage. With no `--target`, the top level is itself the
  one thing built, and builds on a stage with its own [`FROM`](#from).
- A `FROM` with a `/` in it is a folder on the Mac; any other is a stage's name.

> **Familiar with Docker?** A `STAGE … END` block is a build stage, like a
> Dockerfile's `FROM … AS <name>`, with its statements inside the block.
> `FROM <stage>` builds on another stage. `ADD stage://<stage>/<path>` copies
> from one, as `COPY --from` does.

<details>
<summary>Full rules: names, FROM a stage or a path, and when a stage is built</summary>

- **`<name>`** is required, and follows the rule for stage names
  ([syntax.md](syntax.md)). A stage can be named anywhere in the file,
  above or below it; one that builds on or copies from itself, directly or
  through others, is an error ([Inherited scope](blocks-and-scope.md#inherited-scope)).
- **Without `FROM`**, the stage starts from an empty tree, and, with a target, from what the top level recorded.
  A module's stage starts from none of its module's top-level `APP`s and
  `LAUNCH`es, which are its own default build's
  ([execution-model.md § "A module's top level"](../execution-model.md#a-modules-top-level)).
- **`FROM <stage or path>`** starts it from something else:
  - **A stage** starts it from that stage's tree, and what that stage records
    (its launch, `APP`) and declares: another stage of the file, or a
    module's (`FROM wine::macfixes-11.23-build4`). A module's stage records
    only its own, so with a target, a stage of the built file built from
    one starts from the top level's records with that stage's over them, as
    `APP`s combine: its own values win, entitlements add up, and its
    launch, if it has one, wins.
  - **A path** names a folder of the Mac's (`FROM /Volumes/PuTTY/Contents`),
    and starts the stage with a clone of everything in it as its tree,
    recording nothing and declaring nothing: the stage starts from the top
    level's declarations, and with a target its records, as one without
    `FROM` does. Nothing in it is special: a
    folder an app was built into, a `launch.json` or an `Info.plist` among
    its files, is copied as any file is, and the stage's own `LAUNCH` and
    `APP` say what the app does. It's read only if it's allowed, as any path
    outside the app is ([isolation.md](../isolation.md#paths-outside-the-app));
    a relative one is in the `.wap` file's folder. The clone isn't kept as a
    layer, as it's on the Mac already; the stage's steps are, their keys
    starting from the folder's fingerprint, so a change in the folder
    builds them again
    ([building/layers.md](../building/layers.md)).
  - **A value with a `/` in it is a path**; any other is a stage's name, as no
    stage's name has one.
  - **A path can come from a value**, as any argument can
    ([value-expressions.md](value-expressions.md)):
    `STAGE update FROM ${input.previous}` starts from the folder an input
    gives, which the input's path allows. A value naming a stage is an
    error: a stage passes on what it declares and registers, and which
    instructions a stage has, so how its statements read, mustn't depend on a
    value ([execution-model.md § "What may be computed when"](../execution-model.md#what-may-be-computed-when)).
- **A stage is built only when it's needed**: when it's the target
  (`--target`), or another stage being built is built on or copies from it.
  With `--target`, the top level runs first, without a tree, so every
  top-level declaration and `SET` is in place before the first stage runs.
  With no `--target`, the top level is one stage, from an empty tree or
  its [`FROM`](#from), and its steps are built instead
  ([The top level](blocks-and-scope.md#the-top-level),
  [execution-model.md § "The top level and the tree"](../execution-model.md#the-top-level-and-the-tree)).

</details>

<details>
<summary>Errors</summary>

| Check id | When |
| --- | --- |
| `bad-name` | A name that breaks the rule for stage names. |
| `uppercase-name` | A warning: a name written all in upper case, as an instruction is. |
| `wrong-context` | A `STAGE` inside another block. |
| `stage-cycle` | A stage that builds on or copies from itself, directly or through others. |
| `path-not-allowed` | `FROM` a folder the build may not read. |
| `unknown-target` | A `--target` naming no stage. |
| `nothing-to-build` | A file whose top level builds nothing (no step and no `FROM`, nor, in a file with no stage, a `LAUNCH`) built without a `--target`. |

</details>

## START

Starts a process that runs beside the statements after it, until its
[`STOP`](#stop) or [`WAIT`](#wait)
([processes-and-mounts.md](processes-and-mounts.md)).

```wrapp
START [--ready-when=<signal>] [--fail-when=<signal>]… [--monitor-process=<signal>]… [--network=none|default] [--uses=<program>]… [--<runner option>[=<value>]]… <command> [AS <name>]
```

```wrapp
START caffeinate -i AS awake        # keeps the Mac awake…
RUN ./install-data.sh               # …while this long step runs
STOP awake

USE wine                            # its command runner runs `wine C:\…`
START wineserver --foreground --persistent AS wineserver
RUN wine C:\setup\setup.exe /s      # both installers share one Wine server
RUN wine C:\setup\patch.exe /s
STOP wineserver
```

| Option | Does |
| --- | --- |
| `--ready-when=<signal>` | Moves on when the signal is next triggered, instead of once the process has started. |
| `--fail-when=<signal>` | Ends the process and fails the build, or the launch, when the signal is triggered. Can be given more than once. |
| `--monitor-process=<signal>` | Arms a signal with the process while it runs. Can be given more than once. |
| `--network`, `--uses`, a runner's options | As a [`RUN`](#run)'s. |

**Good to know**

- **Without `AS <name>`, the process can't be stopped or waited for.** It lasts
  until its stage's end.
- The command ends at the statement's last unquoted `AS <name>`, in any case:
  `START say Save as draft` runs `say Save` as a process named `draft`. Quote
  the word to keep it (`"as"`).
- A `START` isn't a step and keeps no layer, though what the process writes
  lands in the tree.

<details>
<summary>Full rules: readiness, failing, naming and layers</summary>

- **It starts the process and moves on once it's ready**, so the next statement
  runs beside it. The process is run as a `RUN`'s command is: with a shell,
  its sandbox and environment built from its own options and the mounts in
  place as it starts, a command runner asked about it ([RUN](#run)).
- **`--ready-when=<signal>`** moves on when the signal is next triggered.
  Given a signal with parameters, it arms it with the process until its
  first trigger; given one with none, which is armed already, it waits for
  its next trigger. Without it, a command runner that runs the command says
  when it's ready, and otherwise it's ready once started.
- **`--fail-when=<signal>`**, as many as needed, ends the process when the
  signal is triggered, and fails the build, or the launch, naming the
  trigger. It arms its signal as `--ready-when` does, for as long as the
  process runs.
- **`--monitor-process=<signal>`**, as many as needed, arms a signal with
  parameters with the process for as long as it runs, as a `RUN`'s does.
- **`AS <name>` names it**, a handle with inherited scope, written bare
  where a process is named (`STOP wineserver`) and read as
  `${process.<name>.…}`: its program and its output as files. It's never a
  mount's name. The command ends at the statement's last unquoted `AS <name>`,
  and `AS` is case-insensitive, so `START say Save as draft` runs `say Save`
  as a process named `draft`; `START say Save "as" draft` keeps the word.
  `fmt` writes it `AS`, and `lint` warns of a lower-case `as` ending a
  command, in case quotes were meant
  ([syntax.md § "A raw command"](syntax.md#a-raw-command)).
- **Without `AS`**, the process can't be named, so it can't be stopped or
  waited for: it lasts until its stage's end.
- **It isn't a step**: it changes nothing in the tree itself, and keeps no
  layer. What the process writes lands in the tree as it runs. Its command
  and options are in the key of every step while it's alive
  ([processes-and-mounts.md § "Layers"](processes-and-mounts.md#layers)).
- **A process is started once**: a name that's started again, in a target,
  fails the plan.

</details>

<details>
<summary>Errors</summary>

| Check id | When |
| --- | --- |
| `started-twice` | A name a process was started with already, in the stage or in what it inherits. |
| `lowercase-as` | A warning: a lower-case `as` ending the command. |
| `not-a-process-signal` | A signal whose parameters don't take the one process the option gives. |
| `armed-twice` | A signal armed where it's armed already. |
| `unknown-option` | An option neither `START` nor the command runner takes. |
| `program-not-found` | The command's program, or a `--uses`, isn't found. |
| `alive-at-stage-end` | A warning: a named process still alive at its stage's end. |

</details>

## STATE

A value that can change, read as `${state.<name>}` in a word, or
`state.<name>` in an expression, and changed by
[`SET`](#set) ([states-and-signals.md § "States"](states-and-signals.md#states)).
`STATE` makes one state, a handle, as `SIGNAL` makes one signal.

```wrapp
STATE <name> [--kind=<kind>…] [= <expression>]
```

```wrapp
STATE attempt = 0                                # a number
STATE renderer --one-of=metal,opengl = "metal"   # text, one of two
STATE answer --kind=text = null                  # text or null: null says nothing, so --kind is needed
STATE window = {width: 800, height: 600}         # an object with exactly those fields
```

**Good to know**

- **With no `--kind`, a state takes its value's kind; with one, the value must
  match it.** An object's kind is exactly its fields, so
  `SET window = {widht: 900, …}` is an error.
- Reading a state before anything has set it is an error
  ([Values](value-expressions.md)).
- A state has one value along the run order, in whichever stage reads it.
  A caller following a build doesn't see it.

<details>
<summary>Full rules: kinds, null, the run order and scope</summary>

- **Its value is an expression after `=`**, and its options come before the
  `=` ([syntax.md](syntax.md)). **With no `--kind`, it takes its value's
  kind; with one, the value must match it**, an error naming both otherwise.
  An object's kind is exactly its fields, so `SET window = {widht: 900, …}`
  is an error; `--kind=object` widens it. A list's is a list of its items'
  kind, and an empty one, or one whose items differ in kind, needs `--kind`
  ([types.md § "A state's or constant's kind"](types.md#a-states-or-constants-kind)).
- **With neither a value nor `--kind`, it's an error**, as there's nothing
  to take its kind from; with `--kind` and no value, reading it before a
  `SET` is an error.
- **Its kind admits `null` only when its value is `null`**:
  `STATE answer --kind=text = null` may be set to text or `null`, and one
  declared with a text value may never be `SET` to `null`.
- **It has one value along the build's run order**, as a variable in a
  script does: a step reads what the last `SET` the build ran left it as,
  in whichever stage. The run order is fixed by the target, so it's the
  same in every build of that target
  ([states-and-signals.md § "The run order"](states-and-signals.md#the-run-order)).
- **Which stages can name it is scoped**: it has inherited scope, so it's
  named where it's declared and in the stages built from there (every
  stage, for a top-level one), and one the stage already has can't be
  declared again, only `SET`. A stage that wants a value of its own declares
  a state of its own.
- **In a build, it's always known when planned**, as only the `SET`s in the
  run order change it. At launch, one an `ON` sets is known only when
  reached
  ([execution-model.md § "When a value is known"](../execution-model.md#when-a-value-is-known)).
- **A caller doesn't follow it**, but a signal an `ON STATE CHANGE` triggers
  ([SET](#set)).

</details>

<details>
<summary>Errors</summary>

| Check id | When |
| --- | --- |
| `kind-needed` | Neither a value nor `--kind`, or a value whose kind can't be told (`null`, an empty list, items of differing kinds) with no `--kind`. |
| `wrong-kind` | A value that doesn't match its `--kind`. |
| `unknown-kind` | A `--kind` naming no kind. |
| `equals-without-spaces` | An `=` with no space around it (`STATE foo={bar: 4}`). |
| `declared-twice` | A state the stage already has. |
| `signal-and-state-share-name` | A state and a signal named alike. |
| `state-not-set` | A state read before anything has set it. |
| `unused-declaration` | A warning: a state nothing in the file reads. |

</details>

## STOP

Stops a process [`START`](#start)ed with `AS <name>`, and waits until it has
ended and the `ON`s watching it are done.

```wrapp
STOP <name>
```

```wrapp
START caffeinate -i AS awake
RUN ./install-data.sh
STOP awake                          # ends caffeinate; how it exits never fails the build
```

- **It stops it as its command runner says**, or with `SIGTERM`, then
  `SIGKILL` of what it started ten seconds later.
- **A process that has already ended is fine**: `STOP` then only reports how
  it ended. Neither an exit before the `STOP` nor the one it causes fails
  the build, as a process being stopped often exits non-zero.
- **It can be in an `IF`**, so a process can end at different places in
  different builds. In a build, a `STOP` of a process not alive there (never
  started, or already stopped or waited for) fails the plan; in a `LAUNCH`
  block, it does nothing.

<details>
<summary>Errors</summary>

| Check id | When |
| --- | --- |
| `not-alive` | In a build, a process not alive there: never started, or already stopped or waited for. |

</details>

## STORE

Declares a store, a folder outside the app that outlives a rebuild. A launch
reaches it by its folder, `${store.<name>}`, and steps below it can mount it,
unless it's kept ([Stores](stores.md)).

```wrapp
STORE <name> [--retention=keep|cache|session] [--shared-by=app-bundle-id|key] [--key=<key>] [--exclusive[=<lock>]]
```

```wrapp
STORE saves --key=com.example.beneath-a-steel-sky.saves       # kept until someone removes it
STORE downloads --retention=cache --key=com.example.bass.downloads  # may be cleared when space is needed
STORE scratch --retention=session                             # removed when the build or launch ends
STORE account --shared-by=key --key=com.example.platform.account  # one for every app declaring this key
STORE profile --key=com.example.bass.profile --exclusive      # one user at a time
```

| Option | Does |
| --- | --- |
| `--retention=keep\|cache\|session` | How long it lasts, and so where it is. `keep` is the default. |
| `--shared-by=app-bundle-id\|key` | Which apps share it: one per app id (the default), or one per key. |
| `--key=<key>` | Its [store key](../glossary.md#store-key), which names its folder and its lock. |
| `--exclusive[=<lock>]` | One user at a time, with its own lock or a named `LOCK`. |

**Good to know**

- **A kept store (`--retention=keep`, the default) is never reached by a
  build, only by a launch.** A build uses a `cache` or `session` store.
- Give a `--key`. Without one, the key is the store's name, so renaming the
  store would leave its data behind, and `lint` warns.

> **Familiar with Docker?** A store is like a named volume: data kept apart from
> the image, which survives a rebuild. A `cache` store mounted in a `RUN` does
> the job of `RUN --mount=type=cache`.

<details>
<summary>Full rules: retention, sharing, keys and locks</summary>

- **`--retention` says how long it lasts, and so where it is**. `keep` (the
  default) lasts until someone removes it, in Application Support, and is
  never reached by a build, only a launch. `cache` lasts until space is
  needed, in the caches folder. `session` lasts for the build or launch
  that made it, in the temporary folder, removed when it ends. A session
  store can't be shared by `key`.
- **`--shared-by` says which apps share it**. `app-bundle-id` (the
  default) is one for each app id, so every build and copy of an app has the
  same one. `key` is one for every app that declares the same key: a
  platform module's sign-in, serving every game that imports the module
  with the same account ([Stores](stores.md)). It's the same wherever the
  store is declared: an app's `.wap` file, a module or an instruction's body.
- **`--key` says which store it is**: its
  [store key](../glossary.md#store-key), which names its folder and its
  lock. It defaults to the store's name when it's shared by
  `app-bundle-id`, with a `lint` warning (renaming the store would leave
  its data behind), and is required when it's shared by `key`. It's
  ASCII letters, digits, `.`, `-` and `_`, case-insensitive, and known when the
  build is planned ([stores.md](stores.md)).
- **`--exclusive` says one user at a time.** On its own, the store uses
  the lock with its own key, shared as the store is; `--exclusive=<lock>`
  names a `LOCK`, which every store naming it shares
  ([stores.md § "How a lock is held"](stores.md#how-a-lock-is-held)).

</details>

<details>
<summary>Errors</summary>

| Check id | When |
| --- | --- |
| `store-key-needed` | Shared by `key` with no `--key`. |
| `bad-store-key` | A key that isn't ASCII letters, digits, `.`, `-` and `_`, or starts with `.`. |
| `session-shared-by-key` | A session store shared by `key`. |
| `lock-shared-differently` | Shared by `key`, with an `--exclusive=<lock>` naming a `LOCK` shared by `app-bundle-id`. |
| `store-declared-differently` | Two declarations of one store with different locks. |
| `kept-store-in-build` | A build step reaching a kept store. |
| `store-no-key` | A warning: shared by `app-bundle-id`, other than a session store, with no `--key`. |
| `store-key-no-dot` | A warning: shared by `key`, with no `.` in the key. |
| `store-in-two-files` | A warning: one store declared in two files, unless both give `--key`. |

</details>

## TRIGGER

Triggers a signal by hand, handing its `ON`s its data.

```wrapp
TRIGGER <signal> [--<field>=<value>]…
```

```wrapp
SIGNAL phase
  ON MANUAL TRIGGER
  FIELD name --kind=text
END

TRIGGER phase --name=unpacking     # a caller following the build sees "unpacking"
RUN ./unpack-data.sh
TRIGGER phase --name=configuring
RUN ./configure.sh
```

**Good to know**

- **A caller follows it**: `wrappa build` and the
  [Swift API](../swift-api.md) report each trigger and its data. That makes
  `TRIGGER` the way a `.wap` file reports its progress.
- Only a signal whose watcher is `ON MANUAL TRIGGER` can be triggered this way.

<details>
<summary>Full rules: its data, where it's written, callers and layers</summary>

- **The signal's watcher must be `ON MANUAL TRIGGER`**: `TRIGGER` given any
  other signal is an error ([SIGNAL](#signal)).
- **Its data is given as options**, one for each of the signal's
  [`FIELD`](#field)s, checked against its kind; one with no `--default` must
  be given ([types.md](types.md)).
- **It may be written between steps in a build, in a build's `ON` body**
  (the only thing that body may do, with `IF`s around it), **and at
  launch**.
- **A caller follows it**: `wrappa build` and the [Swift API](../swift-api.md) report a build's
  triggers and their data. In `wrappa build`'s table, a run of one
  signal's triggers is one line holding the latest trigger's data
  ([execution-model.md § "Following a build"](../execution-model.md#following-a-build)).
- **It isn't a step**, and changes nothing in the tree. A `TRIGGER` between
  steps follows the run order, so it's replayed when a layer after it is
  restored ([The layer cache](../building/layers.md)).

</details>

<details>
<summary>Errors</summary>

| Check id | When |
| --- | --- |
| `manual-trigger-only` | A signal whose watcher isn't `MANUAL TRIGGER`. |
| `missing-option` | A field with no `--default` left out. |
| `unknown-option` | An option that's no field of the signal. |
| `wrong-kind` | A field given a value of another kind. |

</details>

## TRY

Runs its body. If a step in it fails, the rest of the body is skipped and its
`ELSE` runs, in place of the launch failing.

```wrapp
TRY
  …
[ELSE
  …]
END
```

```wrapp
LAUNCH
  TRY
    RUN test -e "${store.saves}/scummvm.ini"     # fails on the first launch…
  ELSE
    RUN cp Resources/scummvm.ini "${store.saves}/scummvm.ini"   # …so a default is copied in
  END
  RUN Resources/ScummVM.app/Contents/MacOS/scummvm --config="${store.saves}/scummvm.ini" \
      --path=Resources/bass-cd-1.2 --auto-detect
END
```

**Good to know**

- **`TRY` is for a launch only.** In a build, `RUN --fail-when` or
  `--done-when` ends a step early instead.
- `ELSE` reads what failed as `${error.step}`, `${error.exit-code}` and
  `${error.message}`.
- The person quitting the app isn't a failure, and never runs an `ELSE`.

<details>
<summary>Full rules: ELSE, the failure it reads, and declarations</summary>

- **At launch only**: in a build, a failure steering what runs next would be
  the build feeding planning
  ([execution-model.md § "What may be computed when"](../execution-model.md#what-may-be-computed-when)).
  A build ends a step early with `RUN --fail-when` or `--done-when`
  ([RUN](#run)).
- **`ELSE` reads the failure as `${error.<field>}`**, readable only there:
  `step` (the statement that failed, `app.wap:12`), `exit-code` (a command's
  exit status, or `null` for a failure that isn't a command's) and `message`
  (wrappa's description)
  ([value-expressions.md § "The failure a `TRY` reads"](value-expressions.md#the-failure-a-try-reads)).
- **A quit isn't a failure**: the person quitting never runs an `ELSE`
  ([app-runtime.md § "Quitting"](../app-runtime.md#quitting)).
- **`ELSE` may be left out**, ignoring a failure.
- **Its body and its `ELSE` may declare**, unlike a loop's, as each runs at
  most once.
- **`ELSE IF` after a `TRY` is an error**: an `IF` is written inside the
  `ELSE`.
- **[`BREAK`](#break) in a `TRY` leaves the loop around it.**

</details>

<details>
<summary>Errors</summary>

| Check id | When |
| --- | --- |
| `wrong-context` | A `TRY` in a build. |
| `unexpected-end` | An `ELSE IF` after a `TRY`, which closes nothing. |

</details>

## UNMOUNT

Removes a [`MOUNT`](#mount)'s mount from the tree, waiting for nothing.

```wrapp
UNMOUNT <name>
```

```wrapp
MOUNT type=bind,source=installer,target=installer AS installer   # a folder beside the .wap file
RUN installer/install.sh
UNMOUNT installer                   # the installer is gone from the tree
```

It can be in an `IF`, and one of a mount not in place fails the plan. What's
still mounted at its stage's end is removed then
([processes-and-mounts.md § "What ends them"](processes-and-mounts.md#what-ends-them)).

<details>
<summary>Errors</summary>

| Check id | When |
| --- | --- |
| `not-alive` | A mount not in place there: never mounted, or already removed. |

</details>

## USE

Imports a module: another `.wap` file, whose stages, instructions, signals, stores,
locks and values are this file's from the next statement on, named after the
module (`wine::macfixes-11.23-build4`), or as this file's own with `DIRECTLY`. The module's
file is read only if it's allowed, pinned by `--checksum`, or inside an
input's path ([modules/overview.md](../modules/overview.md)). Its path
starts with `./`, `../` or `/` (`USE ./modules/wine.wap`); a bare
name, such as `USE wine`, is a core module's ([modules/overview.md § "Importing"](../modules/overview.md#importing)).

```wrapp
USE [--checksum=sha256:<hash>] <path> [--<param>=<value>]… [AS <name>]
USE [--checksum=sha256:<hash>] <path> [--<param>=<value>]… DIRECTLY
```

```wrapp
USE wine                                      # a core module: WINE::INSTALL, wine::… stages
USE ./modules/scummvm.wap                     # a file in the modules folder: SCUMMVM::ADD-GAME
USE ./modules/platform.wap --account=${input.account} AS platform   # given a param, named platform::…
USE ./engine.wap DIRECTLY                     # its names are this file's own, with no prefix
```

**Good to know**

- **A module has one instance in a build.** Two `USE`s of it giving different
  values are an error.
- A module's top level runs once, the first time the build reaches a `USE` of
  it. Its steps never run.
- A `USE` is never inside an `IF`, a loop or a `TRY`.

<details>
<summary>Full rules: where it's written, params, one instance, and its top level</summary>

- **It's never written inside an `IF`, a `FOR`, a `REPEAT`, a `WHILE` or a
  `TRY`**, as a `REGISTER` isn't, so the instructions a statement can name never
  depend on a value
  ([blocks-and-scope.md § "Scope blocks"](blocks-and-scope.md#scope-blocks)).
- **`--<param>=<value>` gives the module's params**, the `PARAM`s at its top
  level, all options ([PARAM](#param)), as an instruction's options are
  given. Each value is known when the build is planned (written out, an
  input, a const, or a param whose value is), never a state. One the
  module doesn't declare, or a param without a default left out, fails
  `lint` ([modules/overview.md § "Its params"](../modules/overview.md#its-params)).
- **A module has one instance in a build**, so it's imported with one set
  of values: two `USE`s of it with different values fail the plan, whatever
  names they import it under, naming both statements and the values that
  differ, and `lint` when the values are written out. Two with the same
  values are the same module, under each name. "It" is the module's file,
  by its resolved path, or a core module by its name.
- **The module's top level runs once, without a tree**, the first time the
  build reaches a `USE` of it: its declarations and `SET`s take effect, and
  its steps never run. A second `USE` doesn't set its states again
  ([execution-model.md § "The top level and the tree"](../execution-model.md#the-top-level-and-the-tree)).
- **`lint` warns about a file importing one module under two names**. A
  module that a file and one of its imports both use (an app and the wine
  module both using `rosetta`) is ordinary, and isn't warned about.

</details>

<details>
<summary>Errors</summary>

| Check id | When |
| --- | --- |
| `wrong-context` | A `USE` inside an `IF`, a loop or a `TRY`. |
| `unknown-module` | A bare name that isn't a core module this wrappa has. |
| `file-missing` | The module's file isn't there. |
| `not-a-file` | The path is a folder. |
| `path-not-allowed` | A file the build may not read, with no `--checksum` and outside every input's path. |
| `checksum-mismatch` | The file doesn't match its `--checksum`. |
| `module-name-needed` | No `AS`, and the file's name makes no module name (`app.wap`). |
| `module-cycle` | A module that imports itself, directly or through others. |
| `module-values-differ` | Two `USE`s of one module giving it different values. |
| `unknown-option`, `missing-option` | A param the module doesn't declare, or one with no default left out. |
| `input-in-module` | The module declares an `INPUT`. |
| `not-a-wap-file` | A warning: the file's name doesn't end in `.wap`. |
| `module-under-two-names` | A warning: one module imported under two names. |
| `module-top-level-step` | A warning: the module has a step at its top level, which never runs. |

</details>

## WAIT

Waits for a process [`START`](#start)ed with `AS <name>` to end by itself,
and fails as it does: a non-zero exit fails the build here. It's how a
process's own end is part of the build. After a `WAIT` or a `STOP`, the
process has ended, and a second of either fails the plan.

```wrapp
WAIT <name>
```

```wrapp
START ./build-index.sh AS indexer   # runs beside the steps below…
RUN ./copy-artwork.sh
WAIT indexer                        # …and must exit 0 before the build goes on
```

- **It waits for what the process started too**, and for the `ON`s
  watching it, as `STOP` does.
- **In a `LAUNCH` block**, a `WAIT` of a process not alive there (never
  started, or already stopped or waited for) does nothing, as a `STOP` of
  one does. One that has ended by itself before the `WAIT` is alive until
  then: the `WAIT` returns at once, and fails with its status.

<details>
<summary>Errors</summary>

| Check id | When |
| --- | --- |
| `not-alive` | In a build, a process not alive there: never started, or already stopped or waited for. |

</details>

## WHILE

Runs its body while `<condition>` holds, checked before each pass, so the
body may not run at all.

```wrapp
WHILE <condition>
  …
END
```

```wrapp
LAUNCH
  STATE tries = 0
  WHILE state.tries < 3
    SET tries = state.tries + 1
    TRY
      RUN Resources/check-disc.sh
      BREAK                         # the disc is in: stop asking
    ELSE
      RUN osascript -e 'display dialog "Insert the game disc."'
    END
  END
END
```

- **`<condition>` is a condition as [`IF`](#if) takes one.**
- **At launch only**, as [`REPEAT`](#repeat) is.
- **Its body may not declare anything**, an error, as a declaration there
  would be made again on each pass, as in a [`FOR`](#for).
- **[`BREAK`](#break) leaves it** while its condition still holds.

<details>
<summary>Errors</summary>

| Check id | When |
| --- | --- |
| `wrong-context` | A `WHILE` in a build, or a declaration in its body. |
| `wrong-kind` | A condition that isn't `true` or `false`. |

</details>

## Instructions of other contexts

These instructions belong to contexts other than a stage's, a handler's, a
launch's and the top level's: each may be used only in the contexts that
take it, and anywhere else is an error (`wrong-context`). `FIELD`'s name is
free outside its contexts, for a custom instruction; `PARAM` is reserved
everywhere.

### PARAM

```wrapp
PARAM <name> [--kind=<kind>…] [--option] [--default=<value>]
```

A parameter of a signature, used at the start of a
[`REGISTER INSTRUCTION`](#register-instruction), `REGISTER COMMAND-RUNNER` or
[`SIGNAL`](#signal) block, or of a module's top level. It's read
there as `${param.<name>}`, or `param.<name>` in an expression. It has
lexical scope: it ends at the body's
`END`, or a module's at the end of its file, and is never passed on
([Lexical scope](blocks-and-scope.md#lexical-scope)); within it, the
closest `PARAM` of a name is the one read, so an instruction's own hides
its module's.
It works the same in each; a signal's arguments are given by what arms it
([states-and-signals.md § "Arming a signal"](states-and-signals.md#arming-a-signal)),
and a module's by its `USE` ([USE](#use)).

```wrapp
REGISTER INSTRUCTION add-icon
  PARAM file
  PARAM name --option --default=app
  ADD ${param.file} Resources/${param.name}.icns
  APP --icon=Resources/${param.name}.icns
END

ADD-ICON assets/putty.icns                       # Resources/app.icns
ADD-ICON assets/putty-hd.icns --name=putty-hd    # Resources/putty-hd.icns
```

- **It's written only at the start of a signature**, before every other
  statement there. Two `PARAM`s of one name are an error. In a body that
  opens with a signature, `PARAM` is always the signature's: one after
  another statement is `wrong-context`.
- **It's reported where it's given its value**, as an `INPUT` is, with that
  value as its `result`
  ([swift-api.md § "The builder's events"](../swift-api.md#the-builders-events)).
  The built file's own is reported as its top level starts, a custom
  instruction's at each use, after the use's own events, and a module's at
  its first `USE`. A signal's is reported where a step arms it, and a
  command runner's first among its statements in the `RUN`'s `handled-by`.
- **Without `--option`, it's an argument**, given by position. The
  instruction's arguments are its `PARAM`s without `--option`, in the order
  they're declared.
- **With `--option`, it's an option**, given as `--<name>=<value>` anywhere
  in the statement. A command runner's are all options, given on the `RUN` or
  `START` whose command it handles, as its command is its only argument
  ([extensions/extension-points.md § "Its options"](../extensions/extension-points.md#its-options)).
- **`--default=<value>`** is its value when it isn't given. One with no
  default must be given, or planning fails, except for an option of kind
  `bool`, which is `false` when it isn't and has no default. Only the last arguments may have
  defaults, so which word is which argument is never in doubt.
- **`--kind=<kind>`** is what it must be, in the schema language, checked
  when planning, so a value of another kind fails the plan rather than the
  step: `text` by default, any kind [types.md](types.md) lists, or one a
  [`REGISTER KIND`](#register-kind) declares (`--kind=wine::session`). A
  default must be of its kind.
- **A `PARAM` of a handle's kind** (`process`, `signal`, `state`, `store`,
  …) **is a handle in the body, under its name**: written bare where a
  handle is named (`ON PROCESS installer --end`), and its fields read as
  `${param.installer.output}`. It's given by a handle's name, and has no
  default.
  In a custom instruction's body, the name is
  looked up where the instruction is used, as any handle's is there: one
  nothing declares is `undeclared-name`, one of another kind (a lock given
  for a process) `wrong-kind`, both at the use, and a `--default` is
  `wrong-kind` at the `PARAM`. `${param.<name>…}` reads what the handle
  it was given has to read, as its own namespace would: a process's fields
  (`process.<name>…`), a state's, signal's or store's value; a lock, a
  stage and a mount have none, so reading one is `wrong-kind`. A stage
  given is named in the body's `stage://<name>/…` paths, where it hides a
  stage of the same name, as the closest `PARAM` is the one read, and the
  stage given is planned. Such a path is never the file's stage of that
  name, so it's no `stage-cycle` and no need of that stage. The plan, like
  a launch, knows each handle by the name it has where it was given.
- **An option of kind `bool` may be given bare**, `--<name>`, for `true`;
  left out, it's its default, or `false` without one (`--default=true`
  makes it on unless turned off). It may also be given a value,
  `--<name>=<value>`, so one instruction can pass a boolean on to another
  (`--create=${param.create}`), and `--<name>=false` turns a `true` default
  off. A condition reads it as any value is
  (`IF param.pack`)
  ([types.md § "Booleans given bare"](types.md#booleans-given-bare)).

  ```wrapp
  REGISTER INSTRUCTION prefix
    PARAM create --option --kind=bool
    PARAM pack --option --kind=bool
    …
  END

  WINE::PREFIX --create
  WINE::PREFIX --create=${param.create}   # in an instruction passing its own on
  ```

- **At a module's top level**, it's a value given on the module's `USE`
  ([modules/overview.md § "Its params"](../modules/overview.md#its-params)):
  - **it's always an option**, so `--option` is implied, and needn't be
    written;
  - **it's a value only**, never a handle's kind;
  - **it isn't named `checksum`**, `USE`'s own option, **nor `format`,
    `help` or `allow-path`**, `wrappa module`'s;
  - **in a file built rather than imported**, it's its default, and one
    without a default fails the build.
- **Every param is read through `${param.<name>}`**, argument or option.
- **Giving an argument too many, or an option it doesn't declare**, is an
  error.

> **Not yet supported:** a last argument that takes every word left
> (`--many`); a way to give a signal's `--option`, which always takes its
> default; and a module's param of a handle's kind.

<details>
<summary>Errors</summary>

| Check id | When |
| --- | --- |
| `wrong-context` | A `PARAM` after another statement, or outside a signature's start. |
| `declared-twice` | Two `PARAM`s of one name. |
| `wrong-argument-count` | A use giving an argument too many. |
| `unknown-option` | A use giving an option it doesn't declare. |
| `missing-option` | A use leaving out a param with no default. |
| `wrong-kind` | A value of another kind, a handle of another kind, or a `--default` on a handle's kind. |
| `undeclared-name` | A handle's name that nothing declares where the instruction is used. |
| `reserved-option` | A command runner's option named as one of `RUN`'s or `START`'s own. |

</details>

### FIELD

```wrapp
FIELD <name> [--kind=<kind>…] [--default=<value>]
```

A field of a kind ([`REGISTER KIND`](#register-kind)) or of a
[`SIGNAL`](#signal) block, saying what one of its values is, in the schema
language ([types.md](types.md)).

- **Without `--kind`, it's text**, as a regex group is.
- **In a `REGISTER KIND`, it's one field of the record**, of a value's
  kind, never a handle's; one with no `--default` must be given.
- **In a `SIGNAL` block, it's one field of the signal's data**, read as
  `${signal.<name>.<field>}`: a `MANUAL TRIGGER` signal's, given by each
  [`TRIGGER`](#trigger) as an option, or the kind of what a watcher finds
  (a regex group, text unless its `FIELD` says otherwise).

<details>
<summary>Errors</summary>

| Check id | When |
| --- | --- |
| `wrong-context` | A `FIELD` outside a `REGISTER KIND` or `SIGNAL` block. |
| `wrong-kind` | A `FIELD` of a handle's kind in a `REGISTER KIND`, or a `--default` not of its kind. |
| `unknown-kind` | A `--kind` naming no kind. |
| `unknown-field` | A `${signal.<name>.<field>}` of a field the signal doesn't have. |

</details>
