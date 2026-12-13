# ``RosettaKit``

Check for Rosetta on Apple silicon, and have macOS offer it.

## Overview

``RosettaInstaller`` checks whether this Mac can run x86_64 code, opens the
`rosetta` core module's helper through Launch Services, so macOS offers to
install Rosetta, and waits until it's installed. It uses no AppKit and knows
nothing of `.wap` files, so a caller's own launcher can do what the module's
`ROSETTA::REQUIRE` does at launch.
