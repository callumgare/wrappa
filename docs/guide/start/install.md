# Install wrappa

wrappa runs on macOS 15 or later, on Apple silicon or Intel. You don't need
Xcode or the Command Line Tools to use it, and neither do the apps it builds.

## With Homebrew

```sh
brew install callumgare/tap/wrappa
```

To update it later, run `brew upgrade wrappa`.

If you'd rather add the tap first, with `brew tap callumgare/tap`, Homebrew
won't install `wrappa` by its short name until you trust it. Homebrew
trusts a formula from someone else's tap only when you ask for it by its
full name, as above, or trust it yourself:

```sh
brew trust --formula callumgare/tap/wrappa
```

## From a download

1. Download `wrappa-X.Y.Z-macos.zip` from
   [wrappa's releases](https://github.com/callumgare/wrappa/releases).
2. Unzip it somewhere to keep it. It holds two things, `wrappa` and
   `wrappa_Wrappa.bundle`, which must stay in the same folder:

   ```sh
   unzip ~/Downloads/wrappa-X.Y.Z-macos.zip -d ~/.local/share/wrappa
   ```

3. Link `wrappa` into a folder on your `PATH`:

   ```sh
   mkdir -p ~/.local/bin
   ln -s ~/.local/share/wrappa/wrappa ~/.local/bin/wrappa
   ```

   If `~/.local/bin` isn't on your `PATH` yet, add it to your shell's
   startup file. For zsh, macOS's default shell:

   ```sh
   echo 'export PATH="$HOME/.local/bin:$PATH"' >> ~/.zshrc
   ```

   Then open a new Terminal window.

## Build it from source

Building wrappa needs Xcode, which using it doesn't. Clone the repository
and build the CLI:

```sh
git clone https://github.com/callumgare/wrappa.git
cd wrappa/cli
swift build -c release --product wrappa
```

The CLI is `.build/release/wrappa`, with `wrappa_Wrappa.bundle` beside it.
Link it into a folder on your `PATH`, as for a download:

```sh
mkdir -p ~/.local/bin
ln -s "$PWD/.build/release/wrappa" ~/.local/bin/wrappa
```

Keep the clone in a folder named `wrappa`, as `git clone` makes it. The CLI's
package finds the library by that name.

## Check it works

```sh
wrappa --help
```

It lists wrappa's commands: `lint`, `plan`, `build` and the rest.

Next, build your first app in
[Tutorial: your first app](first-app.md).
