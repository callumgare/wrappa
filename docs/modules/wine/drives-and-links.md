# Wine: paths, drives and links

How a Windows path is a path in the app with the [wine module](../wine.md), and
what puts folders and files in a program's reach: drives, discs, and links to
stores.

## Windows paths

`wine://C:\…`, short form `C:\…` (any drive letter), is a
[path scheme](../../glossary.md#path-scheme)
([wrapp/paths.md](../../wrapp/paths.md)):

- **In a build, it resolves to the prefix in the tree** when planned:
  `C:\Program Files\Notepad++` is
  `SharedSupport/wine-prefix/drive_c/Program Files/Notepad++`, and another
  letter through the module's `drives` state, which `WINE::DRIVE` sets, so
  `D:\…` resolves from the line after it
  ([extensions/protocol/actions.md § "Example: a path scheme that resolves from a state"](../../extensions/protocol/actions.md#example-a-path-scheme-that-resolves-from-a-state)).
- **It's a path in the app, so it's taken only where one is**
  ([extensions/extension-points.md § "Resolving"](../../extensions/extension-points.md#resolving)).
  Where something is read from (`ADD`'s source, a `bind` mount's
  `source=`), a Windows path in the app fails the plan (`wrong-kind`), at
  the top level as in a stage, rather than being read as a file of the
  Mac's. A file already in the prefix is copied with `RUN cp`, and one in
  another stage's prefix is read with `stage://<stage>/SharedSupport/wine-prefix/drive_c/…`.
  A letter whose drive is a folder of the Mac's is read from as that
  folder.
- **In a `LAUNCH` block, only the module's own slots take one**, as a
  launch is planned at build but runs when the prefix is the attached
  image: the runner's command, `wine::link`'s `target=`, and `WINE::DRIVE`'s
  folder and `--seed`. They take it as text, never resolved by wrappa, and
  resolve it when used, against wherever the prefix is then. Anywhere else
  in a launch, the scheme fails the plan once the prefix is packed, which it
  reads from the `prefix` state.
- **Exactly**: the short form is any letter, `:`
  and `\` (or `/`); `C:\a\b` is `SharedSupport/wine-prefix/drive_c/a/b`,
  `\` and `/` both separators, the letter in either case. A letter
  neither `C` nor in `drives` fails the plan, naming it and saying to add
  it with `WINE::DRIVE`. With the prefix `packed`, a path into `C:\` fails
  the plan, naming the line whose `WINE::PREFIX --pack` (or the build's
  end) packed it (`prefix-not-created`); with it `none`, it resolves into
  the tree as ever. Exactly: what's refused is a
  path that resolves into the prefix's folder, so `C:\…`, and another
  letter whose drive's folder is in the prefix; another letter whose
  folder is elsewhere in the app resolves as ever once the prefix is
  packed. The build's end names itself as "the build's end", never the
  line of the `WINE::PREFIX --create` whose `ON BUILD END` it is. Exactly:
`.` and `..` are worked out within the path, and
  one whose `..` climbs above its drive's root (`C:\..\..\Users`) is
  refused, so a Windows path never leads out of the prefix, nor out of its
  drive's folder for another letter. That's every Windows path the module
  turns into a Mac path, in one place: a `wine://` path, `WINE::DRIVE`'s
  folder, `WINE::DXVK --into`, `wine::link`'s `target` and a Windows
  program a runner runs. It fails the plan where the path is known when
  planned, and the step otherwise. A path is resolved by the module's own handler,
  so it needs no `WINE::INSTALL` before it: `ADD setup.exe "C:\setup.exe"`
  ahead of `WINE::PREFIX --create` is the prefix's folder, made by the
  `ADD`.

## Drives

A drive is a link in the prefix's `dosdevices` (`d:`) to a folder, and its
type in the registry. Its folder may be anywhere: in the prefix, elsewhere
in the app, a path of the Mac's, or a store.

```wrapp
WINE::DRIVE <letter> <folder> [--cdrom] [--seed=<folder>] [--label=<text>] [--serial=<hex>]
```

```wrapp
WINE::DRIVE d "C:\discs\disc-1" --cdrom           # in the prefix, packed into the image
WINE::DRIVE d SharedSupport/discs/disc-1 --cdrom   # elsewhere in the app
WINE::DRIVE d /Volumes/GAME --cdrom                # the Mac's: the author's lookout
LAUNCH
  WINE::DRIVE a store://saves --seed="C:\webmaster-a"   # a kept store, for each launch
  RUN wine 'C:\Webmaster\wm.exe'
END
```

- **In a build, it's kept**: recorded in the prefix's registry (a CD-ROM
  with `--cdrom`: the value `<letter>:`, `cdrom`, in
  `HKLM\Software\Wine\Drives`, which a drive without it doesn't have) and
  the `drives` state. Its link is made in the prefix then, a relative link
  that's packed into the image and never remade:
  - **a folder in the prefix** is linked inside it;
  - **a folder elsewhere in the app** is linked through the `app` link
    beside the prefix, which leads to the app's `Contents/`:
    `d:` → `../../app/SharedSupport/discs/disc-1`. At build that's
    `SharedSupport/app`, a link to `..` ([The prefix](prefix.md#the-prefix)). At
    launch, `WineKit` places a link beside the attached image,
    `~/Library/Caches/wrappa/wine/<app id>/app`, to the app's `Contents/`,
    remade at each launch as attaching the image is
    ([At launch](prefix.md#at-launch)). So the drive follows the app wherever it's
    moved, and the app holds no link out of itself.
  - **a path of the Mac's** (`/Volumes/GAME`) can't be reached by a
    relative link, so it's listed in the prefix's record
    ([Packing](prefix.md#packing)), and its link made each time Wine's session
    opens, at build and at launch, and removed when it closes. Exactly:
at build, it replaces only the letter's blocked
    link (or one to its own path a crash left); the letter is blocked again
    when it's removed, as when any drive is.

  The `drives` state is kept at build only: `D:\…` paths resolve through
  it ([Windows paths](#windows-paths)), the record's Mac paths come from
  it, and a build's session places them from it while it's open.
- **In a `LAUNCH` block, it lasts for the rest of the launch**, and it's
  how a kept store becomes a drive, as a build never reaches one
  ([wrapp/stores.md](../../wrapp/stores.md)). It writes the registry,
  so it's placed only while nothing of Wine's is alive.
- **A store as a drive** is a relative link too: a store's
  folder is at a fixed depth under the home folder
  ([wrapp/stores.md § "Where each lives"](../../wrapp/stores.md#where-each-lives)),
  so a link from the attached image reaches it, as a store's lock link
  does.
- **It links, and never copies**. A folder that's there on the Mac that
  opens the app is the author's to choose, as a `RUN` of a path of the
  Mac's is. One that isn't there when the session opens leaves the drive
  empty, and the launch log says so.
- **A kept store as its folder in a build** fails the plan, as any
  `store://` path of one does. A path of the Mac's the build may not read
  is left out while Wine runs at build, and a launch makes it.
- **`--seed=<folder>`** fills an empty store from a folder in the app the
  first time.
- **`--label` and `--serial`** write the drive's `.windows-label` and
  `.windows-serial` at its root, which Wine reads for a drive that isn't
  a device: the label as given, and the serial as eight upper-case hex
  digits, each with no line break. Where the folder can't be written when the drive is set up (a
  path of the Mac's, or a store at build), the plan fails, naming the
  option.
- **Its folder is an [any path](../../glossary.md#any-path)**: relative, in
  the app; absolute, the Mac's; or a scheme's.
- **A drive is named by its letter**, so it returns no handle. One for some
  steps only is a mount, which is a handle already.
- **Exactly, at build**: the letter is one of
  `d` to `y` (`c` is the prefix's, `z` blocked), either case. The folder is
  read by its form. A Windows path (`C:\…`) is in the prefix, and a path
  starting `/` is the Mac's. One with a scheme other than `wine://` is
  refused at build (a store as a drive is a launch's, kept or not). Any
  other is a path in the app, from `Contents/`. It needs `WINE::INSTALL`
  and the prefix `created`, and nothing of Wine's alive (`wine-alive`), as
  it writes the registry. Its step places the link and the registry type
  and writes `--label` and `--serial` into a folder in the app. The
  `drives` state maps the letter to the folder as `D:\…` resolves it (the
  path in the app, or the Mac's path). A drive at a path of the Mac's
  is also kept in the module's state `mac-drives`, which packing writes
  into the record. A drive at a path of the Mac's is made each time a
  session opens at build too, reaching only what the step's sandbox lets
  Wine read, so one the build may not read is empty. `--seed` in a build
  fails the plan, as it's a launch's.
- **Exactly, at launch**: the letter is one of `a`,
  `b` or `d` to `y` (`a` and `b`, which a build blocks as any other,
  for a game that wants its saves on a floppy's letter, as Webmaster's on
  `A:`). The letter isn't one the record lists as a drive at a path of
  the Mac's, nor one another of the launch's drives holds now, which fails
  the step.
  One the build gave the prefix (in the image) is
  replaced for the launch. The folder is read by its form, as at build: a Windows path on
  `C:` is in the attached image; a path starting `/` is the Mac's; a
  `store://` path is a store's folder, any store, a kept one included; any
  other is a path in the app. It's linked as a relative link from the
  attached image wherever it can be (a store's folder, the app through
  the `app` link) and by its path otherwise, with its registry type, and
  kept in the session's record, which removes it when the session closes
  at the launch's end. It's placed only while none of Wine's processes
  runs, or it fails the step. `--seed=<folder>`, a folder in the app or a
  Windows path in the attached image, copies that folder's contents into
  the drive's folder when it's a store's folder and empty, and fails the
  plan for any other folder. `--label` and `--serial` are written into a
  store's folder; for a folder in the app or the image they fail the plan,
  as the app is signed and the image's writes are the shadow's, and for a
  path of the Mac's as at build.

### A drive for some steps

The [mount type](../../glossary.md#mount-type) `wine::drive` is a drive for as
long as the mount lasts, by a `RUN --mount` or a `MOUNT … AS <name>`:

```wrapp
RUN --mount=type=wine::drive,letter=d,cdrom,source=${input.disc-1},source=${input.disc-2} \
    wine 'D:\setup.exe' /s

MOUNT type=wine::drive,letter=y,path=SharedSupport/her-download AS lent-y
RUN wine 'Y:\setup.exe'
UNMOUNT lent-y
```

| Setting | Is |
| --- | --- |
| `letter` | The drive's letter |
| `source` | A folder of the Mac's, a stage's or a store's (a `host-relative-path`, never a URL), cloned in as a `bind` mount's is. Several are merged into one drive, the first given winning where two have the same path |
| `path` | A folder already in the tree, instead of `source` (an installer that can't use `\\?\unix\` paths, lent a letter) |
| `cdrom` | `true` for a CD-ROM drive |
| `label`, `serial` | As `WINE::DRIVE`'s `--label` and `--serial` |
| `seed` | At launch, a folder in the app that fills an empty store the first time |

- **It writes the registry**, so it's placed and removed only while
  nothing of Wine's is alive: checked when planned at build, its removal
  where it's removed (its `UNMOUNT`, or its stage's end), and failing the step at launch.
- **At launch**, its `source=` may be any store, a kept one included.
  Exactly: a launch can't clone into the signed
  app, so at launch it takes one `source` (a store's folder, any store,
  a folder in the app or a path of the Mac's), or `path` (a folder in the
  app). It links the drive to it as `WINE::DRIVE` at launch does, with
  its registry type. Several `source`s fail the plan. `seed` fills an
  empty store's folder from a folder in the app the first time, as
  `WINE::DRIVE --seed` does. `label` and `serial` are written into a
  store's folder only. Its letter is never one the record lists, nor one
  another of the launch's drives holds now. It's
  placed and removed only while none of Wine's processes runs, failing the
  step otherwise, and its removal leaves the letter as the image has it.
- **Exactly, at build**: exactly one of `source`
  and `path` is given. Each `source` is a `bind` mount of the step's own,
  at `SharedSupport/.wine-drives/<letter>-<n>`. Its place step merges
  them into `SharedSupport/.wine-drives/<letter>` (clones, the first given
  winning), writes `label` and `serial` there, and links the drive to it
  through the `app` link. A `path` is linked as it is, through the `app`
  link, and given the label and serial. Its remove step removes the link
  (the letter blocked again, as `WINE::PREFIX --create` left it), the
  registry type and the merged folder; for `path`, the `.windows-label`
  and `.windows-serial` it wrote into the folder are removed, and any the
  folder had before put back. Its `writes` are the
  drive's link and its folder under `.wine-drives` (where a `path`'s own
  label and serial are kept meanwhile), not the registry's files,
  which two drives on one step both change. `seed` at build fails the
  plan. Its letter is never one the prefix has already: `c` and `z` fail the plan, as `WINE::DRIVE`'s do, and so does
  a letter in the `drives` or `mac-drives` state, as removing the mount
  would remove that drive.

### Discs

Every disc a game has is an [input](../../glossary.md#input), a folder the
caller copied from the disc before the build started
([INPUT § "Giving one"](../../wrapp/instructions/input.md#giving-one)):
`INPUT disc-1 --kind=host-relative-path`, one for each disc. A build never
asks for one.

- **For an installer**, the discs are a `wine::drive` mount on its step,
  read straight from the inputs and kept nowhere, merged into one drive so
  an installer that asks for disc 2 in the same drive finds it.
- **For a game that reads its disc at launch**, each is `ADD`ed into the
  app and made a drive with `WINE::DRIVE`. It's a drive each, or one merged
  drive, as `ADD` merges a folder into one that's there, the later
  replacing the earlier (so the disc whose files should win is added
  last):

  ```wrapp
  ADD ${input.disc-2} "C:\discs"
  ADD ${input.disc-1} "C:\discs"
  WINE::DRIVE d "C:\discs" --cdrom
  ```

- **A disc's label and serial**, which some games check, come with the
  caller's copy: a caller that copies a disc writes `.windows-label` and
  `.windows-serial` at the copy's root, and `ADD` carries them.
  `--label` and `--serial` set them otherwise.

## Links

The mount type `wine::link` puts a folder in place of a folder or files in
the prefix, so what a program writes there goes to a store:

```wrapp
STORE saves --key=com.example.iji.saves
STORE iji-files --key=com.example.iji.files

LAUNCH
  RUN --mount=type=wine::link,source=store://saves,target="C:\users\wrappa\Documents" \
      --mount=type=wine::link,source=store://iji-files,target="C:\Iji\*.ini" \
      --mount=type=wine::link,source=store://iji-files,target="C:\Iji\*.sav" \
      wine C:\Iji\Iji.exe
END
```

- **`source=`** is a store's folder (`store://saves`, or a folder in one,
  `store://sign-in/config`), which the link writes to, or a folder in the
  app. Exactly: a folder in the app is never written
  to by the link itself: what a program writes in place of the link isn't
  collected into it, and stays where the program wrote it. Nothing stops a
  program writing through a folder link into the linked folder, though,
  which at build is in the tree the step may write.
- **`target=`** is a Windows path, taken as text and resolved by the
  handler when the link is placed, against the prefix in the tree at build
  and the attached image at launch. It may exist, as the type replaces its
  target: wrappa sets the folder aside while the link is in place, and
  puts it back after
  ([extensions/extension-points.md § "REGISTER MOUNT-TYPE"](../../extensions/extension-points.md#register-mount-type)).
- **A folder link** replaces the folder with a link to the store. What was
  in the folder seeds an empty store the first time, so defaults the build
  put there aren't lost.
- **A file-pattern link** (`target="C:\Iji\*.ini"`) links each matching
  file in the folder into the store. A pattern is the last segment only. A
  link can't catch a file the program makes new in the folder, so when the
  session closes, new files that match are moved into the store and
  linked; after a crash, the next launch does it first, from what the
  shadow kept. Exactly: a
  matching file in the folder seeds the store when the store has no file
  of that name, and otherwise the store's copy always wins, dates never
  compared. Each matching file the store holds is linked, whether or not
  the folder had one. At close, a matching file that isn't a link (one
  the program made, or wrote over its link) replaces the store's copy, as
  it's the newest the program saved. Names match without case: the
  build's `IJI.INI` and the store's `iji.ini` are one file, kept under the
  store's name, as the store's copy wins.
- **A folder a program put in place of a folder link** (removing the link
  and writing a folder of its own) holds what it saved newest. At close,
  and after a crash, its contents go into the store, each replacing the
  store's copy of that name, as a file written afresh does, and the folder
  the build had is put back.
- **A person's file is never overwritten by the build's**: a link is recorded before it's placed, so
  one that fails partway is cleaned up, and recorded as being removed
  before what it set aside is put back. Nothing is collected from a link
  being placed or removed, as what's in its folder then is the build's.
  The session's record is saved after each step, so a close killed at
  any point leaves the next launch what's left to do.
- **At build**, a link takes a cache or session store, as a build never
  reaches a kept store, so the person's saves are linked at launch only.
  Exactly: its target is set aside by the module's library, as at launch,
  rather than by wrappa's `set-aside`, so a file-pattern target, which is
  several files, is set aside the same way. The target is set aside into
  `SharedSupport/.wine-mounts/<id>/`, beside the record of the link
  (`<id>` the first 16 hex digits of the SHA-256 of its source and
  target).
  It needs the prefix `created`. Its remove step collects what the program
  wrote, removes the links and puts back what was set aside. Its `writes`
  is that folder.
- **At launch**, a link is made in the attached image, so it writes to
  the shadow, never the app, and it's made again at every launch.
  Exactly: its `source` is a store's folder, any
  store, a kept one included, or a folder in the app. It's placed through
  the session's record, so a crash's link is recovered at the next
  launch, and its removal (its `UNMOUNT`, or the launch's end) collects
  what the program wrote, removes it, and puts back what it set aside in
  the image.
- **A link may be placed while a Wine program runs**, which sees it from
  then on.

### The module's own links

Unless turned off, Wine's session links `C:\windows\temp` and the user's
`Temp` folder: at launch, to the module's `temp` store, which can be
wiped; at build, to a temporary folder of the session's own, removed when
it closes, so an installer's temp files never reach a layer. Each goes to
a folder of its own there, `windows` and `user`, and neither is seeded.

At build, that folder is
`SharedSupport/.wine-session/temp`, in the tree, as a step's sandbox
writes only its tree. A session opens before a Wine `RUN`'s desktop when
no server is alive, and before a started `wineserver`. It closes once
Wine is shut down after the `RUN`, or at the server's `STOP`, or once the
server has ended by itself and Wine's processes are gone. Its record
is `SharedSupport/.wine-session`, removed with it when it closes, so it's
never in a layer, as no layer is kept while a server lives and a `RUN`'s
own session closes before its step ends.

These, and the links of drives at a path of the Mac's, are the
session's: made when it opens and removed when it closes. At launch, so
is the `app` link beside the attached image ([Drives](#drives)). At
build, a link out of the tree is allowed while
it's open, as a mount's is, as it's gone before any layer is kept
([cli.md § "Signing"](../../cli.md#signing)); a store one reaches is
declared in the runner's `stores` need.
