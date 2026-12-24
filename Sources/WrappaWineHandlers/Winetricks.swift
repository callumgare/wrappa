import Foundation
import WineKit
import WrappaExtensionKit

/// `WINE::WINETRICKS <verb> [--script=<url> --checksum=sha256:<hash>]`: a winetricks verb
/// run on the prefix as the runner runs a program, every download it makes asked of
/// wrappa through a stand-in `curl` (docs/modules/wine/prefix.md § "Winetricks").
struct Winetricks: WrappaInstruction {
  static let keyword = "WINETRICKS"
  static let usableIn: Set<Use> = [.build]

  @Argument(name: "verb") var verb: String
  @Option(name: "script", kind: .text(.url)) var script: String?
  @Option(name: "checksum", kind: .text(.checksum)) var checksum: String?

  /// Where the script, `cabextract`, the stand-ins and winetricks' cache are laid, removed
  /// when the step ends.
  static let folder = "SharedSupport/.wine-winetricks"

  func body(_ step: any StepContext) async throws {
    let what = "WINE::WINETRICKS \(verb)"
    let pin = try scriptPin(step)
    let cabextract = WinePin.named("cabextract", .cabextract, step)
    if step.phase == .plan, let plan = step as? any CorePlanContext {
      let version = try WineState.requireInstalled(step.states, for: what)
      try WineState.requireCreated(step.states, for: what)
      plan.carry("version", WineState.json(version))
      plan.carry("mac-drives", step.states[WineState.macDrives] ?? [:])
      if let server = WineRunner.startedServer(plan.requestContext) {
        plan.carry("server", .number(Double(server)))
      }
    }
    let scriptFile = try await step.download(pin.url, checksum: "sha256:\(pin.sha256)")
    let cabextractFile = try await step.download(
      cabextract.url, checksum: "sha256:\(cabextract.sha256)", headers: cabextract.headers)
    try await step.unlistedDownloads()
    try await WineAtBuild.declareNeeds(step)
    let verb = verb
    try await step.work("winetricks \(verb)") {
      let carried = (step as? any CoreModuleStepContext)?.carried
      let version = WineState.version(from: carried?["version"])
      let wine = try await WineAtBuild.make(step, version: version)
      let folder = try step.tree().appending(path: Self.folder, directoryHint: .isDirectory)
      defer { try? FileManager.default.removeItem(at: folder) }
      let server = carried?["server"]?.intValue
      let installation = wine.installation
      // `tar` unpacks cabextract: a wait, off the pool.
      let laid = try await offThePool {
        try WinetricksFolder.lay(
          folder, script: scriptFile, cabextract: cabextractFile, wine: installation,
          besideServer: server != nil)
      }
      var environment = wine.environment
      environment.merge(laid.environment) { $1 }
      let withStandIns = WineAtBuild(
        step: step, installation: wine.installation, environment: environment,
        runner: wine.runner)
      let serving = Task {
        await WinetricksRequests(
          folder: laid.requests, script: scriptFile, step: step,
          processes: WineProcesses(wine.installation),
          wait: WineRunner.leftoverWait(step, timeLeft: nil)
        ).serve()
      }
      defer { serving.cancel() }
      try await WineRunner.runProgram(
        WineCommand(
          program: URL(fileURLWithPath: "/bin/sh"),
          arguments: [laid.script.path(percentEncoded: false), "-q", verb]),
        withStandIns, step, server: server, wait: WineRunner.leftoverWait(step, timeLeft: nil),
        named: "winetricks \(verb)", failing: "the verb wasn't installed",
        session: BuildSession.macDrives(carried?["mac-drives"]))
    }
  }

  /// The module's pin, or `--script` with its `--checksum`.
  func scriptPin(_ step: any StepContext) throws -> WinePin {
    switch (script, checksum) {
    case (nil, nil):
      return WinePin.named("winetricks", .winetricks, step)
    case (let url?, let checksum?):
      guard checksum.hasPrefix("sha256:") else {
        throw step.refuse(
          "WINE::WINETRICKS --checksum=\(checksum) isn't a SHA-256: it's sha256:<hash>")
      }
      return WinePin(url: url, sha256: String(checksum.dropFirst("sha256:".count)))
    default:
      throw step.refuse(
        "WINE::WINETRICKS --script and --checksum are given together: the script is "
          + "pinned by its checksum")
    }
  }
}

/// `SharedSupport/.wine-winetricks/`: the script, `cabextract`, the stand-ins, the cache,
/// and the stand-ins' requests (docs/internals/wine.md § "Winetricks' stand-ins").
struct WinetricksFolder {
  var script: URL
  var requests: URL
  var environment: [String: String]

  static func lay(
    _ folder: URL, script: URL, cabextract: URL, wine: WineInstallation, besideServer: Bool
  ) throws -> WinetricksFolder {
    let manager = FileManager.default
    if manager.fileExists(atPath: folder.path(percentEncoded: false)) {
      try manager.removeItem(at: folder)
    }
    let standIns = folder.appending(path: "stand-ins", directoryHint: .isDirectory)
    let requests = folder.appending(path: "requests", directoryHint: .isDirectory)
    let cache = folder.appending(path: "cache", directoryHint: .isDirectory)
    let unpacked = folder.appending(path: "cabextract", directoryHint: .isDirectory)
    for made in [standIns, requests, cache, unpacked] {
      try manager.createDirectory(at: made, withIntermediateDirectories: true)
    }
    let laidScript = folder.appending(path: "winetricks")
    try manager.copyItem(at: script, to: laidScript)
    let cabextractBin = try unpack(cabextract, into: unpacked)
    try write(curlStandIn, to: standIns.appending(path: "curl"))
    try write(wineserverStandIn, to: standIns.appending(path: "wineserver"))
    try write(lipoStandIn, to: standIns.appending(path: "lipo"))
    var environment = [
      "WINE": wine.wineProgram.path(percentEncoded: false),
      "WINESERVER": standIns.appending(path: "wineserver").path(percentEncoded: false),
      "WINETRICKS_DOWNLOADER": "curl",
      "WINETRICKS_LATEST_VERSION_CHECK": "disabled",
      "XDG_CACHE_HOME": HostPath.normalized(cache.path(percentEncoded: false)),
      "PATH": [
        HostPath.normalized(standIns.path(percentEncoded: false)),
        HostPath.normalized(cabextractBin.path(percentEncoded: false)),
        "/usr/bin", "/bin", "/usr/sbin", "/sbin",
      ].joined(separator: ":"),
      "WRAPPA_WINETRICKS_REQUESTS": HostPath.normalized(requests.path(percentEncoded: false)),
      "WRAPPA_WINESERVER": wine.wineserver.path(percentEncoded: false),
    ]
    if besideServer { environment["WRAPPA_WINETRICKS_BESIDE_SERVER"] = "1" }
    return WinetricksFolder(script: laidScript, requests: requests, environment: environment)
  }

  /// `cabextract`'s archive unpacked: the folder its one `bin/cabextract` is in.
  static func unpack(_ archive: URL, into folder: URL) throws -> URL {
    let tar = Process()
    tar.executableURL = URL(fileURLWithPath: "/usr/bin/tar")
    tar.arguments = [
      "-xf", archive.path(percentEncoded: false), "-C", folder.path(percentEncoded: false),
    ]
    tar.standardOutput = FileHandle.nullDevice
    tar.standardError = FileHandle.nullDevice
    try tar.run()
    tar.waitUntilExit()
    guard tar.terminationStatus == 0 else {
      throw Refusal(
        "cabextract's archive couldn't be unpacked (tar exited \(tar.terminationStatus))")
    }
    let found =
      FileManager.default.enumerator(at: folder, includingPropertiesForKeys: nil)?
      .compactMap { $0 as? URL }
      .filter {
        $0.lastPathComponent == "cabextract"
          && $0.deletingLastPathComponent().lastPathComponent == "bin" && !wineIsFolder($0)
      } ?? []
    guard found.count == 1, let program = found.first else {
      throw Refusal("cabextract's archive should hold one bin/cabextract, but holds \(found.count)")
    }
    return program.deletingLastPathComponent()
  }

  static func write(_ text: String, to file: URL) throws {
    try Data(text.utf8).write(to: file)
    try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: file.path)
  }

  /// Hands a request to the handler and waits for its answer: `ask <kind> <lines…>`
  /// writes them, then exits with the status the handler writes.
  static let ask = #"""
    ask() {
      id="$$-$(date +%s)-$RANDOM"
      dir="$WRAPPA_WINETRICKS_REQUESTS"
      printf '%s\n' "$@" > "$dir/$id.writing"
      mv "$dir/$id.writing" "$dir/$id.request"
      while [ ! -e "$dir/$id.status" ]; do sleep 0.05; done
      status=$(cat "$dir/$id.status")
      rm -f "$dir/$id.status"
    }
    """#

  /// The stand-in `curl`: curl's options as winetricks passes them, its one URL handed to
  /// the handler, written to `-o <file>` or to its output; exits 22 when it's refused.
  static let curlStandIn =
    #"""
    #!/bin/sh
    # wrappa's stand-in curl, for winetricks (docs/modules/wine.md, "Winetricks"): wrappa
    # makes every download.

    """# + ask
      + #"""

      url=""
      out=""
      while [ $# -gt 0 ]; do
        case "$1" in
        -o|--output) out="$2"; shift 2; continue ;;
        --output=*) out="${1#--output=}" ;;
        -A|--user-agent|-H|--header|-e|--referer|-u|--user|-C|--continue-at|-m|--max-time|\
        --connect-timeout|--retry|--retry-delay|--retry-max-time|-w|--write-out|-x|--proxy|\
        -b|--cookie|-c|--cookie-jar|-d|--data|-r|--range|-K|--config|-z|--time-cond|\
        --limit-rate|-Y|--speed-limit|-y|--speed-time|--max-redirs|--cacert|--capath)
          shift 2; continue ;;
        -*) ;;
        *) url="$1" ;;
        esac
        shift
      done
      if [ -z "$url" ]; then echo "curl: no URL given" >&2; exit 2; fi
      body=""
      if [ -z "$out" ] || [ "$out" = "-" ]; then
        body="$WRAPPA_WINETRICKS_REQUESTS/body-$$"
        out="$body"
      fi
      case "$out" in /*) ;; *) out="$(pwd)/$out" ;; esac
      ask download "$url" "$out"
      if [ -n "$body" ]; then
        [ "$status" = 0 ] && cat "$body"
        rm -f "$body"
      fi
      [ "$status" = 0 ] || echo "curl: (22) wrappa couldn't download $url" >&2
      exit "$status"

      """#

  /// The stand-in `wineserver`: `-w` beside a started server waits by Wine's process
  /// list, through the handler; every other call is Wine's own.
  static let wineserverStandIn =
    #"""
    #!/bin/sh
    # wrappa's stand-in wineserver, for winetricks (docs/modules/wine.md, "Winetricks").

    """# + ask
      + #"""

      if [ "$1" = "-w" ] && [ -n "$WRAPPA_WINETRICKS_BESIDE_SERVER" ]; then
        ask wait
        exit "$status"
      fi
      exec "$WRAPPA_WINESERVER" "$@"

      """#

  /// The stand-in `lipo`: macOS's own needs the Command Line Tools, and without an answer
  /// winetricks looks for a `wine64` that isn't there. Every Wine build is x86_64.
  static let lipoStandIn =
    #"""
    #!/bin/sh
    # wrappa's stand-in lipo, for winetricks (docs/modules/wine.md, "Winetricks").
    if [ "$1" = "-archs" ]; then echo x86_64; exit 0; fi
    echo "lipo: wrappa's stand-in only answers -archs" >&2
    exit 1

    """#
}

/// The handler's side of the stand-ins: each request found in the folder answered, until
/// it's cancelled.
struct WinetricksRequests: Sendable {
  var folder: URL
  var script: URL
  var step: any StepContext
  var processes: WineProcesses
  var wait: LeftoverWait

  func serve() async {
    let manager = FileManager.default
    while !Task.isCancelled {
      let found =
        (try? manager.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil))
        ?? []
      let requests = found.filter { $0.pathExtension == "request" }
      if requests.isEmpty {
        try? await Task.sleep(for: .milliseconds(50))
        continue
      }
      for request in requests {
        let lines =
          (try? String(contentsOf: request, encoding: .utf8))?
          .split(separator: "\n", omittingEmptySubsequences: false).map(String.init) ?? []
        try? manager.removeItem(at: request)
        let status = await answer(lines)
        let id = request.deletingPathExtension().lastPathComponent
        let written = folder.appending(path: "\(id).status-writing")
        try? Data("\(status)\n".utf8).write(to: written)
        try? manager.moveItem(at: written, to: folder.appending(path: "\(id).status"))
      }
    }
  }

  func answer(_ lines: [String]) async -> Int32 {
    switch lines.first {
    case "download" where lines.count >= 3:
      return await download(lines[1], to: URL(fileURLWithPath: lines[2]))
    case "wait":
      _ = await WineRunner.waitForPrograms(processes, wait)
      return 0
    default:
      log("winetricks' stand-in asked something wrappa doesn't know: \(lines.first ?? "")")
      return 2
    }
  }

  /// docs/internals/wine.md § "Winetricks' stand-ins" - asked of wrappa as an unlisted download, with
  /// the SHA-256 the script gives on the URL's line; refused or failing, curl's 22.
  func download(_ url: String, to file: URL) async -> Int32 {
    let sha256 = Self.sha256(of: url, in: script)
    do {
      let downloaded = try await step.download(url, checksum: sha256.map { "sha256:\($0)" })
      let manager = FileManager.default
      try manager.createDirectory(
        at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
      if manager.fileExists(atPath: file.path(percentEncoded: false)) {
        try manager.removeItem(at: file)
      }
      try manager.copyItem(at: downloaded, to: file)
      log("winetricks downloaded \(url)")
      return 0
    } catch {
      log("winetricks' download of \(url) failed: \(error)")
      return 22
    }
  }

  /// The SHA-256 on the first line of the script holding the URL, when there's one.
  static func sha256(of url: String, in script: URL) -> String? {
    guard let text = try? String(contentsOf: script, encoding: .utf8) else { return nil }
    for line in text.split(separator: "\n") {
      // The URL as a whole word, never part of a longer one.
      let words = line.split(whereSeparator: { " \t\"'".contains($0) })
      guard let index = words.firstIndex(where: { $0 == url }) else { continue }
      if let hash = words[(index + 1)...].first(where: {
        $0.count == 64 && $0.allSatisfy(\.isHexDigit)
      }) {
        return hash.lowercased()
      }
    }
    return nil
  }

  func log(_ line: String) {
    (step as? any CoreModuleStepContext)?.log(line)
  }
}
