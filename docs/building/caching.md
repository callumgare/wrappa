# Caching

What a build keeps on the Mac between builds, so the next one does less. There
are three caches, in caches folders macOS may clear when it needs space:

| Cache | Keeps | Where |
| --- | --- | --- |
| [The download cache](#the-download-cache) | Every file a build downloaded, by its hash, for every account | `/Library/Caches/wrappa/downloads/` |
| [The layer cache](layers.md) | [Trees](../glossary.md#tree) as they were after a [step](../glossary.md#step) | `~/Library/Caches/wrappa/layers/` |
| [Cache stores](../wrapp/stores.md#where-each-lives) | [Stores](../glossary.md#store) declared `--retention=cache` | `~/Library/Caches/<app id>/stores/`, or `~/Library/Caches/wrappa/stores/` for one shared by key |

A cache only saves work. A build that finds one empty, or cleared, does the
work again and gets the same result.

## The download cache

The download cache holds the downloads that are pinned by their SHA-256: an
[`ADD --checksum`](../wrapp/instructions.md#add) of a URL, a `RUN`'s
`fetch` [mount](../glossary.md#mount) (`sha256=`), or an [executable handler](../glossary.md#executable-handler)'s download, declared or
asked for with a `checksum`
([extensions/extension-protocol.md § "`download`: getting a file"](../extensions/extension-protocol.md#download-getting-a-file)). As the hash says what the file holds, the hash is
all that's needed to find it again. An `ADD` of a URL without `--checksum` isn't
cached: nothing names it before it's downloaded, so it's downloaded on every
build, as the build works out its step's [layer](../glossary.md#layer) key
([layers.md § "What a source adds to a key"](layers.md#what-a-source-adds-to-a-key)),
and the step adds that file. It holds files only: a folder a registered
[path scheme](../glossary.md#path-scheme)'s handler downloads, pinned by its
folder checksum, is checked and used but never kept, so it's downloaded each
time a step reads it ([extensions/extension-points.md § "Downloading"](../extensions/extension-points.md#downloading)).

- **Downloads are kept by their hash**, in
  `/Library/Caches/wrappa/downloads/<sha256>`, so each file is fetched once
  per Mac, whatever its URL, whichever [`.wap` file](../glossary.md#wap-file) or [app](../glossary.md#app) asks for it, and
  whichever account builds it.
- **Whichever URL filled it, any later build finds it**: a download's main
  URL or one of its [mirrors](../glossary.md#mirror) (`ADD --mirror`, a
  `fetch` mount's `mirror=`), tried in order when the one before fails
  ([wrapp/instructions.md § "ADD"](../wrapp/instructions.md#add)).
  A file a mirror gave is checked against the hash as any download is.
- **The folder is shared by every account.** wrappa makes it, if it isn't
  there, writable by everyone with the sticky bit set (as `/tmp` is), so any
  account can add a file but only the one that added it can remove it. Each
  file is readable by every account. Where the shared folder can't be made or
  written, is a link, or can be written by others without the sticky bit, or
  a file in it didn't match its hash, the account's own
  `~/Library/Caches/wrappa/downloads/` is used instead.
- **A build looks in the cache before downloading.** A file already there is
  used without touching the network. A [caller](../glossary.md#caller) of
  the [Swift API](../swift-api.md) can give providers that are asked first, by the checksum,
  such as a game's shipped downloads; what one gives is checked against the
  checksum as a download is
  ([swift-api.md § "Configuring"](../swift-api.md#configuring)).
- **The hash alone decides.** A downloaded file whose hash isn't the one
  pinned is never kept, and fails the step, so an error page served with a
  200, or a file replaced upstream, is never used or cached. The response's
  status code isn't trusted. With mirrors, the step fails only once every
  URL has, its error listing each and why.
- **The hash is checked as a file is added, and again when another account
  uses it.** A file an account added itself is taken to be what its name
  says, so someone who changes one on purpose (to test something) gets what
  they asked for. The exception is a file with another name (a hard link,
  which another account could make) or in a folder another account owns
  (which could rename it): it's checked as another account's is. One
  another account added is cloned first, and the clone hashed and used, so
  a change its owner makes after the check can't reach the build. One that
  doesn't match is set aside and downloaded again into the account's own
  cache (below), so one account's change, or a copy cut short, never
  reaches another's build. Each account remembers which files it has
  checked, so a file is hashed once for each account that uses it.
- **Builds share the cache safely**, at once and across accounts:
  - a file is downloaded beside the cache under a name of its own, checked,
    then moved into place in one step, so a build never finds one half
    downloaded;
  - a file already in place is never replaced: a build that finds one has
    appeared while it downloaded keeps that one and throws its own away;
  - a download in progress holds a lock on its hash, so a second build that
    needs the same file waits for it rather than downloading it again, for
    an hour at most;
  - the build holding that lock writes its holder into the lock's file, in
    the form a store's lock's holder takes: `pid`, `kind` `"build"`, `app`,
    `name` and `since`
    ([wrapp/stores.md § "How a lock is held"](../wrapp/stores.md#how-a-lock-is-held)).
    So a build waiting for it can say who it's waiting for
    ([swift-api.md § "The builder's events"](../swift-api.md#the-builders-events)).
    A build that can only read the lock's file, as another account made it,
    writes no holder. A waiting build names a holder only while that
    holder's process is still running, so a holder left in the file by an
    earlier build is never named.

  An interrupted download is resumed with `Range` where the server allows it,
  asking with `If-Range` for the same file (its ETag or Last-Modified), and
  taking only a part that starts where the download ended; otherwise it
  starts again. A download that isn't pinned is resumed only where the
  server names the file so, as no hash would catch two files joined
  together. Files are asked for as stored (`Accept-Encoding: identity`).
- **Downloading is polite**: one download at a time from each site, a host
  (in each process using wrappa; two builds run by two processes may each
  have one), and a User-Agent naming wrappa. On a 429 or 503 it waits as
  `Retry-After` says, three times at most, and only then tries the next
  mirror, if there is one.
- **What's cached is the file as downloaded.** Unpacking it
  (`ADD --unpack`) happens in the step, each time it runs: it isn't kept in
  the download cache, and no [layer](../glossary.md#layer) is kept after an `ADD`.
- **A local file pinned by a checksum** (`ADD --checksum=… <path>`) is
  read where it is, and not copied into the cache.

Not decided yet: whether downloads are pruned, as layers are, and a command to
clear them. As the folder is shared, an account can remove only the files it
added.
