# A DOS game you own, in DOSBox Staging

A DOS game from your own copy, run by [DOSBox Staging](https://www.dosbox-staging.org).
The build downloads DOSBox Staging from its GitHub release, pinned by
checksum. The game is yours: no game comes with this example.

This app hasn't been opened and played through yet: if a game misbehaves,
say so in an issue.

## Build it

Put your game's files in `game/`, then, from this folder:

```sh
wrappa build app.wap --out "DOS Game.app" --allow-path game
```

`--allow-path game` lets the build read the `game/` folder beside the
`.wap` file. If your game is somewhere else, give its folder as the input
instead, and it's copied from there:

```sh
wrappa build app.wap --out "DOS Game.app" --input game="$HOME/Games/my-game"
```

The first build downloads about 45 MB, DOSBox Staging's disk image. It's
kept in wrappa's download cache, so a rebuild downloads nothing.

The app opens DOSBox Staging at the `C:\>` prompt, in your game's folder.
Type the game's command (its `.EXE`, `.COM` or `.BAT` file's name) to start
it.

## What it shows

- An input with a default (`INPUT game --kind=host-relative-path --default=game`),
  and a pinned download unpacked from a disk image
- A settings file made in the build with `EDIT --ini`
- A store mounted over the game's drive in a `LAUNCH` block, with DOSBox
  Staging's `mount -t overlay`. The files the game changes or writes go to
  the store's folder, so its saved games survive a rebuild. The game's own
  files stay as they are
