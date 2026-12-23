# EDIT

Changes settings in a file: keys in an `.ini` file or a property list, or
what a module's editor edits, such as Windows' registry with the wine
module.

```wrapp
EDIT <file, folder or glob> --ini=<section>.<key>=<value>… [--keys-must-exist] [--create]
EDIT <file> --plist=<key>[:<type>]=<value>… [--create]
EDIT [<target>] --<editor option>=<value>… [--create]
```

```wrapp
EDIT Resources/dosbox.conf --ini=sdl.fullscreen=true --ini=cpu.cycles=max
EDIT Resources/scummvm.ini --ini=scummvm.language=en  # the [scummvm] section's language key
EDIT Resources/configs/ --ini=sdl.fullscreen=false    # every .ini directly in the folder
EDIT "C:\OpenTTD\*.ini" --ini=misc.fullscreen=0       # with the wine module, each match
EDIT Info.plist --create --plist=NSHighResolutionCapable:bool=true   # the build writes the rest of it after the last step
```

| Option | Does |
| --- | --- |
| `--ini=<section>.<key>=<value>` | Sets a key in an `.ini` file's section, adding the key or section if it's missing. |
| `--keys-must-exist` | With `--ini`: fails the step when a key isn't in the file already. |
| `--plist=<key>[:<type>]=<value>` | Sets a top-level key of a property list; `<type>` is `bool`, `int`, `real` or `string`. |
| `--create` | Makes the file if it isn't there. |

**Good to know**

- **What `EDIT` changes is decided by its options**, each an editor's
  ([extensions/extension-points.md § "REGISTER EDITOR"](../../extensions/extension-points.md#register-editor)).
  `--ini` and `--plist` are wrappa's own; a module can register more, as
  the wine module does for Windows' registry
  (`EDIT --registry="HKCU\Software\…\DllOverrides\comdlg32=native,builtin"`).
- Everything the step doesn't change in an `.ini` file is kept as it was:
  comments, blank lines, order, line endings and encoding.
- A property list is rewritten, so an XML file's comments and layout
  aren't kept.
- In a `LAUNCH` block, it edits only files in the launch's stores, as the
  app is never written to once built.

<details>
<summary>Full rules: editors, targets, <code>--ini</code>, <code>--plist</code>, <code>--create</code> and launches</summary>

- **An `EDIT` uses one editor**: options of two (`--ini` and `--plist`) are
  an error, as is an option no editor in the stage takes.
- **Its target is a file or a folder**, as its editor takes (or a glob,
  for `--ini`), and a path in the app as everywhere. It may be left out when the editor has a default
  target, which the plan shows; otherwise it's required. `--ini` and
  `--plist` have none.
- **`--create`** is `EDIT`'s own, given to every editor.

- **`--ini=<section>.<key>=<value>`** changes each setting of an `.ini` in
  its section, or adds it at the section's end, adding the section at the
  file's end if it has none. How the file is read, and how an untidy one is
  edited, is below ("The `.ini` dialect").
  - **Its target is a file, a folder or a glob**:
    - **A file** is edited as it is, whatever its name.
    - **A folder** means every `*.ini` directly in it, not in its
      subfolders, the extension matched ignoring case (`.INI`), and a name
      starting with `.` (an AppleDouble `._dosbox.ini`) left out, as a glob
      leaves it.
    - **A glob** uses `*` and `?` in the last part of the path only
      (`Resources/configs/*.conf`, `"C:\OpenTTD\*.ini"`), as a `wine::link` mount's
      target does ([modules/wine/drives-and-links.md § "Links"](../../modules/wine/drives-and-links.md#links)).
      Each matches as a shell's does: `*` any run of characters, `?` any
      one, case as written, a name starting with `.` only by a pattern
      starting with `.`; and only files match.
    - **No file matched** fails the step, naming the pattern, or the
      folder for a folder with no `*.ini` in it.
    - **Each file is edited as one file would be**, by the rules below.
      `--keys-must-exist` applies to each.
  - **It's split at the first `.` and the first `=` after it**: the section
    is what's before the `.`, the key what's between, and the value the
    rest, `=`s and `.`s included. So a section's name can't hold a `.`, and a
    key's can't hold a `=`. An empty section (`--ini=.language=en`) is the
    keys above the first section.
  - **`--keys-must-exist`**: each setting must already be in the file, or the
    step fails naming those that aren't. It's `--ini`'s alone: with
    `--plist` it's an error.
- **`--plist=<key>[:<type>]=<value>`** sets each top-level key of a
  property list, split at the first `=`, and the key at its last `:` when
  a type follows it: `bool`, `int`, `real` or `string`.
  - **A key that's already in the file keeps its type**: a boolean takes
    `true` or `false`, an integer or real a number, and a string any text;
    one that doesn't parse as its type fails the step, and so does a
    `:<type>` that isn't the key's. One of another type (an array, a
    dictionary, a date, data) can't be set.
  - **A number is read strictly**: an integer key or `:int` takes a whole
    number only (`1.0` fails the step), and a real key or `:real` takes an
    integer too (`1` is `1.0`).
  - **The file's top level must be a dictionary**: one whose top level is
    anything else fails the step.
  - **A new key is set as its `:<type>` says**:
    `--plist=NSHighResolutionCapable:bool=true` writes `<true/>`. Without
    one, it's a string.
  - **The file keeps its format**: an XML property list stays XML, a binary
    one binary. It's rewritten, not edited line by line: an XML file's
    comments, layout and order of keys aren't kept.
  - **A real that can't be stored fails the step**: one too large or too
    small for a double (`1e400`, `1e-400`).

  > **Not yet supported:** setting a nested key, or a value of a type other
  > than these four.
- **`--create`** makes the file if it isn't there, and any folders above
  it in the app: an empty `.ini`, or an XML property list holding an empty
  dictionary. Without it, the file must exist. It takes a file only: with
  an `--ini` folder or glob there's no one file to make, so it's an error,
  found when the build is planned for a glob, which the statement shows, and
  failing the step for a folder, which only the tree does.
- **A read-only file is edited all the same**, made writable for the
  write and its mode put back, as a `RUN` as root could edit it.
- **In a `LAUNCH` block, it edits a file in one of the launch's stores**,
  as the app is never written to once built
  ([The block form](launch.md#the-block-form)):

  ```wrapp
  STORE settings --key=com.example.dosbox.settings
  LAUNCH
    RUN [ -e "${store.settings}/dosbox.conf" ] || cp Resources/dosbox.conf "${store.settings}/dosbox.conf"
    EDIT ${store.settings}/dosbox.conf --ini=sdl.fullscreen=true
    RUN "Resources/DOSBox Staging.app/Contents/MacOS/dosbox" --conf "${store.settings}/dosbox.conf"
  END
  ```

  - **A target known when planned fails the plan**: a path in the app
    (`launch-writes-app`), or an absolute path on the Mac
    (`launch-edit-outside-stores`), as neither can be in a store, whose
    folder is known only when the app is opened.
  - **A target known when reached** (`${store.settings}/dosbox.conf`,
    `store://settings/dosbox.conf`) must be inside the folder (`contents/`) of
    one of the launch's stores when it's reached, a folder's or a glob's
    matches included, or the step fails, naming it. That's so of one in the
    app, known only when reached (`Resources/${platform.arch}.ini`), too: it
    fails the step, never the plan. Its failure isn't a command's, so a
    `TRY`'s `ELSE` reads `${error.exit-code}` as `null`, and outside one the
    launcher exits 1.
  - **`store://<store>/…` makes its store the launch's**, as
    `${store.<name>}` does, and a `..` in it that leaves the store's
    folder fails the plan when known then (`launch-edit-outside-stores`),
    or the step when reached
    ([paths.md § "`store://`"](../paths.md#store)).
  - **The file is replaced whole**, here and in a build: the new contents
    are written beside it and renamed over it, so a program reading it
    never sees half an edit, keeping its mode. A file with other hard links
    is written in place, so each link still sees it.
  - **An editor's default target** (a module's, when the `EDIT` names
    none) is the editor's to place, as its module says.

</details>

<details>
<summary>The <code>.ini</code> dialect: sections, encodings and untidy files</summary>

- **The dialect is the common one**: a section is a line starting
  (after any spaces) with `[` and holding a `]`. Its name is what's between
  them, ending at the first `]`, and anything after it is ignored
  (`[Video] ; display` is `Video`). A setting is a line `<key>=<value>`,
  with spaces around the `=` and at either end ignored. A line starting with
  `;` or `#` is a comment. Sections and keys
  are matched ignoring case, as Windows reads an `.ini`, so
  `--ini=video.width=1280` changes `Width` in `[Video]`; a setting it adds
  is written as the option gives it. Everything the step doesn't change
  is kept as it was, comments, blank lines and order included; a setting it
  changes keeps its line, written `<key>=<value>`, the key as the file
  had it and the line's indent kept. A setting holding a line break (as
  a `${…}` can give it) fails the step.
- **The file keeps its form**: its line endings and its encoding. Its line
  endings are `\r\n`, `\n` or `\r` (as an old Mac file has), each line
  keeping its own, and the file's first line ending deciding for the lines
  it adds. Its encoding is UTF-8, or UTF-16 with a byte-order mark, little-
  or big-endian, its mark kept (a UTF-8 byte-order mark is kept too). Lines
  it adds follow them, a file whose
  last line has no line ending getting one before them. A new file
  (`--create`) is UTF-8 with `\n`.
- **Text it can't edit fails the step**: a file with a UTF-32 byte-order
  mark, a UTF-16 one of an odd number of bytes, or one holding NUL bytes
  with no UTF-16 mark ("isn't text wrappa can edit: UTF-16 without a
  byte-order mark?").
- **A file in another encoding is edited byte for byte**: one with no
  UTF-16 byte-order mark that isn't valid UTF-8 (Windows-1252, and so
  on). It's read and written as bytes, and its line endings are kept as
  any file's are, as is a UTF-8 byte-order mark it starts with.
  - **Sections and keys are matched ignoring ASCII case** only, as
    nothing says what its other bytes mean.
  - **A value that isn't ASCII fails the step** for such a file, as the
    bytes to write it in can't be known.
- **A file need not be tidy**:
  - **A section or key that appears more than once** has every match
    changed.
  - **A setting that's missing** is added at the end of the last section
    that matches, after its last setting (before any blank lines and
    comments that end the section), or straight after its `[<name>]` line
    when it has none. Above every section (`--ini=.<key>=<value>`), it's
    added after the last setting there in the same way. With no setting
    there, it's added after the other lines there (comments and the like),
    before any blank lines ending them. A section
    added at the file's end has no blank line before it.
  - **A line with no `=` in a section** is kept as it is, and never
    matches a key.
  - **Quotes are part of a value**: `Name="PuTTY"` has the value
    `"PuTTY"`, quotes included, and a value given is written as it is.

</details>

<details>
<summary>Errors</summary>

| Check id | When |
| --- | --- |
| [`two-editors`](../../check-ids.md#two-editors) | Options of two editors are given (`--ini` and `--plist`). |
| [`unknown-option`](../../check-ids.md#unknown-option) | An option no editor in the stage takes. |
| [`create-with-glob`](../../check-ids.md#create-with-glob) | `--create` is given with an `--ini` glob, so there's no one file to make. |
| [`launch-writes-app`](../../check-ids.md#launch-writes-app) | In a launch, the target is a path in the app. |
| [`launch-edit-outside-stores`](../../check-ids.md#launch-edit-outside-stores) | In a launch, the target is an absolute path on the Mac, or a `store://` path whose `..` leaves its store. |

</details>
