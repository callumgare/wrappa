# Wine: the registry

Editing the Windows registry with the [wine module](../wine.md), keeping parts
of it in stores as layers, and the keys that are made anew for each session or
Mac.

## Editing the registry

An [editor](../../glossary.md#editor) for `EDIT`, whose default target is the
prefix, so an `EDIT` names none:

```wrapp
EDIT --registry="HKCU\Software\Wine\AppDefaults\Game.exe\DllOverrides\comdlg32=native,builtin"
EDIT --registry-remove="HKCU\Software\Notepad++\LastRun"
EDIT --registry-remove="HKCU\Software\Notepad++\Cache\"
EDIT --registry-import=assets/settings.reg
```

- **`--registry=<key>\<name>=<data>`** is split at the last `\` before the
  first `=`: the key, then the value's name (`@` for the key's default),
  then its data, plain text for a string, and `.reg`'s prefixes (`dword:`,
  `hex:`) for the rest.
- **`--registry-remove=<key>\<name>`** removes a value, and `<key>\` the
  whole key. **`--registry-import=<file.reg>`** imports a file.
- **Exactly**:
  - a key starts with its root, `HKCU` or `HKEY_CURRENT_USER` (in
    `user.reg`), `HKLM` or `HKEY_LOCAL_MACHINE` (in `system.reg`),
    `HKU\.Default` or `HKEY_USERS\.Default` (in `userdef.reg`), or `HKCR`
    or `HKEY_CLASSES_ROOT` (`HKLM\Software\Classes`); any other root
    fails the plan, naming it. Keys and value names match without case;
  - `dword:` takes up to eight hex digits, and `hex:` and `hex(<type>):`
    bytes in hex separated by commas, as `.reg` writes them. Data in
    `"…"` is a string, the quotes removed, for a string that starts like
    a prefix (`"dword:1"`); anything else is a string as written;
  - a file imported is `REGEDIT4` or `Windows Registry Editor Version 5.00`
    (UTF-8, or UTF-16 with its byte-order mark), deletions (`[-key]`,
    `"name"=-`) included;
  - removing a value or key that isn't there changes nothing;
  - only what's edited changes: every other key and value, and Wine's own
    lines in the file (its header, a key's time and `#` lines), are written
    back as they were read, though not always byte for byte.
- **With nothing of Wine's alive**, it writes `user.reg` (`HKCU`) and
  `system.reg` (`HKLM`) itself, with no Wine, Rosetta or server. **With a
  Wine process alive**, it runs `wine regedit /S` with a `.reg` file of the
  change, so the running server takes it, and writes it when stopped. The
  plan shows which. Only the server's prefix is edited through regedit: a
  target that's another prefix's folder is written directly, alive or not,
  as the server doesn't hold it.
- **Exactly, at build**: its default target is
  the prefix's folder, `${wine::const.prefix}`
  (`SharedSupport/wine-prefix`); a target named is another prefix's folder
  in the app. It needs `WINE::INSTALL` before it (`wine-not-installed`) and
  the prefix `created` (`prefix-not-created`), as it edits the prefix's
  files. "Alive" is a Wine process in the step's `alive`: a started
  `wineserver`. With none, or with a target other than the prefix, the
  `EDIT` is one execute step, "edit the registry", which writes the files
  with no Wine. With one, and the prefix its target, it's a call,
  `RUN wine regedit /S 'C:\windows\temp\wrappa-registry-<hash>.reg'`.
  The step's work first writes the file there and removes it after, so
  the plan shows the `RUN`. The file has the header `Windows Registry
  Editor Version 5.00` and is in UTF-16 with its byte-order mark, as
  Wine's regedit reads a `REGEDIT4` file in the Windows ANSI code page and
  would garble text that isn't ASCII. It holds the edits in order.
  `<hash>` is the first 16 hex digits of the SHA-256 of the `EDIT`'s
  options as written. `--registry-import`'s file is read as the step's
  own, a path of the Mac's checked as an `ADD`'s source.
  An `EDIT` with the editor's options in a `LAUNCH` is the launch's, not
  built yet.

## Registry layers

Wine reads exactly three files (`system.reg`, `user.reg`, `userdef.reg`)
and writes them back whole. The mount type `wine::registry` layers a
store's `.reg` file over them, for the keys the layer owns:

```wrapp
RUN --mount=type=wine::registry,source=store://settings/registry.reg,owns="HKCU\Software\Game" \
    wine 'C:\Game.exe'

RUN --mount={type: "wine::registry", source: "store://settings/registry.reg", owns: ["HKCU\Software\Game", {key: "HKLM\SYSTEM\MountedDevices", value: "\DosDevices\C:"}]} \
    wine 'C:\Game.exe'
```

- **A layer is a `.reg` file and what it owns.** The file is regedit's
  format (`REGEDIT4`), which can express deletions (`[-key]`,
  `"name"=-`). `owns` is a key, given once for each, or, in the object
  form, a list of keys and `{key, value}`s, for a single value, whose name
  may hold `:` or `,`. Matched without case. Each key's 32-bit view is
  owned too, unless `include-32-bit=false`.
- **Only what matters gets a layer**: a `.wap` file declares the registry it
  cares about (a game's settings, a sign-in) as layers, as it links the
  folders it cares about. Everything else stays where Wine writes it, in
  the prefix's three files, in the shadow, and is dropped with it.
- **The stack**, bottom to top: the prefix's three files as they are (the
  image's, with what earlier launches left in the shadow), then each layer
  in the order placed.
- **Composing**, as a layer is placed, before Wine starts: what it owns is
  cleared, then its keys are written into the three files. So a layer has
  the final say on what it owns. What came from where is recorded.
- **Splitting**, as it's removed after Wine has stopped, and after each of
  Wine's saves (every 30 seconds), for a crash: each difference a layer
  owns goes to the topmost layer that owns it, written under a lock and
  compare-and-set, so two apps sharing a layer don't overwrite each other.
  A difference no layer owns stays in the files. A save found unsplit at
  the next launch is split first. One of Wine's three files that's
  missing, when something was composed into it, refuses the split, naming
  the file: it's never read as Wine having deleted everything in it, and
  the layers keep what they had.
- **Exactly**:
  - **a key owned** owns its subkeys and every value in them; a
    `{key, value}` owns that one value. A key under `<root>\Software\` has
    its 32-bit view under `<root>\Software\Wow6432Node\` (the view of
    `HKLM\Software\Notepad++` is `HKLM\Software\Wow6432Node\Notepad++`);
    any other key has none;
  - **composing writes only what the layer owns** from its file: a key or
    value in the file the layer doesn't own is left out, and the plan's
    or step's log says so. A deletion in the file deletes what it names;
  - **what came from where** is the composed files' owned keys and values
    as they were once every layer was written, kept with the session, so a
    split compares Wine's files with them, not with the layers' files;
  - **a split** writes each difference into the layer's file as `REGEDIT4`:
    a value changed or added is written; a value or key Wine removed is
    written as a deletion (`"name"=-`, `[-key]`), and a key or value the
    layer already had is replaced. Then what came from where is updated to
    Wine's files, so the next split takes only what's new;
  - **the lock** is an `flock` on a file beside the layer's,
    `<file>.lock` (`registry.reg.lock`), held from reading the layer's file
    to writing it. **The compare-and-set** reads the file's SHA-256 with
    it, and writes (a temporary file renamed over it) only if the hash is
    unchanged just before, so a writer that doesn't take the lock isn't
    overwritten. Otherwise the split is done again from a fresh read,
    once, and fails the second time, naming the file;
  - **per-session and per-Mac keys**
    ([Per-session and per-Mac keys](#per-session-and-per-mac-keys)) are
    never composed from or split into a layer that owns them only through
    a key above them (one owning `HKCU\Software\Wine` doesn't take
    `HKCU\Software\Wine\Fonts\Cache`); a layer that names one itself, or
    a value in one, takes it.
- **It's placed and removed only while nothing of Wine's is alive**, as
  edits to the files while a server runs aren't seen, and are overwritten
  at its next save. That's checked when planned at build, its removal
  where it's removed (its `UNMOUNT`, or its stage's end), and failing the
  step at launch. What's alive is stopped newest first, so a
  server started after the layers has written its files before they're
  split.
- **Wine's own per-session keys** (fonts, displays, audio devices, mounted
  devices, the host name, `Volatile Environment`) stay in the shadow, and
  packing keeps them out of the image. They're listed exactly in
  [Per-session and per-Mac keys](#per-session-and-per-mac-keys).
- **`MachineGuid` is the module's own layer**, in its `prefix-data`
  store, as a DRM check or a trial may key on it: the same for one person
  across rebuilds, and different between people. On the first launch,
  with none, the module makes a new GUID and writes it there before
  composing: a new random GUID, lower-case with its dashes, written as
  `REGEDIT4` owning that one value.
- **At launch**: `source` is a `.reg` file in any
  store, a kept one included, and the layers placed are the session's
  record's, beneath which `identity.reg` is always the first. Placing one
  splits the layers already placed, then composes them all with it;
  removing one splits them all, then composes the rest again; the
  session's close splits what's left. Placing or removing one while any of
  Wine's processes runs fails the step.
- **A build's edit under a key a launch's layer owns** is overridden at
  every launch, as composing clears what the layer owns and writes the
  layer's own: an `EDIT --registry` or `--registry-remove` of the prefix
  that sets or removes a value the layer takes, or removes a key at, above
  or beneath one it owns. That's kept as it is, but the plan, and so `lint`,
  warns of it at the launch's mount, once, naming each such `EDIT` and
  its line (`registry-edit-owned-at-launch`). An `EDIT --registry-import`'s keys
  aren't known until its file is read, so it isn't checked. Exactly: the
  module records each set or remove of the prefix's registry in its state
  `registry-edits` as it's planned, and a launch's `wine::registry` mount,
  planned with the module's states, warns of each it owns, its view
  included unless `include-32-bit=false`.
- **At build**, a step can have layers too, for a sign-in that serves
  every app and belongs in no layer or app (in a cache store, as a build
  never reaches a kept one). Without a layer, a build step's registry
  changes stay in the tree's registry. Exactly:
  `source` is a `.reg` file in a cache or session store, `owns` a key or
  a list of keys and `{key, value}`s, `include-32-bit` a bool; the layers
  placed are recorded in `SharedSupport/.wine-layers/` (a session's
  record). Placing one first splits the layers already placed, then
  composes them all with it; removing one splits them all, then composes
  the rest again; once none is left the record goes. Its `writes` is
  `SharedSupport/.wine-layers/<id>`, the id 16 hex digits of a SHA-256 of
  its `source`, rather than the record they share or the prefix's `.reg`
  files, so two layers on one step don't collide (`mounts-collide`),
  placed and removed in turn. It needs the prefix `created`, and nothing
  of Wine's alive (`wine-alive`), as it writes the registry's files.

## Per-session and per-Mac keys

These keys are what Wine writes about the Mac it runs on and the session
it's in. Packing removes them, and a registry layer takes one only by
naming it ([Registry layers](#registry-layers)), as `identity.reg` names
`MachineGuid`. Each key goes with its subkeys and, under `Software`, its
32-bit view. A key under `HKLM\System\CurrentControlSet` is matched as
the `HKLM\System\ControlSet001` key it links to, which is where Wine's
`system.reg` keeps it:

| What | Keys, or values in a key |
| --- | --- |
| Fonts | `HKCU\Software\Wine\Fonts\Cache`, `HKCU\Software\Wine\Fonts\External Fonts`, `HKLM\Software\Wine\Fonts\External Fonts`; and, in `HKLM\Software\Microsoft\Windows NT\CurrentVersion\Fonts` and `HKLM\Software\Microsoft\Windows\CurrentVersion\Fonts`, each value whose data is a path outside the prefix (starting `/`, `Z:\` or `\\?\unix\`) |
| Paths of the builder's | Any value whose data holds the home folder of the Mac that packs, as `/Users/<name>`, `Z:\Users\<name>` or `\\?\unix\Users\<name>` (matched without case, and only as a whole folder: `/Users/<name>2` isn't it) |
| The host name | `HKLM\System\CurrentControlSet\Control\ComputerName\ComputerName` and `…\ActiveComputerName`; the values `Hostname` and `NV Hostname` of `HKLM\System\CurrentControlSet\Services\Tcpip\Parameters` |
| Displays | `HKLM\System\CurrentControlSet\Control\Video`, `HKLM\System\CurrentControlSet\Enum\DISPLAY`, `HKLM\System\CurrentControlSet\Enum\PCI` |
| Audio devices | `HKLM\Software\Microsoft\Windows\CurrentVersion\MMDevices`, `HKCU\Software\Wine\Drivers\winecoreaudio.drv` |
| Mounted devices | `HKLM\System\MountedDevices`; `HKLM\System\CurrentControlSet\Enum\HID`, `…\Enum\USB`, `…\Enum\WINEBUS`, `…\Enum\SCSI`, `…\Enum\STORAGE` |
| The session | `HKCU\Volatile Environment` |
| The Mac's identity (packing only) | The value `MachineGuid` of `HKLM\Software\Microsoft\Cryptography`, which `identity.reg` gives back ([Registry layers](#registry-layers)) |
