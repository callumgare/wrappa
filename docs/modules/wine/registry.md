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

| Option | Does |
| --- | --- |
| `--registry=<key>\<name>=<data>` | Sets a value. It's split at the last `\` before the first `=`: the key, then the value's name (`@` for the key's default), then its data |
| `--registry-remove=<key>\<name>` | Removes a value, or with `<key>\` the whole key |
| `--registry-import=<file.reg>` | Imports a file |

- **Data is plain text** for a string, and takes `.reg`'s prefixes (`dword:`,
  `hex:`) for the rest.
- **With nothing of Wine's alive**, it writes the prefix's files itself, with
  no Wine, Rosetta or server.
- **With a started `wineserver` alive**, it runs `wine regedit /S` with the
  change, so the running server takes it, and writes it when stopped. The
  plan shows which.
- **It needs** `WINE::INSTALL` and the prefix `created` before it.

> **Not yet supported:** the registry editor in a `LAUNCH` block. A
> [registry layer](#registry-layers) keeps a key's values between launches.

<details>
<summary>Full rules: keys, data, imported files and targets</summary>

- **A key starts with its root**, and any other root fails the plan, naming
  it. Keys and value names match without case.

  | Root | Its file |
  | --- | --- |
  | `HKCU`, `HKEY_CURRENT_USER` | `user.reg` |
  | `HKLM`, `HKEY_LOCAL_MACHINE` | `system.reg` |
  | `HKCR`, `HKEY_CLASSES_ROOT` | `system.reg`, as `HKLM\Software\Classes` |
  | `HKU\.Default`, `HKEY_USERS\.Default` | `userdef.reg` |

- **`dword:`** takes up to eight hex digits. **`hex:` and `hex(<type>):`** take
  bytes in hex separated by commas, as `.reg` writes them.
- **Data in `"…"` is a string**, the quotes removed, for a string that starts
  like a prefix (`"dword:1"`). Anything else is a string as written.
- **An imported file** is `REGEDIT4` or `Windows Registry Editor Version 5.00`
  (UTF-8, or UTF-16 with its byte-order mark), deletions (`[-key]`,
  `"name"=-`) included. A path of the Mac's is checked as an `ADD`'s source is.
- **Removing** a value or key that isn't there changes nothing.
- **Only what's edited changes.** Every other key and value, and Wine's own
  lines in the file (its header, a key's time and `#` lines), are written
  back as they were read, though not always byte for byte.
- **The default target** is `${wine::const.prefix}`
  (`SharedSupport/wine-prefix`). A target named is another prefix's folder in
  the app. That one is written directly, whatever is alive, as the server
  doesn't hold it.

</details>

<details>
<summary>Errors</summary>

| Check id | When |
| --- | --- |
| [`wine-not-installed`](../../check-ids.md#wine-not-installed) | An `EDIT` of the registry with no `WINE::INSTALL` before it |
| [`prefix-not-created`](../../check-ids.md#prefix-not-created) | One while the prefix isn't `created` |
| [`feature-missing`](../../check-ids.md#feature-missing) | One that sets a value the version of Wine doesn't act on (`ColorDepth` without `color-depth`) |

</details>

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

```mermaid
flowchart LR
  layers["Layers' files, in stores"] -->|"composed, before Wine starts"| files["The prefix's three files"]
  files <-->|"read and saved"| wine["Wine"]
  files -->|"split: what a layer owns"| layers
  files -->|"everything else"| shadow["The shadow (at build, the tree)"]
```

- **A layer is a `.reg` file and what it owns.** The file is regedit's
  format (`REGEDIT4`), which can express deletions (`[-key]`,
  `"name"=-`).
- **`owns` is a key**, given once for each, matched without case. In the object
  form it's a list of keys and `{key, value}`s. A `{key, value}` owns a single
  value, whose name may hold `:` or `,`. Each key's 32-bit view is owned too,
  unless `include-32-bit=false`.
- **Only what matters gets a layer**: a `.wap` file declares the registry it
  cares about (a game's settings, a sign-in) as layers, as it links the
  folders it cares about. Everything else stays where Wine writes it, in
  the prefix's three files, in the [shadow](prefix.md#shadows), and is dropped
  with it.
- **The stack**, bottom to top, is the prefix's three files as they are, then
  each layer in the order placed. The files are the image's, with what earlier
  launches left in the shadow.
- **Composing** happens as a layer is placed, before Wine starts. What the layer
  owns is cleared, then its keys are written into the three files. So a layer
  has the final say on what it owns.
- **Splitting** happens as a layer is removed, after Wine has stopped, and in a
  launch after each of Wine's saves (every 30 seconds), for a crash. Each
  difference goes to the topmost layer that owns it. One no layer owns stays in
  the files.
- **Two apps can share a layer.** Each writes only what it changed, and the
  later one wins where both changed the same value. A `<file>.lock` is kept
  beside the layer's file for it. A split fails, naming the file, if something
  that doesn't take the lock keeps changing it meanwhile.
- **It's placed and removed only while nothing of Wine's is alive**, as
  a running server neither sees edits to the files nor keeps them. A build
  checks that when it's planned, the removal where it's removed (its `UNMOUNT`,
  or its stage's end). At launch, it fails the step.
- **At launch**, `source` is a `.reg` file in any store, a kept one included.
- **At build**, a step can have layers too, for a sign-in that serves every app
  and belongs in no layer of the build or app. `source` is a file in a cache or
  session store, as a build never reaches a kept one. It needs the prefix
  `created`. Without a layer, a build step's registry changes stay in the tree's
  registry.
- **`MachineGuid` is the module's own layer**, `identity.reg` in its
  `prefix-data` store, always beneath the others. A DRM check or a trial may
  key on it, so it's the same for one person across rebuilds, and different
  between people. The first launch makes it.

**A build's edit under a key a launch's layer owns is overridden at every
launch**, as composing clears what the layer owns. The edit stays in the image,
and the plan, and so `lint`, warns of it at the launch's mount, once, naming
each such `EDIT` and its line. That's an `EDIT --registry` or
`--registry-remove` that sets or removes a value the layer takes, or removes a
key at, above or beneath one it owns. An `EDIT --registry-import` isn't checked,
as its keys aren't known until its file is read.

<details>
<summary>Full rules: what's owned, composed and split</summary>

- **A key owned** owns its subkeys and every value in them; a
  `{key, value}` owns that one value.
- **A key's 32-bit view** is under `<root>\Software\Wow6432Node\`, for a key
  under `<root>\Software\`: the view of `HKLM\Software\Notepad++` is
  `HKLM\Software\Wow6432Node\Notepad++`. Any other key has none.
- **Composing writes only what the layer owns** from its file. A key or
  value in the file that the layer doesn't own is left out, and the plan's
  or step's log says so. A deletion in the file deletes what it names.
- **A split compares Wine's files** with what was composed, not with the
  layers' files. A value changed or added is written into the layer's file. A
  value or key Wine removed is written as a deletion. The next split takes only
  what's new since.
- **Several layers** are split and composed together. Placing one first splits
  those already placed, then composes them all with it. Removing one splits them
  all, then composes the rest again. A session's close splits what's left.
- **One of Wine's three files that's missing** refuses the split, naming the
  file, when something was composed into it. It's never read as Wine having
  deleted everything in it, and the layers keep what they had.
- **Wine's per-session and per-Mac keys**
  ([Per-session and per-Mac keys](#per-session-and-per-mac-keys)) stay in the
  shadow. A layer that owns one only through a key above it doesn't take it:
  one owning `HKCU\Software\Wine` doesn't take `HKCU\Software\Wine\Fonts\Cache`.
  A layer that names one itself, or a value in one, takes it.

</details>

<details>
<summary>Errors</summary>

| Check id | When |
| --- | --- |
| [`wine-alive`](../../check-ids.md#wine-alive) | A `wine::registry` mount placed or removed in a build while a Wine process is alive |
| [`prefix-not-created`](../../check-ids.md#prefix-not-created) | One in a build while the prefix isn't `created` |
| [`registry-edit-owned-at-launch`](../../check-ids.md#registry-edit-owned-at-launch) | A warning: a build's edit under a key a launch's layer owns |

</details>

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
