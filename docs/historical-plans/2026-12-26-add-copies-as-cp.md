# ADD copies as `cp -Rp` does

Status: implemented 2026-12-26.

Asked by Callum, 2026-12-26: `ADD` copies a file or folder as macOS's `cp -Rp`
does, except that missing parent folders are made (as it does today).

## Rules (the spec's new text)

- **A folder** goes at `<dest>` when nothing is there, or into `<dest>` under its
  own name when `<dest>` is a folder (a link to one followed). Written with a
  trailing `/` (`assets/`), its contents go into `<dest>` instead, which is made
  if missing. Merging into a folder already there is file by file.
- **A file** goes at `<dest>`, or into it under its own name when `<dest>` is a
  folder or ends in `/` (made if missing). Code already did the "is a folder"
  part; the docs said only a trailing `/`.
- **A link at the destination is written through**, as `cp` does: a file onto a
  link to a file replaces the link's target; a link to a folder is that folder.
  The target must be in the app (as every write's), or the step fails.
- **A source that's a link is added as a link**, unless written `link/`, which
  adds the folder it leads to's contents. With `--checksum`, the link is followed
  (what's pinned is what's added, as `wrappa hash` follows it): Callum chose this.
- **Modes and times are kept** (`-p`), on folders too, a folder already there
  included. `--chmod` unchanged: it sets every file and folder added (Callum).
  Downloads stay `644`.
- **A file never replaces a folder, nor a folder a file**: the step fails.
- Bare `--unpack`: the archive's contents into `<dest>` (unchanged).
  `--unpack=<path>`: what it names is placed as a source is.
- **Windows paths**: the wine module keeps a trailing `\` or `/` (it dropped it,
  so `ADD a.exe "C:\Tools\"` made a file named `Tools`).

## Work

1. `FileCopy.add` in `Sources/WrappaCoreInstructions/Files.swift`; `Add.swift`
   passes whether the source ends in `/` and whether it's an unpacked folder.
2. `WineScheme.inTree` keeps the trailing separator.
3. Tests: `FilesTests` cases per rule; build fixtures updated
   (`add-folder-contents-merged`, `add-destination-rule`) and new ones.
4. Every `.wap` with a folder `ADD` into a folder that's there: examples,
   modules, fixtures, docs' examples. Found by running every check part.
5. Docs: `add.md` (rules, Good to know, Docker note), wine drives page, guides
   that describe ADD of a folder; glossary if needed.

## Found in review, and done

- `..` as `<dest>`: `AppTree` judges only a path with no `.` or `..` left in it,
  and a write at a path ending in one starts from its real path.
- A folder merged into a read-only one (a disc's) is made writable only while
  it's merged, then given its mode. `cp` fails there; wrappa doesn't.
- A trailing `/.` means the contents, as for `cp`, for a Mac path
  (`HostPath.full` keeps a `/`) and a `stage://` path (which no longer gains a
  `/` it wasn't written with), and for `--unpack=<path>/`.
- A folder onto a link leading nowhere fails, as for `cp`.

## Left open

- A folder copied from a read-only source keeps its read-only mode, so a later
  step writing into it (`RUN`, `EDIT`, `WINE::DRIVE --label`) fails, as after
  `cp -Rp`. Raised with Callum.
  - *Post-implementation (2026-12-26, Claude, at Callum's decision): kept as
    `cp -p` keeps it. `--chmod` takes `chmod`'s symbolic modes, so a disc is
    added writable with `--chmod=u+w`.*
