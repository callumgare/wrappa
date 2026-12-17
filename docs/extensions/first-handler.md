# Tutorial: your first executable handler

In this tutorial we'll write an instruction of our own in Swift, register it
in a `.wap` file and build an app with it. The instruction is
`WRITE-SCRIPT`: it writes a shell script into the app from lines given in
the `.wap` file, and makes it runnable. The app it builds, *Awake for an
Hour*, says "Staying awake for an hour" and keeps your Mac awake for that
long.

A program that serves an instruction is an
[executable handler](../glossary.md#executable-handler), and the
instruction is a [code instruction](../glossary.md#code-instruction). We'll
write ours with `WrappaExtensionKit`, the library wrappa offers for writing
handlers in Swift.

You'll need [wrappa installed](../guide/start/install.md), Xcode, and a
`.wap` file or two behind you ([your first app](../guide/start/first-app.md)
is enough). If a block of statements you already have would do the job,
you don't need a program:
[Write your own instruction](../guide/how-to/write-your-own-instruction.md)
shows that simpler way.

## Make the package

The handler is a Swift package of its own. Make a folder to work in, with a
folder for the package inside it:

```sh
mkdir -p first-handler/write-script/Sources/write-script
cd first-handler/write-script
```

Make `Package.swift` in `write-script`, holding this:

```swift
// swift-tools-version: 6.0
import PackageDescription

let package = Package(
  name: "write-script",
  platforms: [.macOS(.v15)],
  dependencies: [
    .package(url: "https://github.com/callumgare/wrappa", branch: "main")
  ],
  targets: [
    .executableTarget(
      name: "write-script",
      dependencies: [.product(name: "WrappaExtensionKit", package: "wrappa")]
    )
  ]
)
```

The package depends on wrappa's and links only its `WrappaExtensionKit`
library ([WrappaExtensionKit](executable-handlers.md#wrappaextensionkit)).
wrappa has no release yet, so we follow its `main` branch.

## Write the instruction

Make `Sources/write-script/WriteScript.swift`, holding this:

```swift
import Foundation
import WrappaExtensionKit

@main struct WriteScript: WrappaInstruction {
  static let keyword = "WRITE-SCRIPT"
  static let usableIn: Set<Use> = [.build]

  @Argument(name: "path", kind: .text(.appRelativePath)) var path: String
  @Argument(name: "lines", variadic: .text) var lines: [String]

  func body(_ step: any StepContext) async throws {
    if lines.isEmpty {
      throw step.refuse("WRITE-SCRIPT needs at least one line for the script")
    }
    let script = (["#!/bin/sh"] + lines).joined(separator: "\n") + "\n"
    let path = path
    try await step.work("write \(path)") {
      let file = try step.tree().appending(path: path)
      try FileManager.default.createDirectory(
        at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
      try script.write(to: file, atomically: true, encoding: .utf8)
      try FileManager.default.setAttributes(
        [.posixPermissions: 0o755], ofItemAtPath: file.path)
    }
  }
}
```

What the parts do:

- `keyword` is the instruction's name, in upper case.
- `usableIn` says it's used only while the app is built, since it writes
  into the app ([Where it can be used](executable-handlers.md#where-it-can-be-used)).
- The two `@Argument` properties are what a statement gives it. The first
  is a path in the app. The second takes every argument after it, each a
  line of the script.
- `body` runs when the file is linted, when the build is planned, and
  again when it's built. Until it's built, `step.work` is skipped. When
  it's built, the work runs and writes the file into the app's tree.

Build it:

```sh
swift build
```

SwiftPM fetches wrappa's package the first time, then builds. The last line
it prints is `Build complete!`, with how long it took. The program is at
`.build/debug/write-script`.

## Use it in a `.wap` file

Make the app's folder beside the package, with a `tools` folder for the
handler, and copy the program in:

```sh
cd ..
mkdir -p awake/tools
cp write-script/.build/debug/write-script awake/tools/
cd awake
```

Make `app.wap` in `awake`, holding this:

```dockerfile
APP --name="Awake for an Hour" --default-id=com.example.awake-for-an-hour
REGISTER INSTRUCTION write-script tools/write-script

WRITE-SCRIPT MacOS/awake.sh \
    "say Staying awake for an hour" \
    "exec caffeinate -d -i -t 3600"
LAUNCH MacOS/awake.sh
```

`REGISTER INSTRUCTION` gives the instruction its name and the program that
serves it ([Code instructions](executable-handlers.md#code-instructions)).
Below it, `WRITE-SCRIPT` is used like any other instruction. `say` and
`caffeinate` both come with macOS.

## Check it

Ask wrappa to check the file:

```sh
wrappa lint app.wap
```

wrappa refuses:

```text
app.wap:2:35: error[path-not-allowed]: the handler /Users/you/first-handler/awake/tools/write-script is outside the app, and nothing allows reading it: allow it or its folder (--allow-path), or pin it with --checksum
app.wap:4:1: note: WRITE-SCRIPT isn't checked: its REGISTER failed
```

A handler is a file of your Mac's. A build reads it only when something
allows it, as with any other file outside the app
([Registering one](executable-handlers.md#registering-one)). Allow it:

```sh
wrappa lint app.wap --allow-path tools/write-script
```

This time wrappa prints nothing: the file is fine. To check the use, wrappa
asked our program for the instruction's
[signature](../glossary.md#signature), then ran its `body`.

Let's see that check catch a mistake. Delete the two quoted lines, so the
statement is `WRITE-SCRIPT MacOS/awake.sh`, and lint again. wrappa reports
the refusal our `body` throws:

```text
app.wap:4:1: error[refused]: the handler /Users/you/first-handler/awake/tools/write-script refused describe: WRITE-SCRIPT needs at least one line for the script
```

Some mistakes never reach `body`. Put the lines back, then give it an
option it doesn't declare: `WRITE-SCRIPT --mode=755 MacOS/awake.sh \`.
wrappa refuses from what the program declared:

```text
app.wap:4:14: error[unknown-option]: WRITE-SCRIPT has no option --mode
```

Take `--mode=755` out again before going on.

## See the plan

```sh
wrappa plan app.wap --allow-path tools/write-script
```

```text
APP --name="Awake for an Hour" --default-id=com.example.awake-for-an-hour    # app.wap:1
REGISTER INSTRUCTION write-script tools/write-script    # app.wap:2
WRITE-SCRIPT MacOS/awake.sh "say Staying awake for an hour" "exec caffeinate -d -i -t 3600"    # app.wap:4
  › write-script: write MacOS/awake.sh
LAUNCH MacOS/awake.sh    # app.wap:7
LAUNCH MacOS/awake.sh    # app.wap:7
needs at least what 1 step writes
```

Notice the line under `WRITE-SCRIPT`. It's our `step.work`, by the label we
gave it, and it's one step of the build
([When the build is planned](executable-handlers.md#when-the-build-is-planned)).

## Build the app

```sh
wrappa build app.wap --out "Awake for an Hour.app" --allow-path tools/write-script
```

```text
build started
stage (top level) started
#- [-/1] APP --name="Awake for an Hour" --default-id=com.example.awake-for-an-hour
#- [-/1] REGISTER INSTRUCTION write-script tools/write-script
#1 [1/1] WRITE-SCRIPT MacOS/awake.sh "say Staying awake for an hour" "exec caffeinate -d -i -t 3600"
#1 ran 0.0s
#- [-/1] LAUNCH MacOS/awake.sh
stage (top level) built
signing (ad hoc)
signed (ad hoc)
installed /Users/you/first-handler/awake/Awake for an Hour.app
build succeeded in 0.2s
```

`WRITE-SCRIPT` is step `#1`. This time its work ran. Look at what it wrote:

```sh
ls -l "Awake for an Hour.app/Contents/MacOS/"
cat "Awake for an Hour.app/Contents/MacOS/awake.sh"
```

```text
-rwxr-xr-x@ 1 you  staff        70 Dec 17 13:54 awake.sh
-rwxr-xr-x@ 1 you  staff  10819936 Dec 17 13:54 wrappa-launcher
```

```text
#!/bin/sh
say Staying awake for an hour
exec caffeinate -d -i -t 3600
```

The script is there, runnable (`rwx`), beside wrappa's launcher. Open the
app with `open "Awake for an Hour.app"`. Your Mac says "Staying awake for an
hour", and `caffeinate` keeps it awake for an hour. Quit it from the Dock
before going on: a build can't replace an app that's running
([wrappa build](../cli.md#wrappa-build)).

## Change the handler and rebuild

Let's make the script stop at its first failing command. In
`WriteScript.swift`, add `set -e` after the shebang:

```swift
let script = (["#!/bin/sh", "set -e"] + lines).joined(separator: "\n") + "\n"
```

Build the program again and copy it into the app's folder:

```sh
(cd ../write-script && swift build)
cp ../write-script/.build/debug/write-script tools/
```

Then build the app again, with the same command as before. Notice that
step `#1` says `ran` again, though `app.wap` didn't change:

```text
#1 [1/1] WRITE-SCRIPT MacOS/awake.sh "say Staying awake for an hour" "exec caffeinate -d -i -t 3600"
#1 ran 0.0s
```

A step's cache key covers its handler's program, so a changed program runs
the step again
([When it's built](executable-handlers.md#when-its-built)). Build once more
without changing anything, and it says `#1 restored` instead. The app's
script now has `set -e` as its second line.

## What we built

We've written a code instruction in Swift, registered it, watched `lint`
check it and `plan` show its work, and built an app whose script it wrote.

Next:

- [Executable handlers](executable-handlers.md): everything a handler can
  do, such as adding files with `step.add`, running commands with
  `step.run`, and declaring what its work needs to read.
- [The extension protocol](extension-protocol.md): the messages wrappa and a
  handler exchange, for writing one in another language.
- [Extension points](extension-points.md): the other things a handler can
  serve, such as unpackers and path schemes.
