# Wine: paths, drives and links

How a Windows path is a path in the app with the [wine module](../wine.md), and
what puts folders and files in a program's reach: drives, discs, and links to
stores.

## Windows paths

`wine://C:\…`, short form `C:\…` (any drive letter), is a
[path scheme](../../glossary.md#path-scheme)
([wrapp/paths.md](../../wrapp/paths.md)):

```wrapp
ADD putty.exe "C:\Program Files\PuTTY\putty.exe"   # into the prefix, in the tree
WINE::DRIVE d "C:\discs"
RUN wine 'D:\setup.exe'                            # C:\discs\setup.exe
```

- **In a build, it resolves to the prefix in the tree** when planned:
  `C:\Program Files\Notepad++` is
  `SharedSupport/wine-prefix/drive_c/Program Files/Notepad++`. Another
  letter resolves through the drive a `WINE::DRIVE` made, from the statement
  after it.
- **It's a path in the app, so it's taken only where one is**
  ([extensions/extension-points.md § "Resolving"](../../extensions/extension-points.md#resolving)).
  Where something is read from (`ADD`'s source, a `bind` mount's
  `--source`), it fails the plan rather than being read as a file of the
  Mac's. A file already in the prefix is copied with `RUN cp`. One in
  another stage's prefix is read with
  `stage://<stage>/SharedSupport/wine-prefix/drive_c/…`.
- **In a `LAUNCH` block, only the module's own slots take one**: the runner's
  command, its `--clear` and `--clean-exit-log`, `wine::link`'s `--target`, and
  `WINE::DRIVE`'s folder and `--seed`.
  A launch is planned at build but runs when the prefix is the attached
  image, so they take the path as text and resolve it when it's used.
- **It never leads out of its drive**: `C:\..\..\Users` is refused.

<details>
<summary>Full rules: letters, separators, <code>..</code>, and a packed prefix</summary>

- **The short form** is any letter, `:` and `\` (or `/`). `\` and `/` are both
  separators, and the letter is in either case.
- **A letter with no drive**, neither `C` nor one a `WINE::DRIVE` gave, fails
  the plan, naming it and saying to add it with `WINE::DRIVE`.
- **A letter whose drive is a folder of the Mac's** is read from as that
  folder.
- **A trailing `\` or `/` is kept**, as a `/` on the path it resolves to, so a
  path written as a folder is one where it's used: `ADD putty.exe "C:\Tools\"`
  puts `putty.exe` in `C:\Tools`.
- **`.` and `..` are worked out within the path.** One whose `..` climbs above
  its drive's root is refused. That fails the plan where the path is known when
  planned, and the step otherwise. It holds for every Windows path the module
  takes: a `wine://` path, `WINE::DRIVE`'s folder, `WINE::DXVK --into`,
  `wine::link`'s `target` and a Windows program a `RUN` names.
- **Once the prefix is packed**, a path into its folder fails the plan, naming
  the statement whose `WINE::PREFIX --pack` packed it, or "the build's end".
  That's `C:\…`, and another letter whose drive's folder is in the prefix. A
  letter whose folder is elsewhere in the app resolves as before.
- **In a `LAUNCH`, anywhere but the module's own slots**, the scheme fails the
  plan once the prefix is packed.
- **It needs no `WINE::INSTALL` before it.** `ADD setup.exe "C:\setup.exe"`
  ahead of `WINE::PREFIX --create` makes the prefix's folder.

</details>

<details>
<summary>Errors</summary>

| Check id | When |
| --- | --- |
| [`wrong-kind`](../../check-ids.md#wrong-kind) | A Windows path in the app where something is read from, at the top level or in a stage |
| [`prefix-not-created`](../../check-ids.md#prefix-not-created) | A path into the prefix once it's packed |

</details>

## Drives

A drive gives a folder a letter in the prefix. Its folder may be anywhere: in
the prefix, elsewhere in the app, a path of the Mac's, or a store.

```wrapp
WINE::DRIVE <letter> <folder> [--cdrom] [--seed=<folder>] [--label=<text>] [--serial=<hex>]
```

```wrapp
WINE::DRIVE d "C:\discs\disc-1" --cdrom           # in the prefix, packed into the image
WINE::DRIVE d SharedSupport/discs/disc-1 --cdrom   # elsewhere in the app
WINE::DRIVE d /Volumes/GAME --cdrom                # the Mac's: the author's lookout
LAUNCH
  WINE::DRIVE a store://saves --seed="C:\floppy"   # a kept store, for each launch
  RUN wine 'C:\Game\game.exe'
END
```

| Option | Does |
| --- | --- |
| `--cdrom` | Makes it a CD-ROM drive |
| `--label=<text>`, `--serial=<hex>` | Give it a volume label and serial, by writing `.windows-label` and `.windows-serial` at the folder's root |
| `--seed=<folder>` | At launch, fills an empty store from a folder in the app the first time |

- **In a build, it's kept**, packed into the image with the prefix.
- **In a `LAUNCH` block, it lasts for the rest of the launch**, and it's
  how a kept store becomes a drive, as a build never reaches one
  ([wrapp/stores.md](../../wrapp/stores.md)).
- **It links, and never copies.** Its folder is an
  [any path](../../glossary.md#any-path): relative, in the app; absolute, the
  Mac's; or a scheme's.
- **A drive in the app follows it wherever it's moved**, and the app holds no
  link out of itself.
- **A path of the Mac's** (`/Volumes/GAME`) is linked each time Wine's session
  opens, at build and at launch, and removed when it closes. A folder that's
  there on the Mac that opens the app is the author's to choose, as a
  `RUN` of a path of the Mac's is. One that isn't there leaves the drive empty,
  and the launch log says so.
- **It writes the registry**, so it's placed only while nothing of Wine's is
  alive.
- **A drive is named by its letter**, so it returns no handle. One for some
  steps only is a mount, which is a handle already
  ([A drive for some steps](#a-drive-for-some-steps)).

<details>
<summary>Full rules: a drive in a build</summary>

- **The letter** is one of `d` to `y`, in either case. `c` is the prefix's, and
  `z` is blocked.
- **The folder is read by its form.** A Windows path (`C:\…`) is in the prefix.
  A path starting `/` is the Mac's. One with any other scheme is refused, so
  a store, kept or not, is a drive only at launch. Anything else is a path in
  the app, from `Contents/`.
- **It needs** `WINE::INSTALL` and the prefix `created` before it, and nothing
  of Wine's alive.
- **`D:\…` resolves through it** from the statement after it
  ([Windows paths](#windows-paths)).
- **A path of the Mac's the build may not read** is an empty drive while Wine
  runs at build. A launch reads it.
- **`--label` and `--serial`** are written into a folder in the app: the label
  as given, and the serial as eight upper-case hex digits. For a path of
  the Mac's they fail the plan, naming the option, as the folder can't be
  written.
- **`--seed`** fails the plan, as it's a launch's.

</details>

<details>
<summary>Full rules: a drive at launch</summary>

- **The letter** is one of `a`, `b` or `d` to `y`. `a` and `b` are for a game
  that wants its saves on a floppy's letter. A letter of the build's drive at
  a path of the Mac's, or one another of the launch's drives holds, fails the
  step. Any other drive the build gave the prefix is replaced for the launch.
- **The folder is read by its form**, as at build. A Windows path on `C:` is in
  the attached image. A `store://` path is a folder of any store, a kept one
  included.
- **It's placed only while none of Wine's processes runs**, or the step
  fails. It's removed when the session closes, at the launch's end.
- **`--seed=<folder>`** is a folder in the app, or a Windows path in the
  attached image. Its contents are copied into the drive's folder when that's a
  store's and empty. For a drive at any other folder, it fails the plan.
- **`--label` and `--serial`** are written into a store's folder. For any other
  they fail the plan: the app is signed, the image's writes are the
  shadow's, and a path of the Mac's isn't the app's to write.

</details>

<details>
<summary>Errors</summary>

| Check id | When |
| --- | --- |
| [`wine-not-installed`](../../check-ids.md#wine-not-installed) | A `WINE::DRIVE` in a build with no `WINE::INSTALL` before it |
| [`prefix-not-created`](../../check-ids.md#prefix-not-created) | One in a build while the prefix isn't `created` |
| [`wine-alive`](../../check-ids.md#wine-alive) | One in a build while a Wine process is alive |

</details>

### A drive for some steps

The [mount type](../../glossary.md#mount-type) `wine::drive` is a drive for as
long as the mount lasts, by a `MOUNT` in a `RUN`'s `WITH` or a `MOUNT … AS <name>`:

```wrapp
RUN
  wine 'D:\setup.exe' /s
WITH
  MOUNT wine::drive --letter=d --cdrom --source=${input.disc-1} --source=${input.disc-2}
END

MOUNT wine::drive --letter=y --path=SharedSupport/installer AS lent-y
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
  nothing of Wine's is alive. A build checks that when it's planned, the
  removal where it's removed (its `UNMOUNT`, or its stage's end). At launch,
  it fails the step.
- **It leaves nothing behind**: its letter, and the label and serial it wrote
  into a `path`, are put back as they were.
- **Its letter is never one the prefix has already.** In a build, `c`, `z` and
  a letter a `WINE::DRIVE` gave fail the plan, as removing the mount would
  remove that drive.

<details>
<summary>Full rules: its sources, in a build and at launch</summary>

- **Exactly one of `source` and `path`** is given.
- **In a build**, `seed` fails the plan.
- **At launch, it takes one `source`**, as a launch can't merge folders into
  the signed app: a folder of any store, a kept one included, a folder in the
  app or a path of the Mac's. Several fail the plan. `path` is a folder in the
  app.
- **At launch, `seed`** fills a store's empty folder from a folder in the app
  the first time, and `label` and `serial` are written into a store's folder
  only.
- **At launch, its letter** can't be that of the build's drive at a path of the
  Mac's, nor one another of the launch's drives holds. Its removal leaves the
  letter as the image has it.

</details>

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
  drive. Each disc's folder written ending in `/` adds what's in it, merged
  into the folder there, the later replacing the earlier (so the disc whose
  files should win is added last):

  ```wrapp
  ADD ${input.disc-2}/ "C:\discs"
  ADD ${input.disc-1}/ "C:\discs"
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
STORE saves --key=com.example.game.saves
STORE game-files --key=com.example.game.files

LAUNCH
  RUN
    wine C:\Game\game.exe
  WITH
    MOUNT wine::link --source=store://saves --target="C:\users\wrappa\Documents"
    MOUNT wine::link --source=store://game-files --target="C:\Game\*.ini"
    MOUNT wine::link --source=store://game-files --target="C:\Game\*.sav"
  END
END
```

- **`--source`** is a store's folder (`store://saves`, or a folder in one,
  `store://sign-in/config`), which the link writes to, or a folder in the
  app.
- **`--target`** is a Windows path, taken as text and resolved when the link is
  placed. It may exist: it's set aside while the link is in place, and put
  back after.
- **A folder link** replaces the folder with a link to the store. What was
  in the folder seeds an empty store the first time, so defaults the build
  put there aren't lost.
- **A file-pattern link** (`--target="C:\Game\*.ini"`) links each matching
  file in the folder into the store. A pattern is the last segment only.
  New files that match are moved into the store when the link is removed: at
  its step's end, its `UNMOUNT`, or the launch's end.
- **The store's copy always wins** over the build's, whatever their dates, so a
  person's file is never overwritten by the build's.
- **At build, a link takes a cache or session store**, as a build never
  reaches a kept one, so the person's saves are linked at launch only. It
  needs the prefix `created`.
- **At launch, it takes any store**, or a folder in the app. It's made again at
  every launch, in the attached image, never the app.
- **A link may be placed while a Wine program runs**, which sees it from
  then on.
- **After a launch that's killed**, what its close would have collected, or was
  partway through, is finished at the next launch
  ([At launch](prefix.md#at-launch)).

<details>
<summary>Full rules: what's collected into the store, and which copy wins</summary>

- **As a file-pattern link is placed**, a matching file in the folder seeds the
  store when the store has no file of that name. Each matching file the store
  holds is linked, whether or not the folder had one.
- **As the link is removed, a matching file that isn't a link** (one the program made, or
  wrote over its link) replaces the store's copy, as it's the newest the
  program saved.
- **Names match without case**: the build's `GAME.INI` and the store's
  `game.ini` are one file, kept under the store's name.
- **A folder a program put in place of a folder link**, having removed the link,
  holds what it saved newest. As the link is removed, its contents go into the store, each
  replacing the store's copy of that name, and the folder the build had is put
  back.
- **Nothing is collected into a folder in the app.** What a program writes in
  place of the link stays where it wrote it. A program can still write through
  a folder link into the linked folder, which at build is in the tree the step
  may write.

</details>

### The module's own links

Wine's session links `C:\windows\temp` and the user's
`Temp` folder. At launch they go to the module's `temp` store, which can be
wiped. At build they go to a temporary folder of the session's own, removed
when it closes, so an installer's temporary files never reach a
[layer](../../glossary.md#layer). Each goes to a folder of its own there,
`windows` and `user`, and neither is seeded.
