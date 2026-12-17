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
store, outside the app.

<!-- example: examples/beneath-a-steel-sky/app.wap -->
```dockerfile
# Beneath a Steel Sky, Revolution Software's 1994 adventure, in ScummVM.
# Revolution made the game freeware for ScummVM, which hosts it.
APP --name="Beneath a Steel Sky" --default-id=com.example.beneath-a-steel-sky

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
wrappa build app.wap --out "Beneath a Steel Sky.app"
```

## PuTTY: a Windows program through Wine

The Windows SSH client, run by the [wine module](../modules/wine.md). Its
saved sessions, which PuTTY keeps in the Windows registry, are kept in a
store so a rebuild keeps them.

<!-- example: examples/putty/app.wap -->
```dockerfile
# PuTTY, the Windows SSH and telnet client, as a Mac app through the wine module.
# PuTTY is one .exe with no installer, so the build only makes a prefix and adds it;
# its saved sessions and host keys live in the registry, kept in a store between
# launches and rebuilds.
USE wine

STORE settings --key=com.example.putty.settings

STAGE putty FROM wine::macfixes-11.23-build4
  WINE::PREFIX --create
  ADD --checksum=sha256:16cbe40fb24ce2d422afddb5a90a5801ced32ef52c22c2fc77b25a90837f28ad \
      https://the.earth.li/~sgtatham/putty/0.83/w64/putty.exe "C:\Program Files\PuTTY\putty.exe"

  APP --name=PuTTY --default-id=com.example.putty

  LAUNCH
    RUN --mount=type=wine::registry,source=store://settings/registry.reg,owns="HKCU\Software\SimonTatham" \
        wine 'C:\Program Files\PuTTY\putty.exe'
  END
END
```

```sh
wrappa build app.wap --target putty --out PuTTY.app
```
