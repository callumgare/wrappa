# ``WineHostKit``

Wine's host mode: a program's windows shown as the app's own.

## Overview

`WineHostKit` builds on `WineKit` and adds host mode, with AppKit. Its
service, ``WineHostService``, is what Wine's Mac driver connects to, and its
host, ``WineWindowHost``, shows the program's windows in the app. The
protocol's C header comes with it, as the module `WineHostProtocol`, whose
structs its messages carry.

The `wine` core module never links it: a caller's own launcher does.

## Topics

### Essentials

- <doc:HostMode>
