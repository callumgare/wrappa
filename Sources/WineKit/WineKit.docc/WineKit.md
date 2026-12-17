# ``WineKit``

Wine on macOS, as an app needs it: prefixes, running programs, the registry,
drives and shutting Wine down.

## Overview

`WineKit` is plain Swift that knows nothing of `.wap` files and uses no
AppKit. The `wine` core module is built on it, and a caller's own launcher
uses it directly, opening a ``WineSession`` through the same code the
module's launch runs.

- ``WineInstallation`` and ``WineVersion``: a Wine laid into an app, and
  what it can do.
- ``WinePrefix``, ``PrefixImage`` and ``PrefixRecord``: the Windows
  installation Wine runs programs in, kept in a disk image, and its record.
- ``WineCommand`` and ``WineEnvironment``: running a program, and what it
  runs with.
- ``RegistryFile`` and ``RegistryLayers``: reading and layering the
  registry.
- ``WineServer``: shutting Wine down.

## Topics

### Essentials

- <doc:OwnLauncher>
