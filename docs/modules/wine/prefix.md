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
`SharedSupport/wine-prefix`. Steps, layers and `C:\` paths work on it as on
any folder, and a Mac program can edit it by its path. At the build's end
it's packed into a disk image
([The prefix in a disk image](#the-prefix-in-a-disk-image)).

| Form | Does | Sets the `prefix` variable to |
| --- | --- | --- |
| `--create` | Makes the prefix | `created` |
| `--pack` | Packs it into a disk image at once, rather than at the build's end | `packed` |
| `--unpack` | Turns a packed prefix back into a folder, for a build `FROM` an older app | `created` |
| `--delete` | Removes it, for a build that needs Wine only to run an installer | `none` |

The variable is `none` before any of them.

**`--create`** makes a 64-bit (WoW64) prefix with Wine's own `wineboot`,
which installs the Mono and Gecko that come with the build of Wine. Then:

- **It sets defaults in the registry**, which an `EDIT --registry` after it
  can change back:

  | Key | Value | So that |
  | --- | --- | --- |
  | `HKCU\Software\Wine\X11 Driver` | `EmulateModeset`=`"Y"` | A program changing the display's mode never changes the Mac's |
  | `HKCU\Software\Wine\WineDbg` | `ShowCrashDialog`=`dword:0` | A crash shows no dialog |
  | `HKCU\Software\Wine\DllOverrides` | `winemenubuilder.exe`=`""` | Wine makes no Mac shortcuts for a program's own |

- **It leaves only `C:`.** Every other letter, `Z:` included, is blocked, so
  Wine can't give a mounted Mac disk one.
- **It links nothing out of the app**, as such a link fails the build
  ([cli/build.md § "Signing"](../../cli/build.md#signing)). A profile's folder that Wine
  would link to the Mac's home, such as `Documents`, is an empty folder.
- **It makes `SharedSupport/app`**, a link to the app's `Contents/` that
  drives go through. Anything already at that path is replaced.
- **It has the build's end pack the prefix**, if it's still `created` then,
  so the `.wap` file needn't. A prefix packed or deleted before that isn't
  packed again.

Its layer is keyed on Wine's version.

**Good to know**

- **A later step can't reach into a packed prefix.** One that names a path in
  `C:\` fails, naming the statement that packed it.
- **`--unpack` migrates a prefix of an older format** when the library can,
  and otherwise fails the step, naming both formats. The build's end packs it
  again.
- **A stage the app only copies from needs no `--delete`**: its
  `ON BUILD END` never runs, and its steps stay cached.

<details>
<summary>Errors</summary>

| Check id | When |
| --- | --- |
| [`prefix-not-created`](../../check-ids.md#prefix-not-created) | `--create` of a prefix that's `created` or `packed`, `--pack` or `--delete` of one that isn't `created`, or `--unpack` of one that isn't `packed` |
| [`wine-not-installed`](../../check-ids.md#wine-not-installed) | Any form before a `WINE::INSTALL` |
| [`wine-alive`](../../check-ids.md#wine-alive) | `--pack`, `--unpack` or `--delete` while a Wine process is alive, naming its `RUN --detach` |

Exactly one form is given, or the plan fails. That's checked for each use,
where it's planned, by `lint` too.

</details>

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
(`cnc_ddraw`) on the prefix. It needs `WINE::INSTALL` and the prefix
`created` before it, as a Wine `RUN` does.

- **The script is pinned**: by default it's the Winetricks project's
  own, at a commit of 2026-12-22, by its URL and SHA-256. `--script` and `--checksum`,
  given together, name another, such as a fork's.
- **wrappa makes every download** winetricks asks for, and keeps it in the
  download cache; the process itself has no network. One is allowed when its
  line in the script gives its SHA-256, or by `--allow-net-req`. A download
  that's refused or fails fails the step, naming it
  ([extensions/protocol/needs.md § "`download`"](../../extensions/protocol/needs.md#download-getting-a-file)).
- **It runs as a Wine `RUN`'s program does**: with Wine's environment, in the
  step's sandbox, waiting for what the verb leaves running
  ([Running programs](running-programs.md#running-programs)).
- **The verb runs unattended** (winetricks' `-q`), so it never asks anything.
- **`cabextract`**, which many verbs need, is a pinned build the step
  downloads from `ghcr.io`. Neither it nor the script ends up in the app.
- **It's cached** on the verb and the script's checksum, as a `RUN` is on
  its text.

## The prefix in a disk image

Nothing a program writes may go into the signed app. So at the build's end
the prefix is packed into a disk image, and at launch it's attached with a
shadow file, which takes every write: a safety net for whatever no link or
layer catches.

### Packing

Packing turns the prefix's folder into a compressed, read-only disk image,
`SharedSupport/wine-prefix.dmg`. The build's end does it, or
`WINE::PREFIX --pack`.

- **It removes what belongs to the Mac that builds**: Wine's per-session and
  per-Mac registry keys, such as the builder's fonts and `/Users/<name>` paths,
  the host name and `MachineGuid`
  ([Per-session and per-Mac keys](registry.md#per-session-and-per-mac-keys)).
- **It empties the scratch folders** (`windows\temp`, the user's `Temp` and
  `users\wrappa\AppData\Local\Temp`), leaving each folder there.
- **The volume is 64 GB and case-insensitive**, as Windows is. The image is
  only as big as what it holds, and the rest is room for what programs write
  at launch.
- **A record goes beside the image**: its format, Wine's version and features
  ([Versions and their features](../wine.md#versions-and-their-features)), the
  image's hash and the drives at a path of the Mac's
  ([Drives](drives-and-links.md#drives)). The app's signature covers the image
  and the record.

**A record of another format, or none, is refused** when the prefix is
opened, naming both formats, unless the library can migrate it. A prefix is
migrated once for each shadow at launch, or by `--unpack`. The library
reads one format, the first, so there's nothing yet to migrate from.

### At launch

A launch opens Wine's [session](../../glossary.md#wine-session) when a step
first needs the prefix, and closes it once nothing does.

```wrapp
LAUNCH
  MOUNT wine::link --source=store://saves --target="C:\users\wrappa\Documents"
  RUN --detach wineserver --foreground --persistent AS wine
  RUN --graphics=direct-draw wine 'C:\Program Files (x86)\Game\Game.exe'
END
```

- **What opens it** is a Wine `RUN`, a `wine::link`,
  `wine::registry` or `wine::drive` mount, or a `WINE::DRIVE`. The next of them
  finds it open. **A launch with none of these never attaches the image or
  asks for Rosetta.**
- **Opening it requires Rosetta first**, as a launch's `ROSETTA::REQUIRE`
  does ([rosetta.md](../rosetta.md)). Then it attaches the image with the
  person's [shadow](#shadows). The mount point is fixed for each app,
  `~/Library/Caches/wrappa/wine/<app id>/prefix`, so the Mac paths Wine writes
  stay the same between launches. Last come the
  [module's own links](drives-and-links.md#the-modules-own-links), the
  drives at a path of the Mac's, and `MachineGuid`'s
  [layer](registry.md#registry-layers).
- **A second launch of the app waits** for the first: the `prefix-data`
  store's lock is taken before the launch's first step.
- **Registry changes are saved while Wine runs**: each time Wine writes its
  registry files, what a layer owns goes to the layer's store.
- **Closing it** shuts Wine down, splits the registry into its layers, collects
  the files its links keep, removes the links and drives, and detaches the
  image. None of that is done while any of Wine's processes runs: closing
  then is refused, naming them.

**A launch that was killed is recovered at the next one**, before anything
else. Programs it left are ended, its registry changes are split into their
layers, the new files in its links' folders are collected, and its links and
drives are removed.

**What can't be recovered is dropped**, and the launch log says so. The
registry changes not yet split and the files not yet collected then never
reach their stores. They're left where they are, in the killed launch's
[shadow](#shadows), which the app no longer uses once it's rebuilt or updated.
It happens when:

- the app was rebuilt or updated in place after the kill;
- its `prefix-data` store was removed;
- the image can't be attached again;
- recovering fails twice.

<details>
<summary>Full rules: when the session closes, and what a failure leaves</summary>

- **It's closed at whichever of these comes last**: the end of a Wine `RUN`
  beside no started server, once Wine is shut down after its program; a started
  server's `STOP`, or its end by itself; the removal of the module's last
  mount.
- **A `WINE::DRIVE` in a `LAUNCH` needs it until the launch's end**, and so
  does a mount still in place.
- **At the launch's end, whatever is still open is closed**, once the
  launch's processes have been stopped and its mounts removed. That holds
  whether the launch ended by itself, by a failure or by a quit.
- **An open that fails partway** closes what it opened, as best it can. What
  can't be undone is left for the next launch to recover.
- **A close that fails** leaves the session closed to the launch. The next
  step that needs the prefix opens it afresh, recovering what was left.
- **A split that fails**, one of Wine's three files being missing, is logged,
  and the layers keep what they had. The next launch tries it again.

</details>

### Shadows

**A shadow only works with the image it was made against**: it's a record
of changed blocks.

- **It's named by the image's hash**, read from the prefix's record
  ([Packing](#packing)), and a new image starts a new one.
  What ends a shadow is the image changing, not the app being rebuilt: a
  rebuild whose packing is restored from the
  [layer cache](../../building/what-builds-keep.md#layers) keeps the same image, and the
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
([cli/module.md § "wrappa module"](../../cli/module.md)):

```text
wrappa module wine audit ~/Applications/Notepad++.app
wrappa module wine shadows ~/Applications/Notepad++.app
wrappa module wine shadows ~/Applications/Notepad++.app --remove=4c13…
```

- **`audit <app>`** lists what the app's shadow changes from its image,
  files and registry values. Run after playing, saving and changing a
  setting, it shows a porter what to give a link or a layer.
- **`shadows <app>`** lists the app's shadows on this Mac, each with its
  image's hash, its size, and whether that image is in an app here.
  `--remove=<hash>` removes one.
- **They run unsandboxed**, as any tool does, and are the library's
  functions, which a caller's own tools can call too. The library is
  given the `prefix-data` store's folder and holds no lock: the module's
  tools find the store and take its lock themselves, as a caller's would.

`<app>` is the app's path. Its bundle id says where its `prefix-data` store
is ([Its stores](../wine.md#its-stores)), in the home folder `HOME` names. `HOME`
must be an absolute path, or the tool fails. An app with no prefix, or whose
store has never been made, has no shadows: `shadows` lists none, and `audit`
fails, saying the app hasn't been opened.

<details>
<summary>Full rules: what <code>shadows</code> returns and removes</summary>

- **It returns a list**, sorted by hash, of `{"hash": "<image hash>",
  "size": <bytes>, "path": "<shadow>", "in-app": <bool>,
  "attached": <bool>}`.
- **`in-app`** is true when the hash is the image of the app given, or of
  another copy of it Launch Services knows by its bundle id.
- **`attached`** is true when the app's session has the image attached with
  that shadow now.
- **`--remove=<hash>`** removes that one, then returns the list without it. It
  fails, naming the hash, when there's no such shadow or it's `attached`. It
  removes nothing while an image is attached at the app's mount point: one a
  killed launch left may still have its shadow open.

</details>

<details>
<summary>Full rules: what <code>audit</code> compares and returns</summary>

- **It returns** `{"files": [{"path": "<path in the prefix>",
  "change": "added" | "changed" | "removed"}], "registry": [{"key":
  "<key>", "value": "<name>", "change": …}]}`, each list sorted. A
  `registry` entry has no `value` for a key added or removed whole.
- **A file is compared** by its type, size and contents, its `path` from the
  prefix's root (`drive_c/…`). The three `.reg` files are compared by key and
  value instead. The volume's own files (`.fseventsd`, `.Spotlight-V100`,
  `.Trashes`, `.metadata_never_index`) and a migration's
  `.wine-prefix-format` are left out.
- **The person's shadow is never written**: a copy of it is compared with the
  image.
- **It fails at once while the image is attached** at the app's mount point,
  by a launch that's open or was killed, saying so. It never touches a
  launch's attachment, and leaves nothing attached itself.

</details>

<details>
<summary>Full rules: the store's lock</summary>

- **`--remove` and `audit` try the `prefix-data` store's lock once.** They
  fail at once when it's held (the app is open, or a build is using the store),
  naming its holder, rather than waiting for an app to quit.
- **They never go ahead without it**: one that can't be opened, or isn't the
  lock's own file, fails them, saying why. A store never made has nothing in it
  to lock.
- **Plain `shadows` takes none**, as it only reads, and makes nothing.

</details>
