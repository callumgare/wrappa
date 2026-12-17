# OpenTTD with OpenGFX

[OpenTTD](https://www.openttd.org), the open-source transport game, with
OpenGFX, its free base graphics. The build downloads both from OpenTTD's
own CDN, pinned by the checksums OpenTTD publishes beside them.

This app hasn't been opened and played through yet: if something misbehaves,
say so in an issue.

## Build it

```sh
wrappa build app.wap --out OpenTTD.app
```

The first build downloads about 18 MB: OpenTTD's disk image and OpenGFX's
zip. Both are kept in wrappa's download cache, so a rebuild downloads
nothing.

## What it shows

- Two pinned downloads, one unpacked from a disk image
  (`--unpack=OpenTTD.app`) and one a single file taken out of a zip
  (`--unpack=opengfx-7.1.tar`)
- A store for OpenTTD's settings, saved games, autosaves and screenshots.
  OpenTTD is given its config file in the store with `-c`, and keeps the
  rest beside it. Its
  [directory structure guide](https://github.com/OpenTTD/OpenTTD/blob/15.3/docs/directory_structure.md)
  says where it keeps each kind of file, and that base graphics go in a
  `baseset` folder
- A `LAUNCH` block that copies OpenGFX into the store the first time the
  app is opened, and leaves it alone after
