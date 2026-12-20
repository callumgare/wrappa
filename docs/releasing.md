# Releasing wrappa

How a version of wrappa is released: the Swift package by its tag, and the
`wrappa` CLI as a signed, notarised download on the GitHub release and through
the Homebrew tap `callumgare/tap`. One workflow,
`.github/workflows/release.yml`, does all of it. This page is for whoever
cuts a release; it isn't published. The VS Code extension is released apart
from wrappa ([The VS Code extension](#the-vs-code-extension)). Why it's built
this way is in [the plan it was built from](historical-plans/2026-12-13-releasing.md).

## Cutting a release

1. Run the workflow on `main`:

   ```sh
   gh workflow run release                    # cocogitto's version
   gh workflow run release -f version=0.2.0   # or a version of your own
   ```

2. Watch it (`gh run watch`). It ends once the release is published and,
   for a version with no pre-release, once the tap has taken it.

A run that fails before its push leaves nothing behind: no commit, tag or
release. Run it again once the cause is fixed.

### The version

Without `-f version`, cocogitto works the version out from the commit
messages since the last release (`cog bump --auto`): `feat` bumps the minor,
`fix` and `perf` the patch, and a breaking change the minor while wrappa is
0.x (AGENTS.md § "Commits"). A version given by hand is
`MAJOR.MINOR.PATCH`, optionally with a pre-release, `0.2.0-rc.1`.

A pre-release is a trial of the next release. It's published as a GitHub
pre-release, never marked latest, and isn't given to the tap. The version and
the notes ignore pre-release tags: `0.2.0`'s notes cover everything since
`0.1.0`, not since `0.2.0-rc.1`.

### What `main` holds

The release commits the version to `main` as `chore(version): vX.Y.Z`
(`Scripts/set-version`, which writes `Wrappa.version` and the builder's
revision), and tags that commit. So a caller depending on the package by tag
gets the version in `Wrappa.version`, and every plan records it. Between
releases, `main` holds the last release's version; a build from source tells
itself apart by the builder's revision ([cli.md § "The version"](cli.md#the-version)).

## What the workflow does

The `check` job runs `check.yml` on the commit: every part of
`Scripts/check`, the grammar's checks and the real disk images' tests. Then
the `release` job, on macOS, in the `release` environment:

1. **Works out the version and the notes**, refusing a version already
   tagged, and checks every commit message since the last release
   (`cog check`). The notes are `cog changelog` with
   `.cog/release-notes.tera`, published as they are.
2. **Commits the version and tags it**, locally.
3. **Builds, signs and notarises** with `Scripts/build-release --sign
   --notarise`, in a keychain of the job's own (`Scripts/ci-signing-keychain`),
   deleted at the job's end whatever happened.
4. **Pushes** the commit to `main` and the tag `vX.Y.Z`, atomically and never
   forced. If `main` moved since the run began, the push fails: run it again,
   from the new commit.
5. **Publishes the GitHub release**: a draft with the zip and its `.sha256`,
   published once the zip is seen on it.

The `tap` job, on Linux, then starts the tap's `bump` workflow with the
release's version, URL and sha256, and watches it to its end. The tap checks
those, edits its formula, installs and tests it, and pushes. This repository's
token can start and watch the tap's workflows but can't push to the tap.

### What a release holds

`wrappa-X.Y.Z-macos.zip` holds `wrappa`, universal (arm64 and x86_64), and
`wrappa_Wrappa.bundle`, which holds the launcher every app carries, side by
side. `wrappa` finds the bundle beside itself, following its own symlinks, so
Homebrew's `bin/` link to it works.

Every executable in it is signed with the Developer ID, with the hardened
runtime and a timestamp, and the zip is notarised. Nothing is stapled, as a
bare executable can't hold a ticket: Gatekeeper asks Apple the first time it
runs. Each app wrappa builds signs its own copy of the launcher, replacing
that signature ([app-runtime.md](app-runtime.md)).

Before zipping, `Scripts/build-release` checks that both architectures are
there, that `wrappa --version` prints the version, and that the built
`wrappa` builds an app whose signature verifies. It runs on a Mac too, without
`--sign` for an unsigned build:

```sh
Scripts/build-release --out /tmp/release
```

## Secrets

Both jobs take their secrets from the `release` environment. The website's
workflow keeps its own copies of the first five in the `website` environment.
None is ever written into the repository or a log.

| Secret | Holds |
| --- | --- |
| `DEVELOPER_ID_P12` | The Developer ID Application certificate and its key, a `.p12` in base64 |
| `DEVELOPER_ID_P12_PASSWORD` | The `.p12`'s password |
| `NOTARY_API_KEY` | An App Store Connect API key (role Developer), its `.p8` in base64 |
| `NOTARY_API_KEY_ID` | The key's id |
| `NOTARY_API_ISSUER` | The key's issuer id |
| `TAP_APP_PRIVATE_KEY` | A private key of a GitHub App installed on `callumgare/homebrew-tap` alone, with the permission Actions: read and write |

The app's client ID, which isn't secret, is the environment's variable
`TAP_APP_CLIENT_ID` (its settings page's "Client ID"). The release job
checks that both are set before it publishes anything, except for a
pre-release. The token made from them may start and watch the tap's
workflows, and nothing else.

## When something fails

GitHub's macOS runners run short at times. A job that never gets one ends
cancelled ("The job was not acquired by Runner"), and
`retry-runner-shortage.yml` re-runs the run's failed jobs, at most twice,
when every failed job ended so. A release that still lacks runners is
re-run by hand: `gh run rerun <run> --failed`.

- **Before the push:** nothing was published. Fix the cause and run the
  workflow again.
- **After the push, before the release is published:** the tag exists, so a
  new run refuses the version. Publish the draft by hand, or make the release
  with `gh release create vX.Y.Z` and the zip from a local
  `Scripts/build-release --sign --notarise` of the tag.
- **The `tap` job:** the release is out and the tap didn't take it. Re-run
  that job alone (`gh run rerun <run> --job <job>`, or the run's page), or
  start the tap's workflow by hand:

  ```sh
  gh workflow run bump.yml -R callumgare/homebrew-tap \
    -f name=wrappa -f version=X.Y.Z \
    -f url=https://github.com/callumgare/wrappa/releases/download/vX.Y.Z/wrappa-X.Y.Z-macos.zip \
    -f sha256=<the release's .sha256>
  ```

  The tap does nothing for a version it already has.

## The VS Code extension

The extension (`editors/vscode/`, ID `callumgare.wrapp`) is versioned apart
from wrappa, by `version` in `editors/vscode/package.json`.

1. Bump that version and commit.
2. Tag the commit `wrapp-vscode-v<version>`. The tag must match the version,
   or the workflow fails.
3. Push the tag, then approve the run in the `marketplaces` environment.

`publish-vscode-extension.yml` runs `Scripts/check-grammar`, builds with
`Scripts/package-vscode-extension`, and publishes to the VS Code Marketplace
(`vsce publish --oidc`) and, once the repository variable `PUBLISH_OPEN_VSX`
is `true`, Open VSX (`ovsx publish --trusted-publishing`).
It then makes a GitHub release with the `.vsix`, never marked latest, which
is for wrappa's own releases.

- **No tokens are stored**: both registries use trusted publishing (OIDC).
  Each has a policy naming the repository (`callumgare/wrappa`), the
  workflow (`publish-vscode-extension.yml`) and the environment
  (`marketplaces`): the Marketplace publisher's Trusted Publishing page, and
  Open VSX's trusted publishers settings.
- **The tag doesn't start with `v`**: `cog.toml`'s `tag_prefix` is `v`, so
  a `vscode-v…` tag would be read as one of wrappa's versions.
