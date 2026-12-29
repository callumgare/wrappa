# Writing a handler in Swift

`WrappaExtensionKit` is a library for writing an executable handler in
Swift, a product of wrappa's own package: a handler's package depends on
wrappa's by URL and links only it
([swift-api.md § "Where it lives"](../swift-api.md#where-it-lives)). Any
language can implement the [protocol](protocol/messages.md); the kit is
a convenience. A code instruction is written as **one function, which runs
when it's planned and when it's built**, so what's declared and what's done
can't drift apart:

```swift
import WrappaExtensionKit

@main struct InstallFonts: WrappaInstruction {
  static let keyword = "INSTALL-FONTS"
  @Option(name: "fonts", kind: .list(of: .text)) var fonts: [String]

  func body(_ step: any StepContext) async throws {
    for font in fonts {
      let (url, hash) = try Catalogue.lookup(font)
      try await step.add(url, to: "SharedSupport/fonts/", checksum: hash, unpack: true)
    }
    let table = try await step.fsAccess("/Library/Fonts/fonts.table", checksum: tableHash)
    try await step.work("rewrite font table") { try rewriteFontTable(in: step.tree(), from: table) }
    try await step.run("fc-cache -f SharedSupport/fonts")
  }
}
```

## When it's planned, built and linted

- **When it's planned**, each instruction (`step.add`, `step.run`,
  `step.edit(_:ini:)` and `step.edit(_:plist:)`, or
  `step.call(_:options:arguments:)` for any instruction) and each need
  (`step.fsAccess(path, checksum:)`, `step.fsAccess(program:)`,
  `step.networkAccess(url, checksum:)`, `step.download(path, checksum:)`
  and `step.download(path, checksum:, headers:)`,
  `step.unlistedDownloads()`, `step.mount(…)`,
  `step.store(_:write:rebuildOnContentsChange:)`) is recorded, not made,
  and `step.work { … }` is skipped. What a need gives the work (the file
  `step.download` fetched, a store's folder) is a URL it reads when built. The instructions before the first
  `step.work` become instruction statements; from it on, everything is one
  execute step, and its instructions are its calls. One with no `step.work`
  is expanded.
- **When it's built**, it's run from the first `step.work`: the work is
  done, and the calls and downloads are made, in order.
- **When it's linted**, its options are parsed with unknown values marked.
  Reading one that's unknown ends the check, answering that the use can't be
  checked without planning, so a body that's right when planned needs
  nothing more to be linted.
- **The work can start programs**: `step.runProgram(_:arguments:environment:)`
  runs one in the step's sandbox and gives its exit status.
- **A use run as a process** says so with `step.process(ready:stop:)`, which
  gives the step's `ready` and `stop`. Its work calls `step.started(_:pid:)`
  once the program is running, then `step.ready()` if it declared `ready`
  ([protocol/needs.md § "`started`: the process's program"](protocol/needs.md#started-the-processs-program)).
- **Work that changes which calls are made** (a call whose arguments came
  from the tree) makes the two phases differ, and the build's check fails
  the step, naming the call.
- **The kit answers each request with a fresh value**, so its properties
  never carry one request's state into the next. Shared state is only
  what's kept outside it, which must only save time.
- **It's what wrappa's own instructions that do work are written with**:
  `ADD`, `RUN`, `EDIT`, `START`, `STOP`, `WAIT`, `MOUNT`, `UNMOUNT`,
  `TRIGGER` and `APP` use the same `StepContext`
  ([internals/handlers.md § "Two transports, one protocol"](../internals/handlers.md#two-transports-one-protocol)),
  and a third party's statements and calls may include any of them
  ([What it may call](executable-handlers.md#what-it-may-call)).

## What it takes, and where it's used

- **Options and arguments are declared as properties** (`@Option`,
  `@Argument`), each given its name as the `.wap` file writes it, and
  checked when it's linted and planned. Its keyword is `static let
  keyword`, upper case. A property's
  Swift type gives its kind: `String` is `text`, `Int` is `integer`,
  `Double` is `number`, `Bool` is `bool`, an array is a `list` of its
  element's kind. `kind:` gives another (`kind: .text(.appRelativePath)`).
  An optional property may be left out, and one with a default takes it
  when left out. On an array, `@Option(name:, repeating:)` is an option
  given any number of times, and `@Argument(name:, variadic:)` takes every
  argument left. With
  `returns`, `usableIn` and `events`, below, they're its signature, which the kit
  answers `signature` with, without running `body`
  ([Its signature](executable-handlers.md#its-signature)).
- **The kind of handle it returns** is `static var returns: Schema?`,
  `nil` (none) unless it says otherwise, answered as the signature's
  `returns`.
- **Where it can be used** is `static let usableIn: Set<Use>`, `[.build,
  .launch]` unless it says otherwise, answered as the signature's `used-in`
  (`["build", "launch"]`), and `step.usedIn` (`.build` or `.launch`) tells
  one where it's used. The kit refuses a use anywhere else by itself,
  before `body` runs (`INSTALL-FONTS can only be used in a build`).

`InstallFonts` above adds files to the app for good, so it's build-only:

```swift
@main struct InstallFonts: WrappaInstruction {
  static let usableIn: Set<Use> = [.build]   // in a LAUNCH block: "INSTALL-FONTS can only be used in a build"
  …
}
```

## Variables

- **Variables** are read with `step.vars`, the variables as they stand at the
  use (`context.vars`, by the names its handler gives them), and set with
  `step.set(_:to:)`, answered as `sets`
  ([When the build is planned](executable-handlers.md#when-the-build-is-planned)). Both are the
  plan's: `step.vars` is empty when it's linted or built. A set is
  ignored when it's linted, so a body shares its plan's code with its
  check, and refused when it's built or launched, before its work or in
  it, so a body that sets a variable does so only when `step.phase` is
  `.plan`.

## Events

An instruction can say what its work is doing, for an `ON` in its use's `WITH`
([wrapp/variables-and-signals.md § "A code instruction's events"](../wrapp/variables-and-signals.md#a-code-instructions-events)).
It declares its events, each with its data's fields, and triggers them from
its work:

```swift
@main struct InstallFonts: WrappaInstruction {
  static let events = [InstructionEvent("INSTALLED", fields: ["count": .integer])]

  func body(_ step: StepContext) async throws {
    try await step.work("install fonts") {
      …
      try await step.trigger("INSTALLED", ["count": 3])
    }
  }
}
```

- **They're answered as the signature's `events`**, so wrappa knows them
  without running `body`.
- **`step.trigger(_:_:)` works only in the work**, at any point in it. The kit
  refuses it anywhere else.

## Handlers for the other extension points

Each extension point has a protocol of the kit's to conform to:

- **Unpackers** conform to `WrappaUnpacker`: `static matches(_:name:)`, and a `body` for
  their statements.
- **Path schemes** conform to `WrappaPathScheme`: `resolve(_:use:context:)`,
  answering `.notMine`, `.path(_:)` or `.download`, and
  `download(_:into:_:)`, whose needs and calls are declared as a `body`'s are.
- **Command runners** conform to `WrappaCommandRunner`: `resolve(_:context:)`,
  answering `.notMine`, `.rewrite(_:)` or `.handle`, and a `body` for their
  statements. Its `stop(_:pid:)` stops a process it started, and
  `step.belongsTo(_:process:)` hands programs its work started to a process
  that's already running.
- **Editors** conform to `WrappaEditor`, with a `body`.
- **Mount types** conform to `WrappaMountType`: its settings, and the
  statements that place and remove a mount. A type that replaces its target
  moves what's there aside with `step.setAside(_:)`
  ([protocol/needs.md § "The handler's requests"](protocol/needs.md#the-handlers-requests)).
- **Tools** conform to `WrappaTool`: its options, arguments and `returns`, and
  the work it does when run.
- **Watchables** conform to `WrappaWatchable`: its arguments and fields, and
  `watch(_:)`, calling `trigger(_:)` for each thing it finds until it's
  cancelled ([protocol/actions.md § "Watching"](protocol/actions.md#watching)).

## One program, several handlers

- **One program can be several of them**: `@main` on one type serves that
  type alone, under whatever name it's registered with, as a program of one
  type needs none to tell it apart. On a `WrappaHandlerProgram`, listing
  several, it serves each. It answers a request with the type of its
  provider and name (an instruction's or watchable's keyword, a path
  scheme's, mount type's or tool's name), and with an `error` for one it
  doesn't list
  ([Registering one](executable-handlers.md#registering-one)).
- **Its revision** is `static var revision: String?`, sent in `hello`'s
  reply ([protocol/messages.md § "The handshake"](protocol/messages.md#the-handshake)).
  A type is used in-process only when its revision is the program's, so
  one with none (`nil`, unless it says otherwise) never is
  ([swift-api.md § "In-process handlers"](../swift-api.md#in-process-handlers)).

## Different work in a build and a launch

`SetResolution` sets the game's resolution in its settings file. Used while
the app is built, it sets the default in the app; used in a launch, it
changes the person's own copy, in a store's folder, as the app can't be
written to then:

```swift
@main struct SetResolution: WrappaInstruction {
  static let keyword = "SET-RESOLUTION"
  @Option(name: "width") var width: Int
  @Option(name: "height") var height: Int
  @Option(name: "file") var file = "Resources/game/scummvm.ini"   // the settings file
  @Option(name: "as-default") var asDefault = false

  func body(_ step: any StepContext) async throws {
    let values = ["Video.Width": "\(width)", "Video.Height": "\(height)"]
    switch step.usedIn {
    case .build:
      try await step.edit(file, ini: values)
    case .launch:
      if asDefault {
        throw step.refuse("--as-default sets what's built into the app, so it can't be used at launch")
      }
      // --file names a store's folder, known only when the app is opened,
      // so it's read in the work alone
      try await step.work("set resolution") { try Ini.set(values, in: file) }
    }
  }
}
```

```wrapp
STORE settings
REGISTER INSTRUCTION set-resolution tools/set-resolution

SET-RESOLUTION --width=640 --height=480 --as-default   # built in: Resources/game/scummvm.ini

LAUNCH
  SET-RESOLUTION --width=1280 --height=960 --file="${store.settings}/scummvm.ini"   # each launch: the person's copy
  RUN Resources/game/scummvm --config="${store.settings}/scummvm.ini"
END
```

When the app is built, the first is planned for a build and answers with one
`EDIT` of the app's file, which, with no `step.work`, is expanded: wrappa
makes the `EDIT` itself, as a step of the build. The second is planned for a
launch with `--file` unknown, and answers with one execute step, which the
app records for its launch; each time the app is opened, the launcher fills
in the store's folder and asks for the work
([protocol/messages.md § "At launch"](protocol/messages.md#at-launch)).
