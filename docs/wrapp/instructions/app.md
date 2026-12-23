# APP

Says what the app is: its bundle id, its name, its icon and its
entitlements. It runs nothing: the build writes its values into the app's
`Info.plist` after the last step.

```wrapp
APP [--default-id=<id>] [--name=<name>] [--icon=<path>] [--icon-checksum=sha256:<hash>] [--entitlement=<key>]… [--executable=<path> [--store=<store>]…]
```

```wrapp
APP --name="Stay Awake" --default-id=com.example.stay-awake
APP --icon=Resources/scummvm.icns                # an icon already in the app
APP --icon=/Users/me/icons/putty.icns \
    --icon-checksum=sha256:7be0…                  # an icon copied in from the Mac

# Part of the wine module's WINE::INSTALL
APP --entitlement=com.apple.security.cs.allow-unsigned-executable-memory \
    --entitlement=com.apple.security.cs.allow-dyld-environment-variables

# A caller's own launcher, and the stores it finds by name
APP --executable=MacOS/my-launcher \
    --store=saves --store=wine::prefix-data --store=wine::temp --store=wine::gstreamer
```

| Option | Does |
| --- | --- |
| `--default-id=<id>` | The app's bundle id, when whoever runs the build gives none. |
| `--name=<name>` | The app's name. |
| `--icon=<path>` | The app's icon, an `.icns`. |
| `--icon-checksum=sha256:<hash>` | Pins the icon, as `ADD --checksum` pins a file. |
| `--entitlement=<key>` | Gives the app an entitlement, set to `true`. |
| `--executable=<path>` | A program in `MacOS/` that runs in place of wrappa's launcher. |
| `--store=<store>` | With `--executable`: a store that program can find by its name. |

**Good to know**

- **An app needs an id**: the caller's (`wrappa build --app-id`), or
  `--default-id`. With neither, the build fails.
- Each `APP` changes only what it gives, so several can build up one app.
  Entitlements add up; for every other value, the last one wins.
- An icon outside the app's `Resources/` is copied into it, as macOS looks
  for a bundle's icon only there.
- Without an icon, the app has wrappa's generic app icon.
- The icon's artwork needs a transparent margin around it, as on macOS's
  icon grid. macOS shows artwork that fills the whole image shrunk, on a
  grey rounded square.

<details>
<summary>Full rules: the icon, the id, entitlements, another executable, and Info.plist</summary>

- **`--icon=<path>`** is the app's icon, an `.icns`. The build sets it as the
  app's icon: `CFBundleIconFile` in `Info.plist`, its path from
  `Resources/` (`scummvm.icns`, `icons/scummvm.icns`). Its path is an
  [any path](../../glossary.md#any-path): relative, in the app from its
  `Contents/`; absolute, the Mac's; a scheme's (`stage://…`); or an
  input's (`--icon=${input.icon}`).
  - **One in the app's `Resources/`**, or a folder in it, is used where it is.
  - **Any other is copied in** to `Resources/<its file name>`, replacing a
    file already there. One elsewhere in the app is copied, not moved. One
    outside the app is read only if it's allowed, as an `ADD`'s source is:
    an allowed path, inside an input's path, or pinned by `--icon-checksum`
    ([isolation.md](../../isolation.md#paths-outside-the-app)). It's checked
    when planned, as a step's path is: one that isn't allowed, or isn't
    there, fails the plan at the `APP` (`path-not-allowed`, `file-missing`).
  - **One in the app is checked only when it's built**: an icon the build
    doesn't find there fails the build (`file-missing`), so `lint` can't
    report it.
  - **One that isn't an `.icns` is a warning** (`icon-not-icns`), by its
    contents, whatever its name ends in, as macOS won't show it. One outside the
    app is checked when planned, one in it when it's built.
  - **Why `Resources/`**: it's a limit of macOS, not a choice. The
    system looks for a bundle's icon only in its `Resources/` folder
    ([Apple's Information Property List Key Reference, `CFBundleIconFile`](https://developer.apple.com/library/archive/documentation/General/Reference/InfoPlistKeyReference/Articles/CoreFoundationKeys.html)).
    An icon in a folder inside `Resources/` is shown, but one elsewhere in
    `Contents/`, or named by an absolute path, gives the generic icon.
  - **The `.icns` is used as it is.** macOS expects each of its images to
    hold the artwork in a square 824/1024 of the image's width, centred,
    with a transparent margin around it
    ([Apple's Human Interface Guidelines, App icons](https://developer.apple.com/design/human-interface-guidelines/app-icons)).
    Xcode's `actool` makes an `.icns` that way from an Icon Composer
    document. macOS shows artwork that fills the whole image as a legacy
    icon: shrunk, on a grey rounded square.
  - **The caller's icon wins** (`wrappa build --icon`), as its id does.
  - **Without either**, the app has wrappa's generic app icon, which ships
    with the launcher.
- **`--icon-checksum=sha256:<hash>`** pins the icon, the SHA-256 of its bytes,
  as `ADD --checksum` pins a file. An icon that doesn't match fails the
  build, naming it, with the code an `ADD --checksum` mismatch has
  (`step-failed`), and one outside the app that it pins needs no other
  allowing. It pins `APP`'s icon only, never the caller's.
- **`--name=<name>`** is the app's name.
- **`--default-id=<id>`** is the app's bundle id when whoever runs the build
  gives none.
  - **The caller's id always wins** (`wrappa build --app-id`).
  - **With neither, the build fails** rather than name an app by accident.
  - **`wrappa` isn't one**, in any case (`Wrappa` too), whether it's given
    by `--default-id` or by the caller, as it would share the folders wrappa
    keeps stores shared by key in ([stores.md § "Where each lives"](../stores.md#where-each-lives)).
    It isn't a reverse-DNS bundle id anyway. An `APP` giving it fails `lint`
    and the plan at the `APP`; the caller giving it fails the plan, so a
    build fails before its first step.
- **`--entitlement=<key>`** gives the app an entitlement, set to `true`,
  as many as needed: what the hardened runtime otherwise refuses, such as
  Wine's need to write code into memory
  (`com.apple.security.cs.allow-unsigned-executable-memory`). Every
  executable the build signs is signed with them, the launcher included
  ([cli/build.md § "Signing"](../../cli/build.md#signing)).
  - **They add up, rather than the last winning**: each `APP` adds to the
    set, through `FROM` and from the top level, so `wine::macfixes-11.23-build4` declares
    what Wine needs and a stage built from it adds its own. None is ever
    taken away.
  - **The plan lists the whole set**
    ([formats/plan.md](../../formats/plan.md)), so what the app is
    allowed is seen before it's built.
- **`--executable=<path>`** makes a program in the app the app's executable
  (`CFBundleExecutable`) in place of wrappa's
  [launcher](../../glossary.md#launcher), which is then not put in the app at
  all. It's for a [caller](../../glossary.md#caller)'s own launcher that runs the app itself
  (`APP --executable=MacOS/my-launcher`), until wrappa's launch
  can do what it does
  ([own-launcher.md § "A launcher of your own"](../../own-launcher.md)).
  - **It's a path in the app's `MacOS/`**, as macOS looks for a bundle's
    executable only there, once `.` and `..` are taken out
    (`MacOS/../Resources/x` isn't), and must be an executable file once the
    app is built, or the build fails.
  - **The app then holds nothing of wrappa's launcher**: no
    `MacOS/wrappa-launcher` and no launcher revision in its `Info.plist`,
    even when its tree was cloned from an app that had them (`FROM <path>`),
    so nothing reading the app takes it for one wrappa's launcher runs.
  - **A target that has one has no `LAUNCH`**: nothing would run it, so
    both together fail the plan, and `lint`.
  - **Without it, the app's executable is always wrappa's launcher**,
    written fresh by every build. A `CFBundleExecutable` already in the
    tree's `Info.plist` (one cloned from an app with `FROM <path>`) never
    counts, so an update never keeps an old launcher by accident.
- **`--store=<store>`**, as many as needed, names a
  [store](../../glossary.md#store) the app's program can find by its name
  ([own-launcher.md § "A launcher of your own"](../../own-launcher.md)).
  It takes a store, so it's a [handle](../../glossary.md#handle) written bare.
  - **Only with `--executable`**, on the same `APP`: without it, `lint`
    fails. wrappa's launcher finds the stores its `LAUNCH` uses already.
  - **Each is a store declared where the target can see it**, a module's
    written through its namespace (`--store=wine::prefix-data`). One that
    isn't declared fails the plan.
  - **Never a session store**: `lint` fails it. An `APP --executable` app
    has no launch of wrappa's, so nothing makes or removes a session for
    its program, and the store's folder would have no path.
  - **The app records each one**, with the stores the build uses, in its
    `launch.json` ([formats/plan.md § "Its schema"](../../formats/plan.md#its-schema)),
    and those are the only stores its program finds by name.
- **For each other value, the last `APP` a stage reaches wins** (`--icon` and
  `--icon-checksum` together, as one, and `--executable` and its `--store`s
  together, as one), inherited
  through `FROM`. So `APP --name=PuTTY --icon=a.icns` then `APP --icon=b.icns`
  keeps the name `PuTTY` and the icon `b.icns`. The top level reaches its
  [`FROM`](from.md) stage's `APP`s where its `FROM` is, so its own `APP`s
  below it win, and those above it lose, which `lint` warns of.
- **It isn't a step**: the plan records it, so it changes no layer key, and
  the build writes its values into the app's `Info.plist`, copying the icon
  in first if it needs to, after the last step. It merges them in: an
  `Info.plist` the tree already has (one a step made with
  `EDIT Info.plist --create --plist=…`, or one cloned with `FROM <path>`)
  keeps its other keys, and only the keys `APP` and wrappa set are
  replaced (`CFBundleIdentifier`, `CFBundleName`, `CFBundleIconFile`,
  `CFBundleExecutable` and wrappa's own).
  - **The other keys a bundle needs are set only when missing**:
    `CFBundlePackageType` (`APPL`), `CFBundleInfoDictionaryVersion` and
    `LSMinimumSystemVersion`, which is raised to `15.0` when it's lower
    (compared as a version, so `10.13` is lower), as the launcher needs
    macOS 15.
  - **`CFBundleIconName` is removed whenever an icon is given** (by `APP`
    or the caller), as macOS would show the icon it names, the generic one,
    in place of `CFBundleIconFile`'s.
  - **The file keeps its format**: a binary `Info.plist` stays binary, and
    an XML one XML. One in the old OpenStep format, which can be read but
    not written, is written as XML.

</details>

<details>
<summary>Errors</summary>

| Check id | When |
| --- | --- |
| [`no-app-id`](../../check-ids.md#no-app-id) | The app has no id: neither the caller's nor `--default-id`. |
| [`reserved-app-id`](../../check-ids.md#reserved-app-id) | The app's id is `wrappa`, the caller's or `--default-id`. |
| [`path-not-allowed`](../../check-ids.md#path-not-allowed) | An icon outside the app isn't allowed. |
| [`file-missing`](../../check-ids.md#file-missing) | The icon isn't there: one outside the app when planned, one in it when built. |
| [`icon-not-icns`](../../check-ids.md#icon-not-icns) | A warning: the icon isn't an `.icns`. |
| [`app-store-needs-executable`](../../check-ids.md#app-store-needs-executable) | `--store` is given on an `APP` with no `--executable`. |
| [`app-store-session`](../../check-ids.md#app-store-session) | `--store` names a session store. |
| [`undeclared-name`](../../check-ids.md#undeclared-name) | `--store` names no store declared above. |
| [`launch-and-executable`](../../check-ids.md#launch-and-executable) | A target reaches a `LAUNCH` and has an `APP --executable`. |
| [`no-launch`](../../check-ids.md#no-launch) | A target reaches no `LAUNCH` and has no `APP --executable`. |
| [`overridden-by-from`](../../check-ids.md#overridden-by-from) | A warning: a top-level `APP` value above `FROM` that the stage's `APP` replaces. |

</details>
