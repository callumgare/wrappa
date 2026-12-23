# A caller's own launcher

An app with `APP --executable` has no launch of wrappa's
(docs/own-launcher.md § "A launcher of your own"),
so its own launcher does Wine's launch half, through `WineKit` (and
`WineHostKit`, for host mode):

```dockerfile
APP --executable=MacOS/my-launcher \
    --store=saves --store=wine::prefix-data --store=wine::temp --store=wine::gstreamer
```

- **It finds the module's stores** by name, when the `.wap` file names them
  on `APP` (docs/wrapp/instructions/app.md § "APP"),
  or by their fixed keys (docs/modules/wine.md § "Its stores"). It holds their locks
  through `WrappaRuntime`
  (docs/own-launcher.md § "WrappaRuntime"), and
  gives the library their folders. The library knows nothing of wrappa's
  stores.
- **Launch-time Wine setup isn't written in its `.wap` file**: `wine::link`
  and `wine::registry` mounts, the runner's launch options, and
  `WINE::DRIVE` in a `LAUNCH`. The caller does each through the library,
  which opens the session as the module does
  (docs/modules/wine/prefix.md § "At launch"), and checks for Rosetta through the
  rosetta module's library (docs/modules/rosetta.md § "A caller's own launcher").
- **What only a launcher needs** is the library's alone, with nothing in a
  `.wap` file. A build has no watchable for a Windows process, and the runner
  no `--env`. It's:
  - watching a Windows process by its exe's name, for a launch through a
    store's client (Steam), where the game isn't the program started;
  - giving a program the caller's environment variables and plugins;
  - streaming a program's output;
  - naming leftovers: programs that outlive the one that matters and never end
    by themselves, such as Steam's overlay;
  - keeping other programs as accessories;
  - finding a shadow.

```swift
import RosettaKit
import WineKit
import WrappaRuntime

let app = Bundle.main.bundleURL
// prefix-data has a lock, held while Wine runs; temp and gstreamer have none, so they're
// only made (StoreLock refuses a store with no lock, .noLock).
let prefixData = try StoreLocation(app: app, named: "wine::prefix-data")
try prefixData.prepare()
let lock = try await StoreLock.take(for: prefixData, holder: .app(prefixData.appID))
try prefixData.complete()
let temp = try StoreLocation(app: app, named: "wine::temp")
try temp.make()
let gstreamer = try StoreLocation(app: app, named: "wine::gstreamer")
try gstreamer.make()
let saves = try StoreLocation(app: app, named: "saves")
try saves.make()  // or its lock taken, as prefix-data's, if it's --exclusive
let rosetta = RosettaInstaller()
try await rosetta.waitUntilInstalled(
  openingHelper: app.appending(path: "Contents/" + RosettaInstaller.helperPath))
let session = try WineLaunchSession(
  app: app, prefixData: prefixData.contents, temp: temp.contents)
try await session.open(log: log)
let watching = session.watchSaves(log: log)
try session.placeLink(from: saves.contents, to: #"C:\Game\Saves"#, fromStore: true)
let programs = WinePrograms(
  session: session, gstreamer: gstreamer.contents, variables: ["SteamAppId": "1234"])
try await programs.startDesktop()
let launcher = try await programs.start(#"C:\Game\launcher.exe"#, accessory: true)
let game = await programs.waitForProcess(named: "game.exe")
try await programs.shutDown(leftovers: ["gameoverlayui.exe"])
watching.cancel()
try await session.close(log: log)
lock.release()
```

Exactly:

- **The session** is `WineLaunchSession`, opened and closed by the same
  code the module's launch half runs (docs/modules/wine/prefix.md § "At launch"). It's
  given the app, the `prefix-data` store's folder with its lock held, and the
  `temp` store's folder.
  - **Its place** is under wrappa's caches folder, which the caller may give.
    With none given, it's `Library/Caches/wrappa` in the home folder the
    process's `HOME` names, as the module finds it. A `HOME` that's missing or
    relative is refused rather than taken for the account's home.
    `WineAppPrefix` finds it the same way.
  - **It takes no lock, and requires no Rosetta**: the caller checks for Rosetta
    first, through `RosettaKit`, as the module does through the rosetta module.
  - **While it's open, the caller watches Wine's saves** (`watchSaves`, every
    two seconds, as the module does) until it closes it.
- **Links in code**: a link to a store's folder, or read-only to a folder in
  the app, at a Windows path (a folder, or the files in it a pattern matches).
  It's placed and removed through the session's record, as a `wine::link`
  mount's is (docs/modules/wine/drives-and-links.md § "Links"). The caller always says
  which of the two a link's source is, as nothing about a folder tells. A
  store's folder inside the app's bundle is refused, as the app is signed and
  never written.
- **Registry layers in code**: a layer, its file and what it owns, is added and
  removed as a `wine::registry` mount's is (docs/modules/wine/registry.md § "Registry layers").
  It's refused while any of Wine's processes runs.
- **`WINE::DRIVE`'s launch form as a call**: `WineLaunchDrive`, placed in the
  open session and removed at its close or by the caller. Its folder is a
  store's (given as a folder), a Windows path on `C:`, a path of the Mac's or a
  folder in the app. Its letters, seed, label, serial and refusals are those of
  `WINE::DRIVE` in a `LAUNCH` (docs/modules/wine/drives-and-links.md § "Drives"). These
  are refused too, for the folder and for the seed's:
  - a Windows path not on `C:`, or whose `..` climbs above `C:\`;
  - a path of the Mac's that isn't absolute;
  - a folder in the app whose `..` leaves the app, or that's `Contents/`
    itself.
- **The runner's launch options as values**: `WineLaunchOptions`, read
  from the options' text (`["clear": "C:\\x.tmp"]`) and checked as the
  runner checks them, or set field by field. `clear` and `cleanExit` do
  what they do for a `RUN`; `displayMode` is refused when a program is
  run with it; the rest are listed as doing nothing (`inert`), as the
  library has no in-process helpers (docs/modules/wine/running-programs.md § "Running programs").
- **Running programs**: `WinePrograms`, on the open session, gives each
  program Wine's whole environment for the attached image
  (docs/modules/wine/running-programs.md § "Running programs"), with `GST_REGISTRY` in the
  `gstreamer` store's folder the caller gives.
  - **The caller's own variables go over it**, never `WINEPREFIX` or `USER`. The
    caller is trusted, so they override any the library sets, `WINEMAC_*` and
    `DYLD_*` included. Its plugins go in `WINEMAC_PLUGINS` with `plugin-hook`,
    and none without it.
  - **It starts Wine's desktop** (`wine wineboot`), and a program, read as the
    runner reads a `RUN`'s command, its launch options' paths cleared first.
  - **A program that found no display** is told of, for the caller to run it
    again.
  - **It doesn't wait for leftovers by itself.** The caller waits for a Windows
    process by its exe's name (matched without case, the last part of its
    Windows path), or until only system programs and the leftovers it names are
    left. It then shuts Wine down, naming its leftovers
    (docs/modules/wine/running-programs.md § "Sharing a Wine server").
- **A program's output and errors** are streamed a line at a time as it writes
  them.
  - The output is kept in a file. Following it starts when the caller first asks
    for it, from the start of the file.
  - The stream keeps the newest 4096 lines for a reader that's behind, the
    oldest lost past those, so a launcher never grows without end.
  - Each line is given without its line break, and one `\r` before it is taken
    off.
  - The stream ends once `bin/wine` has ended and what's in the file then has
    been read. Output a program it started writes after that isn't streamed.
- **Accessories**: on a version with `activation-policy`, a program other than
  the main one is kept as an accessory, with no Dock icon and never brought to
  the front.
  - **One the caller starts** has `WINEMAC_ACTIVATION_POLICY=accessory` in its
    environment, and so has what it starts, as a build gives every program.
    Without `activation-policy`, the variable isn't set.
  - **One it doesn't start itself** (a game manager's) is kept by its exe's name.
    `HKCU\Software\Wine\AppDefaults\<exe>\Mac Driver` `ActivationPolicy` is set
    to `accessory` in the prefix's registry, so in the shadow, while Wine isn't
    running. Without `activation-policy`, that's refused.
- **A prefix of another format**: the library opens one of an older format by
  migrating it, in the person's shadow, and refuses one it can't migrate
  (docs/modules/wine/prefix.md § "Packing").
- **Shadows and tools**: `WineAppPrefix` finds an app's shadow from the
  `prefix-data` store's folder the caller gives; `WineShadows` lists and
  removes shadows, and `WineAudit` audits one, as the module's tools do
  (docs/modules/wine/prefix.md § "Tools"), the caller holding the store's lock for a removal or
  an audit, as the tools do.
