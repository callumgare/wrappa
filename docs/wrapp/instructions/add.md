# ADD

Puts a file or folder in the app: from beside the `.wap` file, from another
stage, from the Mac or an input, or from a download, which it can unpack.

```wrapp
ADD [--checksum=sha256:<hash>] [--mirror=<url>]… [--unpack[=<path in archive>]]… [--accept-license] [--chmod=<mode>] [--rebuild-on-contents-change=false] <src> <dest>
```

```wrapp
ADD stay-awake.sh MacOS/stay-awake.sh                 # a file beside the .wap file
ADD ${input.installer} Resources/installer.exe        # a file given as an input
ADD stage://prefix/SharedSupport/wine SharedSupport/wine  # a folder from another stage
ADD game/ Resources/                                  # what's in a folder, not the folder
ADD --chmod=u+w ${input.disc}/ Resources/disc/        # a disc's files, made writable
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
| `--unpack[=<path in archive>]` | Unpacks an archive into `<dest>`, or takes one file or folder out of it, put at `<dest>`. |
| `--accept-license` | Accepts the licence agreement a disk image asks for when it's attached. |
| `--chmod=<mode>` | Sets the mode of what's added, in octal (`755`), or changes each file's, in `chmod`'s symbolic form (`u+w`). |
| `--rebuild-on-contents-change=false` | For a source in a store: the step isn't run again when only the store's contents change. |

**Good to know**

- **It copies as `cp -Rp` does**, except that a missing folder above `<dest>` is
  made. A folder goes at `<dest>` when nothing is there, and into it, under its
  own name, when `<dest>` is a folder already. Write the source ending in `/`
  (`game/`) to add what's in the folder instead.
- A file goes into `<dest>` under its own name when `<dest>` ends in `/` or is
  a folder.
- **A download is `644`**, so a downloaded program needs `--chmod=755` to run.
- A download without `--checksum` is fetched again every time the step runs,
  and never kept in the download cache.
- A file from the Mac is read only when it's allowed: pinned by a checksum,
  inside an input, or given with `--allow-path`
  ([isolation.md § "Paths outside the app"](../../isolation.md#paths-outside-the-app)).
- Nothing is unpacked unless the step asks, with `--unpack`.

> **Familiar with Docker?** Docker's `ADD` unpacks a local tar archive whether
> or not you meant it to, which is why Docker recommends `COPY` for plain
> files. wrappa's unpacks only with `--unpack`, so it's safe for plain files
> too, and there's no `COPY`. Docker's `COPY` of a folder adds what's in it;
> wrappa's `ADD`, like `cp`, adds the folder itself unless the source ends in `/`. Where a Dockerfile writes
> `COPY --from=<stage> <path>`, a `.wap` file names the stage's file as a
> path: `ADD stage://<stage>/<path>`.

<details>
<summary>Full rules: sources, destinations, checksums, mirrors and unpacking</summary>

**One source and one destination**, the destination in the app. A
download's [mirrors](../../glossary.md#mirror) are other places to get the same
source, not more sources.

- **`<src>` says what's added**:
  - **A URL** (`https://…`) is downloaded, a pinned one found in the
    [download cache](../../building/what-builds-keep.md#the-download-cache) first. So is
    a path in a registered scheme that downloads (`ftp://…`), by its
    handler ([extensions/extension-points.md § "Downloading"](../../extensions/extension-points.md#downloading)).
  - **A path scheme's other paths** are resolved first, and added as what
    they resolve to (`gog://…` to `https://…`).
  - **`stage://<stage>/<path>`** is a path in another stage's tree
    (`stage://prefix/SharedSupport/wine`), from its `Contents/`, and checked
    against that stage. A module's stage is named as anywhere else:
    `stage://wine::macfixes-11.23-build4/SharedSupport/wine`. Only its files come, not its
    declarations ([paths.md § "`stage://`"](../paths.md#stage)).
  - **Any other path** is a file or folder of the Mac's, read only if it's
    allowed ([isolation.md](../../isolation.md#paths-outside-the-app)). A
    relative one is in the `.wap` file's folder (a module's own folder, in a
    module). An input's path (`${input.disc-1}`, or
    `${input.disc-1}/setup.exe` for a file in it) is allowed by the input.
    One that isn't there fails the plan (`file-missing`).
- **Where it goes follows `cp -Rp`** (macOS's), except that any missing folder
  above it is made:
  - **A folder** goes at `<dest>` when nothing is there. When `<dest>` is a
    folder already, it goes into it under its own name, so `ADD game Resources`
    gives `Resources/game`. A `/` at the end of `<dest>` changes nothing for a
    folder.
  - **A source written ending in `/` or `/.`** (`game/`, `game/.`,
    `stage://prefix/SharedSupport/`) adds what's in the folder: its contents go
    into the folder `<dest>`, which is made when it's missing. That folder is
    given the source folder's mode and modification time. A source written so
    that isn't a folder isn't there, which fails the plan (`file-missing`).
  - **A file** goes at `<dest>`. When `<dest>` ends in `/` or is a folder already,
    it goes into that folder under its own name. A download's name is the last
    segment of its URL's path, percent-decoded
    (`https://example.com/dl/bass%20cd%201.2.zip` is `bass cd 1.2.zip`). A URL
    whose path ends in `/` has none, so its `<dest>` must name the file, and one
    ending in `/` too fails the plan (`download-needs-a-name`). It's always the
    main URL's name, never a mirror's, so `<dest>` means the same whichever URL
    gave the file.
- **It merges into what's there.** A folder copied onto a folder is merged into
  it file by file, and a file of the same name is replaced. That works into a
  read-only folder too, such as one copied from a disc, which keeps its mode. A
  file never replaces a folder, nor a folder a file: either fails the step.
- **A link already at the destination is written through**, as `cp` writes: a
  file copied onto a link to a file replaces the file the link leads to, and a
  link to a folder is taken as that folder. A file copied onto a link that leads
  nowhere is put where it leads, and a folder fails the step, as for `cp`. Where
  the link leads must be in the app, or the step fails
  ([isolation.md § "Paths outside the app"](../../isolation.md#paths-outside-the-app)).
- **A link is copied as a link.** That holds for a source that is a link and for
  each link inside a folder, and a link copied replaces a link or file of its
  name. A source link written ending in `/` is followed instead, adding what's
  in the folder it leads to. A source pinned with `--checksum` is always
  followed, so what's added is what was pinned. A source link is still read
  as a source is: what it leads to must be there and allowed.
- **Modes and modification times are kept**, on each file and folder, as
  `cp -p` keeps them. That includes a folder already at the destination that a
  folder of the same name is merged into, except for an archive's unpacked
  contents, which leave the folder `<dest>` as it was.
- **`--checksum=sha256:<hash>`** pins the source, in hex. It's optional.
  What's hashed follows from the source, so a `.wap` file never says which:
  - **A file** (downloaded or read) is hashed as its bytes, as
    `shasum -a 256` hashes it.
  - **A folder** is hashed as Nix hashes one: its NAR serialisation (the
    folder checksum, below).
  - **A source that doesn't match it fails the step**, naming the source as
    written, with the checksum expected and the one found. A folder is checked as
    it's added: what's hashed is what was added alone, before it's merged
    into a folder already at `<dest>` and before `--chmod` changes it. A
    source that's a link is followed, as `wrappa hash` follows it.
  - **It allows what it pins**: a URL pinned by one may be requested, and a
    path pinned by one read, wherever it is.
  - **Without it, the source must be allowed some other way**: a URL by
    [isolation.md § "Network access"](../../isolation.md#network-access) (an
    allowed request, or beneath an input's URL), a path by
    [§ "Paths outside the app"](../../isolation.md#paths-outside-the-app) (an
    allowed path, or inside an input's path), and a stage's always is. One
    that isn't allowed fails the plan.
  - **Without it, a URL is downloaded every time the step runs**, as Docker's
    `ADD` of a URL is, and never kept in the download cache, since nothing
    names it there. Its layer key includes the hash of what was downloaded, so
    a file that changed upstream makes the step, and every step after it,
    fresh. The file downloaded while the keys are worked out is the one the
    step adds, so it's never downloaded twice in one build
    ([building/what-builds-keep.md § "What a source adds to a key"](../../building/what-builds-keep.md#what-a-source-adds-to-a-key)).
- **`--mirror=<url>`**, as many as needed, is another URL for the same
  download, tried when the ones before it have failed.
  - **Only with `--checksum`**, as the checksum is what makes another URL
    safe: whatever a mirror serves is used only if it's the file pinned.
    Without it, `lint` fails ([cli/lint.md § "What it checks"](../../cli/lint.md#what-it-checks)).
    The source must be a download too.
  - **The URLs are tried in order**: the main one (`<src>`), then each
    mirror as written. The next is tried after a connection failure, an
    HTTP status that isn't 2xx (once a 429 or 503 has been waited on, as
    [building/what-builds-keep.md § "The download cache"](../../building/what-builds-keep.md#the-download-cache)
    says), or a file that doesn't match the checksum.
  - **The step fails only when every URL has failed**, and its error lists
    each URL and why it failed.
  - **The download cache is looked in first**, by the checksum, so a file
    any of them put there is found by every later build, and no URL is
    tried.
  - **A mirror is downloaded as the main URL would be**: a registered
    `https` handler handles a mirror's `https://…` as it handles the main
    one ([paths.md § "`http` and `https`"](../paths.md#http-and-https)), and a
    mirror needs no other allowing, as the checksum pins it.
  - **The plan lists the mirrors**, in order
    ([formats/plan.md](../../formats/plan.md)). They're not in the
    step's layer key, as the checksum already is.
- **`--chmod=<mode>`** sets or changes the mode of each file and folder
  added, an unpacked archive's contents included. It takes the modes
  `chmod` takes, written as text so a leading `0` is kept. Without it, a file
  from the Mac, an input or a stage keeps its mode, an unpacked file the one
  its archive gives, and a download is `644`, so a downloaded program needs
  `--chmod=755` or `--chmod=+x` to run.
  - **An octal mode** (`755`, `0644`) sets the whole mode of each file and
    folder, as Docker's `ADD --chmod` does. Only the permission bits are
    taken: a mode above `0777` is an error when it's planned (`wrong-kind`).
  - **A symbolic mode** changes each file's and folder's own mode, as
    `chmod u+w` does. It's one or more clauses separated by commas. A clause
    names who it's for (`u`, `g`, `o` or `a`, any of them), then one or more
    operations: `+` adds bits, `-` removes them, `=` sets them. The bits are
    `r`, `w`, `x` and `X`, or another class's bits (`g=u`). `X` is execute
    for a folder, and for a file that some class may already execute, so
    `u=rwX,go=rX` gives folders and programs `755` and other files `644`. A
    clause that names no one is for everyone (`+x` is `a+x`), since a build
    has no umask. The set-ID and sticky bits (`s`, `t`) aren't taken. A mode
    that's neither octal nor this form is an error when it's planned
    (`wrong-kind`).
  - **A folder from a read-only source stays read-only without it**, as
    `cp -p` leaves it, so a later step can't write into it. A disc copied
    with `--chmod=u+w` keeps each mode except that its owner may write.
- **`--unpack[=<path in archive>]`** unpacks the archive. Without it, a file
  is put at `<dest>` as it is: nothing is unpacked unless the step asks.
  The source must be a file, not a folder.
  - **On its own, it unpacks all of the archive** into the folder `<dest>`,
    merged into one already there. **Given a path, it takes just that file or
    folder**, a folder with everything beneath it. That file or folder is then
    placed as a source is, so a folder named `ScummVM.app` goes at
    `<dest>`, or into `<dest>` when that's a folder already. A path written
    ending in `/` or `/.` (`--unpack=bass-cd-1.2/`) adds what's in that folder.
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
    ([extensions/extension-points.md § "REGISTER UNPACKER"](../../extensions/extension-points.md#register-unpacker)),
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
    registered unpacker. One nothing can unpack, or a path it doesn't hold,
    fails the step.
  - **An entry is never put outside `<dest>`**: an entry with an absolute
    path, or with `..` in its path, fails the step, naming the entry. A
    symlink is kept as it is, and one leading out of the app fails the
    build as any does ([cli/build.md § "Signing"](../../cli/build.md#signing)).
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
  ([What a build may reach](../stores.md#what-a-build-may-reach),
  [building/what-builds-keep.md](../../building/what-builds-keep.md#layers)).
  With any other source it's an error (`rebuild-without-store`).
- **No layer is kept after it**: a download is in the download cache
  already, and the rest is a copy or an unpack, quick to do again
  ([The layer cache](../../building/what-builds-keep.md#layers)).

</details>

<details>
<summary>How a folder is hashed: the folder checksum (NAR)</summary>

**The folder checksum** is Nix's NAR hash, borrowed rather than invented:
hashing a folder needs one fixed way to write it out as bytes, and NAR is a
published one
([Nix Archive (NAR) format](https://nix.dev/manual/nix/latest/protocols/nix-archive)).
`wrappa hash <path>` prints it ([cli/hash.md § "wrappa hash"](../../cli/hash.md)),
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

</details>

<details>
<summary>Errors</summary>

| Check id | When |
| --- | --- |
| [`download-needs-a-name`](../../check-ids.md#download-needs-a-name) | A URL whose path ends in `/` is added to a `<dest>` that ends in `/` too. |
| [`mirror-without-checksum`](../../check-ids.md#mirror-without-checksum) | `--mirror` is given without `--checksum`. |
| [`mirror-not-a-download`](../../check-ids.md#mirror-not-a-download) | `--mirror` is given and the source isn't a download. |
| [`accept-license-without-unpack`](../../check-ids.md#accept-license-without-unpack) | `--accept-license` is given without `--unpack`. |
| [`rebuild-without-store`](../../check-ids.md#rebuild-without-store) | `--rebuild-on-contents-change=false` is given and the source isn't in a store. |
| [`wrong-kind`](../../check-ids.md#wrong-kind) | A `--chmod` mode is neither octal up to `0777` nor `chmod`'s symbolic form, or a bare `--unpack` comes before another. |
| [`unpack-not-a-file`](../../check-ids.md#unpack-not-a-file) | `--unpack` is given and the source is a folder. |
| [`file-missing`](../../check-ids.md#file-missing) | A source on the Mac isn't there. |
| [`path-not-allowed`](../../check-ids.md#path-not-allowed) | A source outside the app the build may not read. |
| [`request-not-allowed`](../../check-ids.md#request-not-allowed) | A URL no checksum pins and nothing allows. |

</details>
