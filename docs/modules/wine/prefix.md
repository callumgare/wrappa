# Wine: the prefix

The Windows prefix the [wine module](../wine.md) makes in the app: creating and
changing it, packing it into a disk image, what a launch does with it, and the
shadow that keeps what programs write.

## The prefix

```wrapp
WINE::PREFIX --create
WINE::PREFIX --pack
WINE::PREFIX --unpack
WINE::PREFIX --delete
```

The prefix is an ordinary folder in the tree while the app is built,
`SharedSupport/wine-prefix`, so steps, layers and `C:\` paths work on it
as on any folder, and a Mac program can edit it by its path. At the
build's end it's packed into a disk image
([The prefix in a disk image](#the-prefix-in-a-disk-image)). The module's
state `prefix` says which it is: `none`, `created` or `packed`.

- **`--create`** makes a 64-bit (WoW64) prefix with `wineboot`, which
  installs the Mono and Gecko the build bundles, as Wine does by default
  (the runner doesn't turn off `mscoree` or `mshtml`), then:
  - **its defaults**, written directly rather than through winetricks:
    emulated display mode switches (`EmulateModeset`), no crash dialog,
    home folders not linked to the Mac's, no `winemenubuilder`;
  - **C: only**: every other letter, Z: included, is blocked at both `x:`
    and `x::`, so Wine can't hand a mounted Mac disk a letter;
  - **no link out of the app**: in the same step, it removes every link
    `wineboot` made out of the prefix (`dosdevices/z:` to `/`, and every
    profile's folders it links to `HOME`, `users/Default/*` included), as
    a link out of the app fails the build
    ([cli.md § "Signing"](../../cli.md#signing));
  - **the `app` link**: `SharedSupport/app`, a link to `..`, beside the
    prefix, through which a drive's link reaches the rest of the app
    ([Drives](drives-and-links.md#drives)). It stays inside the app, so signing allows it;
  - **sets `prefix` to `created`**, and registers an
    [`ON BUILD END`](../../wrapp/instructions/on.md#on-build-end) that packs
    the prefix if `prefix` is still `created` then, so the `.wap` file never
    writes it, and nothing is packed once the prefix is packed or deleted.

  It's a block in the module's `.wap` file, its work done by code
  instructions it uses, as a code instruction can't register an
  `ON BUILD END`. Its layer is keyed on Wine's version.

  Exactly:
  - **`wineboot`** is `wine wineboot --init`, run as the runner runs any
    Wine program at build ([Running programs](running-programs.md#running-programs)), then
    Wine is shut down, so its `.reg` files are written, before the rest.
    Exactly: with no desktop started first (it's
    what makes one), "no display" tried again once, what it leaves running
    waited for with the leftover wait's limit, and Wine shut down after,
    and also when it fails;
  - **the defaults** are written into the registry files directly:
    `HKCU\Software\Wine\X11 Driver` `EmulateModeset`=`"Y"` (which Wine
    reads whatever its driver), `HKCU\Software\Wine\WineDbg`
    `ShowCrashDialog`=`dword:0`, and `HKCU\Software\Wine\DllOverrides`
    `winemenubuilder.exe`=`""` (turned off); home folders not linked is
    the links' removal below;
  - **a letter is blocked** by a link of its own name in `dosdevices`,
    `x:` and `x::`, to `blocked`, a name nothing has: Wine takes a letter
    whose entry is there as in use, and finds no drive at it;
  - **every link out of the prefix** is one whose target, followed from
    where it is, leads outside the prefix's folder; each is removed, and a
    link `wineboot` made under `drive_c/users/` is replaced by an empty
    folder of its name, so a program still finds `Documents`.
- **Which form**: exactly one of the four is given, or the plan fails.
  It's checked for each use, where it's planned, `lint`'s plan included,
  so `lint` notes nothing unchecked in the module's own block.
  `--create` of a prefix that's already `created` or `packed`, `--pack` or
  `--delete` of one that isn't `created`, and `--unpack` of one that isn't
  `packed`, fail the plan (`prefix-not-created`); so does each form before
  any `WINE::INSTALL` (`wine-not-installed`). `--pack`, `--unpack` and
  `--delete` fail the plan while a Wine process is alive, naming its
  `START` (`wine-alive`).
- **`--pack`** packs the prefix into a disk image now, rather than at the
  end, and sets `prefix` to `packed`. A prefix that isn't `created` fails
  the plan. A later step that reaches into `C:\` fails, naming the line
  that packed it.
- **`--unpack`** turns a packed prefix back into a folder, for a build
  `FROM` an older app, and sets `prefix` to `created`, so the end packs it
  again. A prefix of an older format is migrated when the library can, and
  fails the step clearly, naming both formats, when it can't.
- **`--delete`** removes the prefix, for a build that needs Wine only to run
  an installer, and sets `prefix` to `none`. It fails the plan while a Wine
  process is alive, naming its `START`. A prefix in a stage the app only
  copies from needs no delete: that stage's `ON BUILD END` never runs, and
  its steps stay cached.

### The Windows user

**The Windows user is `wrappa`**, fixed by the module: `--create` takes no
`--user`.

- **Every Wine process is given the same `USER`**, at build and at launch,
  as the name is only what `USER` says when `wineboot` makes the profile.
  Without it, Wine makes a second profile under the Mac account's name,
  which also puts that name in the prefix. The module sets it, as it
  starts every Wine process ([Running programs](running-programs.md#running-programs)).
- **A `.wap` file reads the name as `${wine::const.user}`** where it writes
  a path into a game's settings
  (`EDIT … --ini=Game.LoadSavePath=\users\${wine::const.user}\Documents`).
  It's substituted when planned, so the file holds the plain path.
- **A game that fills in a player name** from the Windows user shows
  `wrappa`.

## Winetricks

```wrapp
WINE::WINETRICKS <verb> [--script=<url> --checksum=sha256:<hash>]
```

Runs a [winetricks](https://github.com/Winetricks/winetricks) verb
(`cnc_ddraw`) on the prefix.

- **The script is pinned**: the module's URL and checksum for a tagged
  release, which `--script` and `--checksum` override.
- **wrappa makes every download**: winetricks is told to download with
  `curl`, and a stand-in `curl` first on its `PATH` hands each URL to the
  handler, which asks wrappa for it, declaring `unlisted-downloads`
  ([extensions/protocol/needs.md § "`download`"](../../extensions/protocol/needs.md#download-getting-a-file)).
  So each request is checked against the build's rules and kept in the
  download cache, and the process itself has no network. Winetricks checks
  its own SHA-256s, which the handler passes on when it can read them.
- **A stand-in `wineserver`**, first on its `PATH` too, makes winetricks'
  `$WINESERVER -w`, which it runs after each verb, wait by Wine's process
  list beside a started server, as the runner does; every other call goes
  to Wine's own.
- **`cabextract`** is `wine-mac-builds`' own standalone build,
  `cabextract-1.12-buildN-macos-x86_64`, from its package registry
  (`ghcr.io/callumgare/wine-mac-builds/cabextract`), downloaded by the step
  as a declared download pinned by its SHA-256, with the registry's
  anonymous `Authorization: Bearer QQ==` header
  ([extensions/protocol/needs.md § "A download's headers"](../../extensions/protocol/needs.md#a-downloads-headers)),
  kept in the download cache and never in the app. Its x86_64 build runs
  on any Mac that runs Wine, under Rosetta on Apple silicon.
- **It's cached** on the verb and the script's checksum, as a `RUN` is on
  its text.
- **Exactly**:
  - it needs `WINE::INSTALL` and the prefix `created`, as a Wine `RUN`
    does. It runs as the runner runs a program
    ([Running programs](running-programs.md#running-programs)): Wine's environment, in the
    step's sandbox with Wine's rules, the desktop first unless a started
    server is alive, its leftovers waited for, and Wine shut down after
    (or, beside a server, its services handed over);
  - the script and `cabextract` (the one `bin/cabextract` in its archive)
    are laid in `SharedSupport/.wine-winetricks/`, removed when the step
    ends, so neither reaches a layer. Winetricks runs as
    `/bin/sh <script> -q <verb>`, with `WINE` and `WINESERVER` (the
    stand-in), `WINETRICKS_DOWNLOADER=curl`,
    `WINETRICKS_LATEST_VERSION_CHECK=disabled`, its cache
    (`XDG_CACHE_HOME`) in that folder, and `PATH` the stand-ins, then
    `cabextract`'s folder, then macOS's own folders;
  - the stand-in `curl` takes curl's own options as winetricks passes
    them, the URL its one argument that isn't an option's value, and
    `-o <file>` (or `--output`) where it's written. It hands the URL to
    the handler, which asks wrappa for it as an unlisted download, with
    the SHA-256 winetricks gives the same URL on its line in the script,
    when that line holds one, and writes it to the file. A download
    refused or failing makes `curl` exit 22, as curl does for an HTTP
    error, and fails the step, naming it, as any download a handler asks
    for that's refused or fails does
    ([extensions/protocol/needs.md § "`download`"](../../extensions/protocol/needs.md#download-getting-a-file)).
    A URL winetricks asks for is allowed when its line in the script
    gives its SHA-256, or by `--allow-net-req`;
  - with no `--script`, the module pins Sikarugir's macOS fork of
    winetricks, by its URL and SHA-256.

## The prefix in a disk image

Nothing a program writes may go into the signed app. So at the build's end
the prefix is packed into a disk image, and at launch it's attached with a
shadow file, which takes every write: a safety net for whatever no link or
layer catches.

### Packing

`WINE::PREFIX --pack`, which the end of the build runs, uses `hdiutil`
only:

1. Removes Wine's per-session and per-Mac keys from the registry (the
   builder's fonts and `/Users/<name>` paths, the host name, devices,
   `MachineGuid`; exactly, [Per-session and per-Mac keys](registry.md#per-session-and-per-mac-keys)),
   and empties the scratch folders (`windows\temp`, the user's `Temp`,
   `users\wrappa\AppData\Local\Temp`), leaving each folder there.
2. Writes `.metadata_never_index` and `.fseventsd/no_log` into the
   prefix's folder, so Spotlight and `fseventsd` leave the volume alone,
   then creates a sparse image from the folder with headroom (APFS,
   case-insensitive, as Windows is, a volume of 64 GB costing only what
   it holds). They're written before the image is made, not into the
   attached volume, whose `.fseventsd` `fseventsd` has already made its
   own.
3. Converts it to a compressed read-only image (`ULFO`, lzfse) at
   `SharedSupport/wine-prefix.dmg`, and removes the folder. The free space
   compresses to almost nothing, but the volume keeps its size, so a
   shadow has room to write.
4. Writes the prefix's record beside the image,
   `SharedSupport/wine-prefix.json`: the library's format version, Wine's
   version and its features
   ([Versions and their features](../wine.md#versions-and-their-features)), the
   image's hash, and the drives at a path of the Mac's
   ([Drives](drives-and-links.md#drives)). It's readable before the image is attached, which
   naming the shadow needs, and it's the library's, so whoever opens the
   prefix reads the same record. The app's signature covers the image and
   the record.

The record is JSON:

```json
{"format": 1,
 "wine": {"version": "macfixes-11.23-build4", "has": ["msync", "plugin-hook", "app-embedded"]},
 "image": {"sha256": "4c13…"},
 "drives": [{"letter": "d", "path": "/Volumes/GAME", "cdrom": true, "label": "GAME", "serial": "1A2B3C4D"}]}
```

- **`format`** is the library's format version, 1 for now. A record of
  another format, or none, is refused when the prefix is opened, naming
  both formats ("wine-prefix.json is format 2, and this WineKit reads
  format 1"), unless the library can migrate it
  ([The prefix](#the-prefix): `--unpack`). A record that isn't JSON, or
  lacks a field, is refused, naming the file. Migrating, exactly:
the library has a step from each older format
  to the next, changing the record and the prefix's folder. A record of
  an older format is migrated as it's read, in memory, step by step to
  the library's format. It's refused, naming both formats, when a step is
  missing (or it's newer). The prefix itself is migrated by the same
  steps once it's attached at launch, so in its shadow, which then holds
  `.wine-prefix-format`, the format it has reached. So it's migrated once
  per shadow, not at every launch. The file is written after each step,
  so a migration that fails or is killed partway goes on from the step
  after the last one done, never running one twice. `--unpack` migrates
  the prefix too, once copied out, the end of the build packing it again
  in the library's format. Format 1
  is the first, so there are no steps yet, and any other format is
  refused.
- **`wine`** is the version packed with and its features, by name, sorted.
- **`image`'s `sha256`** is the SHA-256 of `wine-prefix.dmg`'s bytes, in
  lower-case hex.
- **`drives`** lists the drives at a path of the Mac's, by letter, each
  with `cdrom`, and `label` and `serial` only when given; an empty list
  when there are none.

### At launch

Opening Wine's session first requires Rosetta, then:

1. Takes the `prefix-data` store's lock, so a second launch of the app
   waits, and reads the prefix's record, checking its format.
2. Clears what a killed session left: `wineserver -k` on the old mount,
   then Wine's processes left
   ([Sharing a Wine server](running-programs.md#sharing-a-wine-server)).
3. Recovers a session found unclosed (the launch before was killed),
   before anything else, from its record kept with the session, on that
   session's own image and shadow, never the image about to be attached,
   which may be another build's. Its unsplit
   registry is split first, then the new files its file-pattern links'
   folders hold are collected into their stores, then its links and
   drives are removed. Then
   `hdiutil detach -force` of any old attachment.
4. Attaches the image with
   `-shadow <prefix-data>/shadow/<image hash>.shadow -nobrowse -noautoopen`,
   at a fixed path for the app,
   `~/Library/Caches/wrappa/wine/<app id>/prefix`, so the Mac paths Wine
   writes stay the same between launches, and remakes the `app` link
   beside it, `~/Library/Caches/wrappa/wine/<app id>/app`, to the app's
   `Contents/`, through which the image's drives reach the app
   ([Drives](drives-and-links.md#drives)).
5. Places the session's links, the drives at a path of the Mac's the
   record lists, and the launch's Wine mounts.

Closing the session shuts Wine down, splits the registry, removes the
links, and detaches the image. Its record keeps what came from where in
the registry until a split has succeeded, and whatever link, drive or
attachment couldn't be undone, with the image and shadow they're on, for
the next launch's step 3.

Exactly, in wrappa's launch:

- **It's opened by the first of the module's steps that needs the
  prefix**: a Wine `RUN` or `START`, a `wine::link`, `wine::registry` or
  `wine::drive` mount, or a `WINE::DRIVE`. A launch that has none never
  opens it. Once open, the next of them finds it open.
- **Rosetta** is required as a launch's `ROSETTA::REQUIRE` requires it:
  without it, the app's helper is opened and the launch's log says the
  launch waits for Rosetta ([rosetta.md](../rosetta.md)).
- **Step 1's lock is the caller's**: wrappa's launcher holds the
  `prefix-data` store's lock through the `stores` need of each of the
  module's steps in the launch, before the launch's first step, so a
  second launch of the app waits there; a caller's own launcher holds it
  through `WrappaRuntime`. The library is given the store's folder with
  its lock held, and takes no lock of its own.
- **Its record**, the session's as `WineKit` keeps it, is in
  `~/Library/Caches/wrappa/wine/<app id>/session/`, beside the mount
  point, with the launcher that opened it. One found there that another
  launcher opened, now gone, is a killed session's (steps 2 and 3);
  one this launcher opened is open.
- **Step 3's old attachment** is the image the record says is attached,
  or anything attached at the mount point.
- **Step 3's image and shadow** are those the
  record names. When its attachment is still attached, the recovery is
  done on it, then it's detached. When it isn't (the Mac restarted, or a
  close detached it with something left undone), the recorded image and
  shadow are attached again for the recovery, then detached. This
  reattaching is done only as long as both are still there and the image is the one the shadow was made
  against (the prefix's record beside the image names that shadow). When
  either is gone (the app rebuilt or updated in place, the
  `prefix-data` store removed), or they can't be attached, nothing is
  recovered. The record's registry composition is dropped with no split,
  and nothing is collected. Its links' and drives' records are dropped, the
  links' set-aside copies are removed, and the launch log says what was
  dropped. Only then is the app's own image attached.
- **A recovery that fails** is tried once more. Then whatever is still
  left in the record (a link or drive that couldn't be removed, a
  registry that couldn't be split) is dropped from it, logging so, its
  files left where they are, in the image's shadow or the stores, rather
  than failing every launch after.
- **An open that fails partway** closes what it opened, as best it can:
  what it placed removed, the image detached, and the `app` link removed;
  what can't be undone stays in the record for the next launch's step 3.
- **Step 5's links**: `C:\windows\temp` to the `temp` store's `windows`
  folder and the user's `Temp` to its `user` folder; GStreamer's registry
  is pointed into the `gstreamer` store by the runner's environment, not a
  link. The drives at a path of the Mac's the record lists are linked
  then; one whose folder isn't there is linked all the same, an empty
  drive, and the launch log says so. Then `MachineGuid`'s layer,
  `identity.reg` in the `prefix-data` store (made on the first launch),
  is composed, before any Wine program starts.
- **Wine's saves are watched** while the session is open. Every two
  seconds the three `.reg` files' modification times are compared with
  the session's record. A file newer than its last split is split
  into the layers, which reads the files and writes only the layers' own,
  so it's done while Wine runs.
- **It's closed once nothing of the module's needs it**: after a Wine
  `RUN` beside no started server, once Wine has been shut down after its
  program; at a started server's `STOP`, or its end by itself; or at the
  removal of the module's last mount, whichever comes last. A
  `WINE::DRIVE` in a `LAUNCH` block needs it until the launch's end, and
  so does a mount still in place. At the launch's end (by itself, by a
  failure, or by a quit), once its processes have been stopped and its
  mounts removed, whatever is still open is closed. Wine is shut down if
  any of it is left, then the close above is done, the `app` link removed,
  and the record with it once nothing is left to undo. A close that fails leaves
  the session closed to the launch: the next of the
  module's steps that needs the prefix opens it afresh, its step 3
  recovering what the failed close left.
- **A split that fails** (one of Wine's files missing) is logged, and the
  layers keep what they had. The record keeps what came from where for
  the next launch, and a recovery whose split fails again drops it,
  logging so, rather than failing every launch after, as a recovery that
  fails does.

### Shadows

**A shadow only works with the image it was made against**: it's a record
of changed blocks.

- **It's named by the image's hash**, read from the prefix's record
  ([Packing](#packing)), and a new image starts a new one.
  What ends a shadow is the image changing, not the app being rebuilt: a
  rebuild whose packing is restored from the
  [layer cache](../../building/layers.md) keeps the same image, and the
  shadow.
- **Anything that packs again makes a new image**, as `hdiutil` writes
  new ids into each: the layer pruned, `--cache off`, a cleared cache, a
  rebuild on another Mac. The person's shadow starts fresh then, and the
  launch log says so. What they made survives only through stores and
  registry layers, which is why linking the folders a program writes to
  is the rule, and the shadow only the safety net.
- **Other images' shadows are left alone**, so two builds of one app side
  by side keep their own. They're removed by hand, with the store, or one
  by one with the module's `shadows` tool ([Tools](#tools)).

## Tools

Two [tools](../../glossary.md#tool), run outside any build
([cli.md § "wrappa module"](../../cli.md#wrappa-module)):

```text
wrappa module wine audit ~/Applications/Notepad++.app
wrappa module wine shadows ~/Applications/Notepad++.app
wrappa module wine shadows ~/Applications/Notepad++.app --remove=4c13…
```

- **`audit <app>`** lists what the app's shadow changes from its image,
  files and registry values, after playing, saving and changing a
  setting, so a porter can give what matters a link or a layer.
- **`shadows <app>`** lists the app's shadows on this Mac, each with its
  image's hash, its size, and whether that image is in an app here;
  `--remove=<hash>` removes one, holding the `prefix-data` store's lock,
  and refuses the shadow of an image that's attached.
- **They run unsandboxed**, as any tool does, and are the library's
  functions, which a caller's own tools can call too. The library is
  given the `prefix-data` store's folder and holds no lock: the module's
  tools find the store and take its lock themselves, as a caller's would.
- **Exactly**:
  - **`<app>`** is the app's path. Its bundle id says where its
    `prefix-data` store is ([Its stores](../wine.md#its-stores)), in the home
    folder `HOME` names, which must be an absolute path or the tool fails,
    as the session's folder at launch is found from the launch's `HOME`,
and its
    `SharedSupport/wine-prefix.json` which image it has. An app with no
    record, or whose store has never been made, has no shadows: `shadows`
    lists none, and `audit` fails, saying the app hasn't been opened.
  - **`shadows`** returns a list, sorted by hash, of
    `{"hash": "<image hash>", "size": <bytes>, "path": "<shadow>",
    "in-app": <bool>, "attached": <bool>}`: `in-app` when the hash is the
    image of the app given, or of another copy of it Launch Services knows
    by its bundle id; `attached` when the app's session record says the
    image is attached with that shadow now. With `--remove=<hash>`, it
    removes that one, then returns the list without it; a hash with no
    shadow fails, naming it, and so does one that's `attached`, and any
    removal while an image is attached at the app's mount point (one a
    killed launch left, whose shadow may still be open).
  - **The lock**: `--remove` and `audit` try the `prefix-data` store's
    lock once, and fail at once when it's held (the app is open, or a
    build is using the store), naming its holder, rather than waiting for
    an app to quit. Plain `shadows` takes none, as it only reads, and
    makes nothing. They take it as
    [internals/building.md § "The holder"](../../internals/building.md#the-holder)
    says something taking it for a moment does, through `WrappaRuntime`
    (its file's device and inode checked against the lock's file, and its
    holder emptied). They fail, saying why, when it can't be opened (its
    link missing, or leading where no file can be made) or isn't the
    lock's file, never going ahead without it. A store never made has
    nothing in it to lock.
  - **`audit`** returns `{"files": [{"path": "<path in the prefix>",
    "change": "added" | "changed" | "removed"}], "registry": [{"key":
    "<key>", "value": "<name>", "change": …}]}`, each list sorted, a
    `registry` entry without `value` for a key added or removed whole. It
    attaches the app's image read-only without a shadow, and again with a
    copy of its shadow, so the person's is never written, and compares the
    two. It compares a file by its type, size and contents (`path` from the
    prefix's root, `drive_c/…`), leaving out the three `.reg` files, which are
    compared by key and value, the volume's own files
    (`.fseventsd`, `.Spotlight-V100`, `.Trashes`,
    `.metadata_never_index`), and a migration's `.wine-prefix-format`
    ([Packing](#packing)). Exactly: one
    attachment at a time, the image alone attached, read and detached,
    then the image with the copy, read and detached, each detached by its
    own mount point alone, never by the image's path, so a launch's
    attachment of the same image is never touched. Each is detached
    before it returns, however it ends. While the image is attached at
    the app's mount point (by a launch, open or killed), it fails at once,
    saying so.
