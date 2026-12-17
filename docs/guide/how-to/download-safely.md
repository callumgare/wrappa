# Download a file safely

Download a file into the app, pinned by its checksum, so every build gets
exactly the same file.

## 1. Get the file's checksum

Download the file once yourself, then print its checksum with
`wrappa hash`:

```sh
curl -LO "https://downloads.scummvm.org/frs/extras/Beneath%20a%20Steel%20Sky/bass-cd-1.2.zip"
wrappa hash bass-cd-1.2.zip
```

```text
sha256:53209b9400eab6fd7fa71518b2f357c8de75cfeaa5ba57024575ab79cc974593
```

The output is ready to paste after `--checksum=`. If the project publishes
a SHA-256 for the file, check that it's the same.

## 2. Add the URL with `--checksum`

```dockerfile
ADD --checksum=sha256:53209b9400eab6fd7fa71518b2f357c8de75cfeaa5ba57024575ab79cc974593 \
    "https://downloads.scummvm.org/frs/extras/Beneath%20a%20Steel%20Sky/bass-cd-1.2.zip" \
    Resources/
```

The file keeps its name in the folder: `Resources/bass-cd-1.2.zip`. To
unpack it instead, add `--unpack` ([Unpack archives](unpack.md)).

The checksum also allows the build to request the URL. A URL with no
checksum, and nothing else allowing it, fails `lint`:

```text
app.wap:2:1: error[request-not-allowed]: https://downloads.scummvm.org/frs/extras/Beneath%20a%20Steel%20Sky/bass-cd-1.2.zip may not be requested: allow it (--allow-net-req), pin it with --checksum, or give it as an input
```

Allowing the URL with `--allow-net-req` works too. The file is then
downloaded again on every build and never cached, so pin it where you can
([Network access](../../isolation.md#network-access)).

## 3. If the file is a program, make it runnable

A downloaded file is `644`, so add `--chmod=755` to the `ADD` of a program
you'll run.

## What happens when the file doesn't match

**A file that doesn't match its checksum is never used.** The step fails,
and the build stops there. The file isn't kept, so an error page or a file
replaced upstream never reaches the app or the cache.

If the project has published a new version, get the new file's checksum
with `wrappa hash` and update both the URL and `--checksum`.

## Add a mirror, if the file has another home

If the same file can be downloaded from somewhere else, add that URL with
`--mirror`. wrappa tries the main URL first, then each mirror in the order
written:

```dockerfile
ADD --checksum=sha256:53209b9400eab6fd7fa71518b2f357c8de75cfeaa5ba57024575ab79cc974593 \
    --mirror=https://mirror.example.org/bass-cd-1.2.zip \
    "https://downloads.scummvm.org/frs/extras/Beneath%20a%20Steel%20Sky/bass-cd-1.2.zip" \
    Resources/
```

A mirror's file is used only if it matches the checksum, so `--mirror`
needs `--checksum`. Without one, `lint` fails:

```text
app.wap:2:1: error[mirror-without-checksum]: ADD --mirror needs --checksum: the checksum is what makes another URL safe
```

The step fails only when every URL has failed, and its error lists each URL
and why.

## Name the file, if the URL doesn't

The file's name comes from the last part of the URL's path. If the URL ends
in `/`, it names no file, so give the destination a file name. A
destination ending in `/` fails `lint` (`download-needs-a-name`):

```text
app.wap:2:1: error[download-needs-a-name]: https://downloads.scummvm.org/frs/scummvm/2026.4.0/ names no file, so ADD's destination must: Resources/ ends in /
```

## Rebuilds download nothing

A pinned download is kept in the [download cache](../../building/caching.md#the-download-cache),
by its checksum. The next build finds it there and uses it without touching
the network, whichever URL or `.wap` file asked for it.

## A complete example

Beneath a Steel Sky in ScummVM, from two pinned downloads:

```dockerfile
# Beneath a Steel Sky in ScummVM, from two pinned downloads.
APP --name="Beneath a Steel Sky" --default-id=com.example.beneath-a-steel-sky

# ScummVM's disk image, with the app taken out of it.
ADD --checksum=sha256:5614527fa57ffce14773c69923b96eeb7b1b135bcd96bfe74640ca341cad4598 \
    --unpack=ScummVM.app \
    https://downloads.scummvm.org/frs/scummvm/2026.4.0/scummvm-2026.4.0-macosx.dmg \
    Resources/ScummVM.app

# The game's zip, unpacked into Resources/bass-cd-1.2/.
ADD --checksum=sha256:53209b9400eab6fd7fa71518b2f357c8de75cfeaa5ba57024575ab79cc974593 \
    --unpack \
    "https://downloads.scummvm.org/frs/extras/Beneath%20a%20Steel%20Sky/bass-cd-1.2.zip" \
    Resources/

LAUNCH Resources/ScummVM.app/Contents/MacOS/scummvm --path=Resources/bass-cd-1.2 --auto-detect
```

## See also

- [ADD](../../wrapp/instructions.md#add): checksums, mirrors and destinations
- [wrappa hash](../../cli.md#wrappa-hash)
- [The download cache](../../building/caching.md#the-download-cache)
- [Network access](../../isolation.md#network-access)
- [`download-needs-a-name`](../../check-ids.md#download-needs-a-name) and
  [`mirror-without-checksum`](../../check-ids.md#mirror-without-checksum)
