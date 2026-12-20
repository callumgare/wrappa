# Releasing the library and the CLI

*Started 2026-12-13; implemented 2026-12-18, when 0.1.0 was released.* How wrappa gets to people: the Swift package by tag, the
`wrappa` CLI as a signed, notarised download and through a Homebrew tap, all
made by GitHub Actions when a version is tagged.

## Decisions

Callum's, 2026-12-13:

| # | Question | Decision |
| --- | --- | --- |
| R1 | What earns 1.0.0 | **Stay on 0.x** for now; 1.0.0 is a later decision. |
| R2 | Developer ID for notarising | **Yes**, Callum's, as Second Chance uses (Second Chance's own releasing notes). |
| R3 | Homebrew tap or downloads | **Both.** |
| R4 | Where releases are built | **CI, if it can be done.** |

Defaults taken in writing this plan (Claude's, 2026-12-13; say if any is wrong):

| # | Question | Default | Why |
| --- | --- | --- | --- |
| R5 | What starts a release | **Running the release workflow** (`workflow_dispatch`, or `gh workflow run release`): cocogitto works out the version from the commits since the last tag (`cog bump --auto`), or it's given as the run's input; the workflow tags the commit once everything else has passed. | *Changed 2026-12-13*: Callum chose conventional commits (R10), so the version comes from them, as Second Chance's does. Tagging last means a release that fails leaves no tag behind. |
| R6 | Release notes | **cocogitto's notes, published as they are** (`cog changelog` with `.cog/release-notes.tera`, adapted from Second Chance's): no rewrite by Claude, no review stop, no `CHANGELOG.md`; the GitHub release is the record. | Callum, 2026-12-13. |
| R7 | What's downloaded | **`wrappa-X.Y.Z-macos.zip`**: `wrappa` (universal) and `wrappa_Wrappa.bundle` side by side, both signed with the Developer ID, the zip notarised. | A bare executable can't have a ticket stapled; Gatekeeper asks Apple online the first time instead, which a notarised binary passes. A `.pkg` could be stapled but needs a second certificate (Developer ID Installer) and installs as root; not worth it while Homebrew is offered too. |
| R8 | `wrappa --version` | **Added**, printing the version the release was built as (`0.1.0`, or `dev` from a source build). | The release needs it (the formula's test, bug reports). It's a flag on the CLI, not a Wrapp feature, so taken as a clarification under the feature freeze (AGENTS.md § "Maintenance"); `docs/cli.md` gets it. |
| R10 | Commit messages | **Conventional commits**, checked by cocogitto's `commit-msg` hook, and every earlier commit's message rewritten to fit, its old subject and hash kept as trailers (AGENTS.md § "Commit messages"). | Callum, 2026-12-13. |
| R9 | The tap | **`callumgare/homebrew-tap`**, formula `wrappa.rb`: `brew install callumgare/tap/wrappa`. | Homebrew's convention for a personal tap. |

Claude's, 2026-12-18, while building it (say if any is wrong):

| # | Question | Default | Why |
| --- | --- | --- | --- |
| R11 | Where the version lives | **A version commit on `main`**, `chore(version): vX.Y.Z` (`Scripts/set-version`: `Wrappa.version` and the builder's revision), tagged. `main` holds the last release's version between releases. | A file written only at build time would leave the tagged source saying `0.0.0-dev`, so a caller of the package by tag would record that in every plan. |
| R12 | Running the check | **The release runs `check.yml` first** (a reusable workflow, its parts at once, with the disk images' tests). | Callum, 2026-12-18: simpler than trusting an earlier run, which a version commit, pushed with the job's token, never has. |
| R13 | Secrets' names | The website's (`NOTARY_API_KEY`, `NOTARY_API_KEY_ID`, `NOTARY_API_ISSUER`), copied into the `release` environment. | Callum set them so, 2026-12-18. |

## What's there already

- The package is at the repo's root with its products declared, no
  `unsafeFlags`, and the launcher checked in, so a caller's build compiles
  nothing extra. Tags are all the library needs.
- CI (`.github/workflows/check.yml`, 2026-12-13) runs `Scripts/check` on
  `macos-latest`, whose newest stable Xcode is 26.6 (Swift 6.3) while
  development uses 27.2 (Swift 6.4). Getting it green (Swift 6.3 fixes) is
  the first step, as a release runs the same check.
- `wrappa` resolves its executable's symlinks to find
  `wrappa_Wrappa.bundle` (`Sources/Wrappa/LauncherResource.swift`), so a
  Homebrew `bin/` link to a binary in `libexec/` works.
- Core modules' handlers and files (the rosetta helper app, wine's version
  table) are compiled into the binary as generated Swift, so the release is
  only the binary and the one bundle.

## The release workflow (`.github/workflows/release.yml`)

Run by hand (`gh workflow run release`, optionally `-f version=X.Y.Z`):

1. **Check**: `Scripts/check`, as CI. A tag on a commit that fails isn't
   released.
2. **Version**: `cog bump --auto --dry-run`, or the run's input, refused
   unless it's `MAJOR.MINOR.PATCH` (with an optional `-label.N`
   pre-release, published as a GitHub pre-release and not given to the
   tap); `cog check` first, so no message is missed.
3. **Build**: `swift build -c release --arch arm64 --arch x86_64
   --product wrappa` in `cli/`, with the version written in for
   `--version`; checks both slices are there (`lipo -archs`, available on the
   runner) and that `wrappa --version` prints the tag's version.
4. **Sign**, as Second Chance does (`DistributionSigning`): a temporary
   keychain made for the job holds the Developer ID Application certificate
   (imported from a secret, `security import`, then
   `security set-key-partition-list` so `codesign` uses it without a
   dialog); innermost first, each with `--options runtime --timestamp`: the
   launcher in the bundle, the bundle, then `wrappa`. Then
   `codesign --verify --strict` on each. The launcher's Developer ID
   signature is replaced by each app built (docs/app-runtime.md), so this only
   gets it through notarisation.
5. **Notarise**: zip, `xcrun notarytool submit --wait` with the App Store
   Connect API key from secrets; on refusal, print `notarytool log` and
   fail. Nothing is stapled (R7). The temporary keychain is deleted
   whatever happens.
6. **Publish**: tag the commit `vX.Y.Z` and push the tag, then
   `gh release create vX.Y.Z` with cog's notes for the commits since the
   last tag and the zip and its `sha256`, made as a draft and published once
   the asset is seen on it.
7. **Tap**, after the GitHub release is published and never for a
   pre-release: dispatch the tap's `bump` workflow with the release's
   details and watch that run to its end, so a failed tap update fails the
   release. wrappa never writes or pushes the tap's files: the tap edits
   its own formula, installs and tests it, and pushes it
   (the tap's own plan, in `callumgare/homebrew-tap`,
   *What a project's release does*).

   ```sh
   run=$(gh workflow run bump.yml -R callumgare/homebrew-tap \
     -f name=wrappa -f version="$VERSION" -f url="$URL" -f sha256="$SHA" \
     --json …)   # the field naming the run: check on the first dry run
   gh run watch "$run" -R callumgare/homebrew-tap --exit-status
   ```

   - The token comes from `actions/create-github-app-token` with
     `TAP_APP_ID` and `TAP_APP_PRIVATE_KEY`, scoped by
     `repositories: homebrew-tap`. It can start and read the tap's
     workflows (Actions: read and write) but can't push to the tap.
   - Give the step `timeout-minutes: 30`, long enough for the tap's macOS
     runner to be queued.
   - `bump` takes only `MAJOR.MINOR.PATCH` and a URL under
     `https://github.com/callumgare/`, and refuses a version older than the
     tap's. Rerunning it for a release already in the tap does nothing, so
     a failed tap step can be retried by hand
     (`gh workflow run bump.yml -R callumgare/homebrew-tap -f …`).

### The formula

Its text and its tests are in the tap's plan
(the tap's own plan, in `callumgare/homebrew-tap`,
*`Formula/wrappa.rb`*), and the formula itself in the tap. It's added there
by hand, in a pull request, against `0.1.0-rc.1` once this workflow's dry run
has made that pre-release. `0.1.0`'s dispatch then bumps it.

## What Callum sets up (once)

1. **The certificate as a secret**: export the Developer ID Application
   certificate with its key from the login keychain as a `.p12` with a
   password (Keychain Access → My Certificates → Export). Secrets
   `DEVELOPER_ID_P12` (base64 of the file) and `DEVELOPER_ID_P12_PASSWORD`.
2. **notarytool's key as secrets**: the App Store Connect API key Second
   Chance's `notary` profile was made with (`AuthKey_<id>.p8`, its key id and
   issuer id), or a new one (App Store Connect → Users and Access →
   Integrations, role Developer). Secrets `NOTARY_KEY_P8` (base64),
   `NOTARY_KEY_ID`, `NOTARY_ISSUER_ID`.
3. **The tap**: the public repo `callumgare/homebrew-tap`, set up as the
   tap's plan says (*What Callum sets up*). For this repo, a GitHub App of
   Callum's, installed on `homebrew-tap` alone with the repository
   permission Actions: read and write and nothing else. Its app ID and a
   private key go in the secrets `TAP_APP_ID` and `TAP_APP_PRIVATE_KEY`. A
   fine-grained token with the same permission on the same repo would work
   too, but it expires.

Secrets go in the repo's settings (or `gh secret set`); none is ever written
into the repo or a log.

## Steps

- [x] CI green on Xcode 26.6 (the Swift 6.3 fixes under way).
- [x] `wrappa --version` (R8), with its test, `docs/cli.md`, and the version
      written in at build time (a generated file the release step writes,
      `dev` checked in).
- [x] (2026-12-18, as `Scripts/build-release --out <folder> [--sign [--notarise]]`, the version from `Wrappa.version`) `Scripts/build-release <version> --out <folder>`: the universal build
      and the zip, unsigned, usable on a Mac too; the workflow calls it, then
      signs and notarises.
- [x] `.github/workflows/release.yml` as above; a dry run as a pre-release
      (`-f version=0.1.0-rc.1`) once the secrets are set.
- [x] The tap (its own plan): the formula added by hand against
      `0.1.0-rc.1`, then this workflow's tap step dispatching `bump` for
      `0.1.0`, and `brew install callumgare/tap/wrappa` on a clean account
      (left out: the tap's CI installs and tests it on a clean runner).
      The install docs give that fully qualified command, and say that
      `brew tap` followed by a short name needs
      `brew trust --formula callumgare/tap/wrappa` first (tap trust).
- [x] Docs: `docs/releasing.md` (contributor-only: how to cut a release, the
      secrets, what the workflow does), its row in AGENTS.md's table;
      installing in `README.md` and on the website's home page; the
      integration article and `docs/swift-api.md` depend on
      `from: "0.1.0"` once it's tagged instead of `branch: "main"`.
- [x] Conventional commits: `cog.toml`, the notes' template, the hook, AGENTS.md § "Commit messages", every earlier message rewritten (2026-12-13).
- [x] Release `0.1.0` (cog's own choice for the history as it stands).

## How it turned out

[docs/releasing.md](../releasing.md) describes the workflow as built. Where
it differs from the plan above:

- **The version is a commit on `main`** (R11), `chore(version): vX.Y.Z`,
  written by `Scripts/set-version`, not a file written only at build time;
  `wrappa --version` prints `0.0.0-dev` only before the first release.
  `Scripts/build-release` takes the version from `Wrappa.version`, not as an
  argument, and signs and notarises itself (`--sign`, `--notarise`).
- **The check is `check.yml` itself**, called as the workflow's first job,
  with the disk images' tests (R12). Trusting an earlier run was tried
  first and dropped: the version commit, pushed with the job's token, never
  has a run of its own, and skipping past it took rules of its own.
- **The secrets' names** are the website's (R13), and the signing keychain
  is `Scripts/ci-signing-keychain`, shared with `deploy-website.yml`.
- **Pre-release tags are deleted in the job's checkout** before the version
  and the notes are worked out, as one inside the range split cog's notes
  into two sets of headings.

What happened:

- **0.1.0-rc.1** (2026-12-18) was published as a pre-release; its download
  checked out as signed, notarised ("Notarized Developer ID") and
  `0.1.0-rc.1`. The formula was added to the tap against it in a pull
  request, whose CI installed, tested and audited it.
- **0.1.0** first failed in its check: the CLI's `--version` test expected
  `0.0.0-dev`, which `main` no longer held after rc.1's version commit. It
  now expects `Wrappa.version`. The next run released it, and its `tap` job
  bumped the formula to 0.1.0.
- **Every run lost a job or more to GitHub's macOS runners** ("not acquired
  by Runner … capacity constraints"); re-running the failed jobs finished
  each.

## Risks

- **The runner's Xcode lags development's.** Releases are built with the
  runner's newest stable Xcode, so wrappa must keep compiling with it; CI
  catching that on every push is the guard. The launcher, checked in, is
  built by whatever Mac last ran `Scripts/rebuild-launcher`.
- **The repo's size** (194 MB of history) is cloned by every caller
  resolving the package; the implementation notes' `binaryTarget` for the
  launcher is the fix if it comes to matter.
