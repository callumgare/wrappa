# Examples

Whole apps, each a `.wap` file you can build as it is. Every download comes
from its project's official site, pinned by checksum, so you build each app
for yourself and wrappa hosts nothing. Each one's folder, with a README and
any files it needs, is in [examples/](../../examples/) in wrappa's
repository.

## Stay Awake: a script as an app

A shell script that keeps your Mac awake while a dialog is open. It uses
only macOS's own programs and downloads nothing. It's the app
[Tutorial: your first app](start/first-app.md) builds.

<!-- example: examples/stay-awake/app.wap -->
```dockerfile
# Stay Awake: a shell script as a Mac app.
APP --name="Stay Awake" --default-id=com.example.stay-awake

ADD stay-awake.sh MacOS/stay-awake.sh
LAUNCH MacOS/stay-awake.sh
```

```sh
wrappa build app.wap --out "Stay Awake.app" --allow-path stay-awake.sh
```

Its script, `stay-awake.sh`, is in
[examples/stay-awake/](../../examples/stay-awake/).

## Beneath a Steel Sky: a classic game in ScummVM

Revolution Software's 1994 adventure, freeware for ScummVM. The build
downloads ScummVM and the game, and keeps the person's saved games in a
store, outside the app. Its icon is a file beside the `.wap` file.

<!-- example: examples/beneath-a-steel-sky/app.wap -->
```dockerfile
# Beneath a Steel Sky, Revolution Software's 1994 adventure, in ScummVM.
# Revolution made the game freeware for ScummVM, which hosts it.
APP --name="Beneath a Steel Sky" --default-id=com.example.beneath-a-steel-sky \
    --icon=Resources/icon.icns

# The app's icon, beside this file.
ADD icon.icns Resources/icon.icns

# The person's saved games, kept outside the app so a rebuild keeps them.
STORE saves --key=com.example.beneath-a-steel-sky.saves

# ScummVM, a universal app, from its disk image.
ADD --checksum=sha256:5614527fa57ffce14773c69923b96eeb7b1b135bcd96bfe74640ca341cad4598 \
    --unpack=ScummVM.app \
    https://downloads.scummvm.org/frs/scummvm/2026.4.0/scummvm-2026.4.0-macosx.dmg \
    Resources/ScummVM.app

# The game's data files. The zip holds one folder, bass-cd-1.2.
ADD --checksum=sha256:53209b9400eab6fd7fa71518b2f357c8de75cfeaa5ba57024575ab79cc974593 \
    --unpack \
    "https://downloads.scummvm.org/frs/extras/Beneath%20a%20Steel%20Sky/bass-cd-1.2.zip" \
    Resources/

LAUNCH
  RUN Resources/ScummVM.app/Contents/MacOS/scummvm --path=Resources/bass-cd-1.2 \
      --savepath=${store.saves} --auto-detect
END
```

```sh
wrappa build app.wap --out "Beneath a Steel Sky.app" --allow-path icon.icns
```

## PuTTY: a Windows program through Wine

The Windows SSH client, run by the [wine module](../modules/wine.md). Its
saved sessions, which PuTTY keeps in the Windows registry, are kept in a
store so a rebuild keeps them. Its icon is a file beside the `.wap` file.

<!-- example: examples/putty/app.wap -->
```dockerfile
# PuTTY, the Windows SSH and telnet client, as a Mac app through the wine module.
# PuTTY's .exe needs no installer, so the build only makes a prefix and adds it;
# its saved sessions and host keys live in the registry, kept in a store between
# launches and rebuilds.
USE wine

STORE settings --key=com.example.putty.settings

STAGE putty FROM wine::macfixes-11.23-build4
  WINE::PREFIX --create
  ADD --checksum=sha256:16cbe40fb24ce2d422afddb5a90a5801ced32ef52c22c2fc77b25a90837f28ad \
      https://the.earth.li/~sgtatham/putty/0.83/w64/putty.exe "C:\Program Files\PuTTY\putty.exe"

  # The app's icon, beside this file.
  ADD icon.icns Resources/icon.icns

  APP --name=PuTTY --default-id=com.example.putty --icon=Resources/icon.icns

  LAUNCH
    RUN --mount=type=wine::registry,source=store://settings/registry.reg,owns="HKCU\Software\SimonTatham" \
        wine 'C:\Program Files\PuTTY\putty.exe'
  END
END
```

```sh
wrappa build app.wap --target putty --out PuTTY.app --allow-path icon.icns
```

## A DOS game you own, in DOSBox Staging

A DOS game from your own copy, run by DOSBox Staging. Your game folder is
an [input](../wrapp/input.md), `game/` beside the `.wap` file unless you
give another. The build makes DOSBox Staging's settings with
[`EDIT --ini`](../wrapp/instructions.md#edit). At launch, a store is
mounted over the game's drive, so what the game writes, such as its saved
games, is kept outside the app.

<!-- example: examples/dosbox-staging/app.wap -->
```dockerfile
# A DOS game you own, in DOSBox Staging.
APP --name="DOS Game" --default-id=com.example.dos-game

# The folder holding your copy of the game: game/ beside this file, unless
# you give another with --input game=<folder>.
INPUT game --kind=host-relative-path --default=game

# What the game writes, such as its saved games, kept outside the app.
STORE saves --key=com.example.dos-game.saves

# DOSBox Staging, a universal app, from its disk image.
ADD --checksum=sha256:a016f04c25b0c27cc3dfa4165cd7242feb36d647fc9b3e4990ca83257d1012ad \
    --unpack="DOSBox Staging.app" \
    https://github.com/dosbox-staging/dosbox-staging/releases/download/v0.83.1/dosbox-staging-macOS-v0.83.1.dmg \
    "Resources/DOSBox Staging.app"

# The game's files, copied into the app.
ADD ${input.game} Resources/game/

# DOSBox Staging's settings, made in the build.
EDIT Resources/dosbox.conf --create --ini=sdl.fullscreen=true --ini=dosbox.memsize=16

# Drive C: is the game in the app, with the store mounted over it as an
# overlay: what the game changes or writes goes to the store.
LAUNCH
  RUN "Resources/DOSBox Staging.app/Contents/MacOS/dosbox" \
      --noprimaryconf --conf Resources/dosbox.conf \
      -c "mount c \"$(pwd)/Resources/game\"" \
      -c "mount c \"${store.saves}\" -t overlay" \
      -c "c:"
END
```

```sh
wrappa build app.wap --out "DOS Game.app" --allow-path game
```

Put your game's files in `game/` first, or give its folder with
`--input game=<folder>` instead of `--allow-path game`. The app opens at
DOSBox Staging's `C:\>` prompt, where you type the game's command to start
it. The folder and its
README are in [examples/dosbox-staging/](../../examples/dosbox-staging/).

## OpenTTD with OpenGFX

The open-source transport game, with OpenGFX, its free base graphics,
both from OpenTTD's own CDN. OpenTTD's settings and saved games are kept in
a [store](../wrapp/stores.md), and the first launch copies OpenGFX into it,
where OpenTTD reads base graphics.

<!-- example: examples/openttd/app.wap -->
```dockerfile
# OpenTTD, the open-source transport game, with OpenGFX, its free base graphics.
APP --name=OpenTTD --default-id=com.example.openttd

# OpenTTD's settings, saved games, autosaves and screenshots, kept outside the
# app so a rebuild keeps them.
STORE data --key=com.example.openttd.data

# OpenTTD, a universal app, from its disk image.
ADD --checksum=sha256:7ca8c0dddd7dc4f26d66a5170af4bf094ed36440cf5641db564356c807308614 \
    --unpack=OpenTTD.app \
    https://cdn.openttd.org/openttd-releases/15.3/openttd-15.3-macos-universal.dmg \
    Resources/OpenTTD.app

# OpenGFX. The zip holds one tar, which OpenTTD reads as it is.
ADD --checksum=sha256:928fcf34efd0719a3560cbab6821d71ce686b6315e8825360fba87a7a94d7846 \
    --unpack=opengfx-7.1.tar \
    https://cdn.openttd.org/opengfx-releases/7.1/opengfx-7.1-all.zip \
    Resources/opengfx-7.1.tar

# Given its config file with -c, OpenTTD keeps the rest beside it, and reads
# base sets from the baseset folder there. The first launch copies OpenGFX in.
LAUNCH
  RUN mkdir -p "${store.data}/baseset"
  RUN [ -e "${store.data}/baseset/opengfx-7.1.tar" ] || cp Resources/opengfx-7.1.tar "${store.data}/baseset/"
  RUN Resources/OpenTTD.app/Contents/MacOS/openttd -c "${store.data}/openttd.cfg"
END
```

```sh
wrappa build app.wap --out OpenTTD.app
```

## Notepad++ from its installer

The Windows text editor, installed by running its own installer silently
at build time, through the [wine module](../modules/wine.md). Its settings
folder is linked to a store, so a rebuild keeps them. How well it runs
under wrappa's Wine builds isn't checked. For the steps, see
[Install a Windows program from its installer or discs](how-to/windows-installer.md).

<!-- example: examples/notepad-plus-plus/app.wap -->
```dockerfile
# Notepad++, the Windows text editor, installed by its own installer, as a Mac
# app through the wine module. Its settings folder is kept in a store between
# launches and rebuilds.
USE wine

STORE settings --key=com.example.notepad-plus-plus.settings

STAGE notepad-plus-plus FROM wine::macfixes-11.23-build4
  WINE::PREFIX --create

  # The installer, run silently (/S), as a build never stops to ask anything.
  ADD --checksum=sha256:ce3267f5c4e7e42f847e00f4b20234da6150647203033cdde34a69593efc3152 \
      https://github.com/notepad-plus-plus/notepad-plus-plus/releases/download/v8.9.9.1/npp.8.9.9.1.Installer.x64.exe \
      "C:\setup\npp-installer.exe"
  RUN wine 'C:\setup\npp-installer.exe' /S

  ON BUILD END
    RUN rm -rf SharedSupport/wine-prefix/drive_c/setup
  END

  APP --name=Notepad++ --default-id=com.example.notepad-plus-plus

  LAUNCH
    RUN --mount=type=wine::link,source=store://settings,target="C:\users\wrappa\AppData\Roaming\Notepad++" \
        wine 'C:\Program Files\Notepad++\notepad++.exe'
  END
END
```

```sh
wrappa build app.wap --target notepad-plus-plus --out Notepad++.app
```
