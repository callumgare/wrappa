# Wine inside wrappa

For people working on wrappa: how the wine module runs Wine, and what the spikes behind it
found. What an author writes is in [wine.md](../modules/wine.md); this page explains the
mechanics.

## Running Wine

`WineKit` holds what the wine module does with Wine, and leaves running programs to its
caller.

- **`WineKit` runs nothing without being told how**. Wine's programs run through a
  `WineProgramRunner` the caller gives. At build that's the step's sandboxed programs;
  at launch, and in a caller's own launcher, it's `PlainWineProgramRunner`, which runs
  them plainly. `hdiutil` runs through a `DiskImaging`.
- **A Wine session's state is on disk** (`WineSession`), in a folder the caller gives.
  At launch the folder is beside the mount point; at build it's the tree's session
  folder. The state is `session.json`, under an `flock` on `session.lock`.
- **`session.json` holds** what's attached, the links placed and what each set aside,
  the drives at a path of the Mac's, and what came from where in the registry.
- **Each request stands alone**
  ([extensions/protocol/messages.md § "Processes"](../extensions/protocol/messages.md#processes)).
  A `WineSession` read from the same folder by another process, or by the next launch
  after a crash, carries on or cleans up.

## Disk images

The wine module keeps its prefix in a disk image, and `ADD --unpack` unpacks `.dmg`
files. Both attach images with `hdiutil`, through the `DiskImages` target.

- **`hdiutil attach`, never `diskutil image attach`**. A stuck `diskutil image attach`
  hangs for good. Its disk is served by `diskimagesiod`, which runs as
  `_diskimagesiod` and only root can stop, and it wedges every later attach on the Mac.
  A stuck `hdiutil attach` gives up after about two minutes and lets the disk go.
  wrappa gives it 150 s.
- **One image at a time on the Mac**, across processes. An `flock` on
  `/tmp/wrappa-disk-image-attach.lock` is held from before the attach until the detach
  has finished, the copy from the volume included. Three attaches at once have made
  diskarbitration lose a disk. A detach whose unmount stalls, with an attach in that
  window, has latched diskarbitration for 120 s, which a lock covering only the attach
  wouldn't stop.
- **The lock file** is opened without following a link, and only its owner makes it
  writable by everyone. Another image is waited for for 30 minutes at most. Another app
  that attaches images under a lock of its own may attach at the same time, as each is
  serialised only against itself. That's a known risk until such an app uses `WineKit`.
- **The code is the `DiskImages` target**: `hdiutil`'s `attach`, `create`, `convert`
  and the escalating detach, under the lock. It's named without wrappa and depends on
  no other target, so `WrappaCoreInstructions` (unpacking) and `WineKit` (the prefix's
  image) share one lock and one detach. It's no product.
- **An image attached for a session** (the wine module's prefix, attached for a whole
  launch) can't hold the lock for as long as it's attached. The lock is held across its
  attach and again across its detach. It's also held across `hdiutil create
  -srcfolder`, which attaches an image of its own while it copies. An unpack's attach,
  copy and detach hold it throughout.
- **Detaching is always deferred**, each try with a deadline: `hdiutil detach`, then
  `-force`, then `diskutil unmountDisk force` and `diskutil eject`. An attach given up
  on at its deadline has any disk `hdiutil info` lists from its image detached too.
  Three rules keep a detach honest:
  - A try that succeeds counts only once `hdiutil info` no longer lists the device, as
    an unmount alone leaves it attached.
  - `hdiutil info` failing is "can't tell", an error, never "detached".
  - An image attached for a session is found by its image's path as well as its mount
    point, so one whose volume has left the mount point is still detached.
- **A disk image's licence agreement is accepted only with `ADD --accept-license`**.
  Without it, an image that asks for one fails the step, naming the option. With it,
  `hdiutil` is given `/bin/cat` as its pager and a "Y" on standard input for each
  question.
- **Tests that make or attach real images are opt-in** (`WRAPPA_TEST_DISK_IMAGES=1`),
  as a stuck attach wedges every later attach on the Mac. CI runs them on each push to
  `main`, on a fresh runner of their own (`Scripts/check --part disk-images`).
  `WineKit`'s folder stand-in ([Testing Wine](../testing.md#testing-wine)) covers the
  logic by default.
- **Those tests run `hdiutil` carefully**: with a deadline, `-nobrowse`, mount points
  inside the test's own folder, and under the attach lock. They detach everything they
  attached.
- **The dmg fixture (`build/unpack-dmg`) is skipped by default** and checked by hand. On
  a Mac whose disk image service is stuck, images can't be made or attached reliably
  (diskarbitration stalls on an earlier image), and a test attaching them holds up
  other work on the Mac.

## Shutting Wine down

wrappa ends Wine itself when it's done with it, rather than waiting for Wine to end on
its own.

- **Wine's server lingers a few seconds** after its last program ends, so a program
  that ends and starts another doesn't take the server down in between. That's right
  while Wine is in use. When wrappa knows it's done with Wine (a person quitting an
  app, or a build step whose session ends), it shouldn't wait the linger out.
- **So it shuts Wine down on purpose, more forcefully at each stage**, and watches for
  it to end. First it waits a grace period for Wine's programs to end. The grace period
  ends early once only Wine's own system programs are left (`services`, `winedevice`,
  `plugplay`, `svchost`, `rpcss`, `explorer`, `lsass`). Then it runs `wineserver -k`,
  then `wineserver -k9`. Last it kills any of Wine's processes still running, as `-k9`
  kills only the server.
- **Wine's processes are found by their executable**: one run from the app's own Wine,
  wherever it works, as one app has one prefix
  ([modules/wine/running-programs.md § "Sharing a Wine server"](../modules/wine/running-programs.md#sharing-a-wine-server)).
- **A caller can name leftovers**: programs that outlive the one that matters and never
  end by themselves, such as Steam's overlay and web helper. `WineKit` takes their exe
  names. A session counts as done once only system programs and named leftovers remain,
  then shuts down as above. The wine module names none
  ([modules/wine/running-programs.md § "Sharing a Wine server"](../modules/wine/running-programs.md#sharing-a-wine-server)).
- **The grace period waits for whichever comes first**: the server ending
  (`wineserver -w`) or only system programs and leftovers being left.
- **On a heavily loaded Mac** (a load average at least the number of cores), every
  period is stretched three times.
- **Before a session opens**, programs a killed session left in the prefix are killed,
  when no server is running, so nothing takes one of them for its own.

## What the spike found

Spikes with a real Wine measured what the wine module's tests can do within the testing
strategy's "no large downloads", what the prefix's disk image needs, and how far Wine
can be sandboxed. They ran on macOS 27.2; times varied up to three times with the Mac's
load.

### The cost of a real Wine

- **One Wine takes about 15 s to unpack**: a 276 MB `.tar.xz` becomes 960 MB, 432 MB of
  it Mono and Gecko. A clone of the unpacked tree takes about a second and ~25 MB, so
  layers off it are cheap.
- **Rosetta translates again at every new path**. The first Wine process from a fresh
  clone, or a moved copy, took 6-16 s rather than 2 s, and every build's tree pays it
  once. So the real-Wine tests are few and run one at a time. They share one download
  cache and layer cache for the run, so `WINE::INSTALL` and `WINE::PREFIX --create` are
  each done once.
- **A prefix is ~330 MB of real disk** and 7-25 s of `wineboot`. `wineboot` copies
  Wine's PE DLLs into `system32` and `syswow64` byte for byte, not as clones. A clone of
  a made prefix is ~1 MB. A run of real-Wine tests peaks near 1.5 GB: Wine, a prefix,
  its 115 MB image and a 150 MB shadow.
- **Mono and Gecko never prompt**: they're in the build, and `wineboot` installs them
  from `share/wine` in place (+6 MB). `WINEDLLOVERRIDES=mscoree,mshtml=` skips them.

### The null driver

- **Headless is Wine's null display driver**. It's chosen by
  `HKCU\Software\Wine\Drivers\Graphics=null` in a `user.reg` written into the prefix
  folder before `wineboot`, which keeps it. No window opens, explorer starts, and it
  works in a step's sandbox.
- **It's a test setting, not spec behaviour**: the wine module takes it from
  `WRAPPA_TEST_WINE_GRAPHICS=null`.
- **With the mac driver, `wineboot` shows a dialog** ("The Wine configuration is being
  updated") for 5-18 s, even with `WINEMAC_ACTIVATION_POLICY=accessory`. Console
  programs (`cmd /c echo`, `reg query`, `hostname`) never opened a window with any
  driver, and their output reads from standard output.
- **Disabling the driver** (`winemac.drv=d`) also shows nothing. Explorer then fails to
  start, and `wineboot` is slower.

### The sandbox's rules

- **Under a [step's profile](sandbox-and-processes.md#a-steps-profile), Wine's server
  needs five rules more**, all for `/private/tmp/.wine-<uid>`:
  - reading and writing it;
  - `system-socket` for `AF_UNIX`;
  - `network-bind` and `network-outbound` of a unix socket in it;
  - `mach-register` and `mach-lookup` of names starting `/tmp/.wine-<uid>/`, as
    wineserver registers its server folder's path as a bootstrap name;
  - for a Wine with msync, its Mach names (`wine-<hash>-msync`).

  With those and the null driver, Wine works.
- **The mac driver needs WindowServer's services**. Denied them, `wineboot` exits 53 in
  under 2 s, and the next program **hangs** ("boot event wait timed out") until killed.
  A program that may show a window is given every `mach-lookup`, and `iokit-open` and
  `ipc-posix-shm` narrowed to what Wine uses
  ([modules/wine/running-programs.md § "Wine and the window server"](../modules/wine/running-programs.md#wine-and-the-window-server)).
- **`hdiutil` can't run in a step's sandbox** ("Device not configured" at once, for
  `create` and `attach`). Packing and attaching are wrappa's own unsandboxed code.
- **Unsandboxed, `wineboot` gives drive letters to the Mac's mounted disks**, other
  accounts' disc images included; sandboxed, it gave only `z:`. `hostname` gives the
  Mac's real name. `--create` and [packing](../modules/wine/prefix.md#packing) remove both, so
  tests can check them.

### The prefix's disk image

- **The disk image works, quickly**, with `hdiutil` under the
  [attach lock](#disk-images), `-nobrowse` and a mount point inside the test's folder.
  Creating a sparse image took about 6 s and converting it to ULFO about 6 s (115 MB).
  Attaching took under 1.5 s, copying a 337 MB prefix in under 2 s, and detaching 1-3 s.
  No attach hung.
- **Attaching with a shadow** took 0.70 s with a new shadow and 0.45 s with one kept,
  for a 112 MB image. A value written through the shadow survived detaching and
  re-attaching twice.
- **A shadow is 45 MB once attached, ~150 MB after the first Wine program**, though
  only the `.reg` files changed (3.4 MB). It then grows by what's written, 3.5 MB a
  launch (`system.reg`).
- **`.fseventsd/no_log` can't be written into the attached volume**: `fseventsd` has
  made `.fseventsd` already, root's and mode 700. Made in the source folder first, with
  the image created from it (`hdiutil create -srcfolder`), it's kept.
- **Files on the volume appear owned by the person**, as it's mounted `noowners`.
- **Wine's writes through links** on the mounted image reach the store, as on a folder.
- **A read-only copy of the app** (on a read-only volume) opens Wine and ends cleanly.
- **Disc labels**: `vol d:` shows the drive's `.windows-label` and `.windows-serial`.
- **The Windows user** is `wrappa`, from `USER`.
- **Every `hdiutil` verb prints a deprecation warning** (`create`, `attach`, `convert`,
  `detach`) naming `diskutil image …`. They still work, and the hang described under
  [Disk images](#disk-images) is why wrappa keeps `hdiutil`.

### Stopping Wine's processes

- **`wineserver -k` ended all nine of a fresh prefix's processes** in 0.2-0.4 s. Left
  alone, the server ends 3.1-3.2 s after its last program, the linger
  [Shutting Wine down](#shutting-wine-down) cuts short.
- **A Wine command killed by a timeout leaves the server and its programs running.**
- **Wine's programs show in `ps` as `C:\windows\system32\…`**, not by a path, and `ps`
  shows no environments. So wrappa finds them by their executable's real path, in the
  app's Wine.
- **Wine leaves `/tmp/.wine-<uid>/server-<dev>-<ino>/`** (a lock file) per prefix,
  forever. A test removes its own.
- **Detaching with Wine still running fails at once** ("Resource busy", wineserver
  holding 73 files). `-force` detaches in 1 s, Wine's programs carry on, and
  `wineserver -k` can no longer find its server, its prefix gone. Re-attaching at the
  same mount point let `-k` reach it again, as the server's folder is named by the
  volume's device and the root's inode. So Wine is shut down before the detach, and
  leftovers are found by process, not through the server.

### Sandboxing Wine itself

These findings come from a spike with Wine 11.0.

- **A prefix can show its program only its own world.** A prefix with a C: drive and no
  other (Z: removed too), and its user folders not linked to the person's, keeps a
  program from the Mac's files by accident. A Windows program can still name a Mac path
  through Wine (`\\?\unix\`), so this only guards against accidents.
- **A sandbox can refuse what Wine's drives can't.** Wine runs under a deny-by-default
  `sandbox-exec` profile once it may use local sockets and `mach-register`. The sockets
  need `network-bind`, `network-inbound` and `network-outbound` for Unix sockets, for
  `wineserver`. It also needs `mach-lookup`, `ipc-posix-shm`, `iokit-open` and
  `file-ioctl`.
- **A write through `Z:` to the home folder was refused** ("Access denied"), and a ping
  failed.
- **Its one distributed notification is refused.** `WineAppWillActivateNotification`,
  posted with its PID, prefix and config folder, asks the prefix's other Wine processes
  to give up the front on macOS 14 and later. A sandboxed process may post only a bare
  name, so it's dropped. One program is unaffected; Wine programs passing focus to each
  other may not be. `distributed-notification-post` can be allowed. It takes no name
  filter, so allowing it allows every notification, to any listener.
- **Not tried**: a program with a window, audio, controllers, or the network.
