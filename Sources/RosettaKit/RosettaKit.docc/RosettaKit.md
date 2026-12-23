# ``RosettaKit``

Check for Rosetta on Apple silicon, and have macOS offer it.

## Overview

``RosettaInstaller`` checks whether this Mac can run x86_64 code, opens the
`rosetta` core module's helper through Launch Services, so macOS offers to
install Rosetta, and waits until it's installed. It uses no AppKit and knows
nothing of `.wap` files, so a caller's own launcher can do what the module's
`ROSETTA::REQUIRE` does at launch.

```swift
import RosettaKit

let rosetta = RosettaInstaller()
if await !rosetta.isInstalled() {
  let helper = Bundle.main.bundleURL.appending(path: "Contents/" + RosettaInstaller.helperPath)
  try await rosetta.waitUntilInstalled(openingHelper: helper) { showWaitingForRosetta() }
}
```

- ``RosettaInstaller/isInstalled()`` is the check `ROSETTA::REQUIRE` makes. It's
  true on an Intel Mac.
- ``RosettaInstaller/openHelper(at:)`` opens the helper the build's
  `ROSETTA::REQUIRE` put in the app, at `Contents/Helpers/Install Rosetta.app`
  (``RosettaInstaller/helperPath``). It fails when the helper isn't there.
- ``RosettaInstaller/waitUntilInstalled(openingHelper:interval:whileWaiting:)``
  does both, then waits, with no time limit. It tells the caller once that it's
  waiting, so the caller can say so, as wrappa's launcher does in its log.
  Cancelling its task ends the wait at once, as quitting ends a launch's.

It's plain Swift, depending on none of wrappa's other targets. Opening a Wine
session with `WineKit` doesn't check for Rosetta, so a launcher that runs Wine
does this first (docs/own-launcher.md § "Wine and Rosetta").
