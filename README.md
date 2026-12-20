# wrappa

wrappa builds Mac apps from a short recipe, a `.wap` file, written in a
Dockerfile-like language called Wrapp. Use it to turn a script, a classic game
in an emulator, or a Windows program (through Wine) into an app you
double-click. Think of it as [Docker](https://docs.docker.com/get-started/docker-overview/)
crossed with [Platypus](https://sveinbjorn.org/platypus).

```wrapp
APP --name="Stay Awake" --default-id=com.example.stay-awake
ADD stay-awake.sh MacOS/stay-awake.sh
LAUNCH MacOS/stay-awake.sh
```

```sh
wrappa build app.wap --out "Stay Awake.app" --allow-path stay-awake.sh
```

That builds `Stay Awake.app`, a signed app that runs the script when opened.
The whole example is in [examples/stay-awake/](examples/stay-awake/).

- Downloads are pinned by checksum, so a build gets the same files every
  time, and they're cached.
- Builds are cached in layers, as Docker's are, so a rebuild reruns only
  what changed.
- A build is sandboxed: besides macOS's own files, it reads only the
  files you allow, pin or give as an input, and a command it runs reaches
  the network only when it says so.
- Nothing extra is needed: wrappa and the apps it builds run on a Mac as
  it comes, without Xcode.

## Get started

```sh
brew install callumgare/tap/wrappa
```

- [Install wrappa](docs/guide/start/install.md), with Homebrew, from a
  download or from source
- [Tutorial: your first app](docs/guide/start/first-app.md)
- The documentation, at [wrappa.cals.cafe](https://wrappa.cals.cafe)

## Contributing

[AGENTS.md](AGENTS.md) has the rules and commands for building and testing it,
and [docs/README.md](docs/README.md) maps the repository and its docs. The docs
in [docs/](docs/) are the contract for what wrappa promises; for everything else
the code is the truth.

## Licence

[Apache License 2.0](LICENSE), with a runtime exception: an app wrappa builds
carries parts of wrappa (its launcher, its generic icon), and may be shipped
without crediting wrappa or including its licence
([docs/app-runtime.md § "Licence"](docs/app-runtime.md#licence)).
