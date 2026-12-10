// wrappa-test-handler: the executable handler the handler fixtures register and the kit
// cases drive (Tests/Fixtures/handlers/README.md). Test-only, never a product; `swift test`
// builds it beside the test bundles, as it does wrappa-test-helper.
//
//   wrappa-test-handler replay <transcript>   plays a transcript (Replay.swift)
//   wrappa-test-handler rules <rules>         answers by rules (Rules.swift)
//   wrappa-test-handler <rules script>        answers by the rules in a script whose
//                                             `#!` line names this program, as the
//                                             kernel runs one: the rules are the
//                                             handler's own file, which it may read in
//                                             any sandbox, and the one file a build
//                                             copies into an app
//   wrappa-test-handler                       plays `<its own path>.replay.jsonl`, or
//                                             answers by `<its own path>.rules.json`, if
//                                             either is there; otherwise serves its kit
//                                             types (Tests/WrappaTestHandlerTypes) as one
//                                             program
//
// The protocol's descriptor is `WRAPPA_PROTOCOL_FD` (3 if it isn't set).
import Foundation
import WrappaTestHandlerTypes

let descriptor = ProcessInfo.processInfo.environment["WRAPPA_PROTOCOL_FD"].flatMap(Int32.init) ?? 3
let arguments = CommandLine.arguments

/// This program's path, as it was started (a copy, or a link, a fixture made).
func executablePath() -> String? {
  var size = UInt32(PATH_MAX)
  var path = [CChar](repeating: 0, count: Int(size))
  guard _NSGetExecutablePath(&path, &size) == 0 else { return nil }
  return String(decoding: path.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }, as: UTF8.self)
}

/// A file given as `<mode> <file>`, or beside the program as `<its path><suffix>`.
func file(mode: String, suffix: String) -> URL? {
  if arguments.count == 3, arguments[1] == mode {
    return URL(fileURLWithPath: arguments[2])
  }
  guard let executable = executablePath() else { return nil }
  let beside = URL(fileURLWithPath: executable + suffix)
  return FileManager.default.fileExists(atPath: beside.path(percentEncoded: false)) ? beside : nil
}

if let transcript = file(mode: "replay", suffix: ".replay.jsonl") {
  do {
    var replay = try Replay(transcript: transcript, channel: Channel(descriptor: descriptor))
    exit(replay.run())
  } catch {
    Replay.log("replay: can't read \(transcript.path(percentEncoded: false)): \(error)")
    exit(2)
  }
}

/// The rules a script run by this program holds after its `#!` line, if `path` is one.
func rulesScript(_ path: String) -> String? {
  guard let data = FileManager.default.contents(atPath: path), data.starts(with: Array("#!".utf8)),
    let newline = data.firstIndex(of: UInt8(ascii: "\n"))
  else { return nil }
  return String(decoding: data[data.index(after: newline)...], as: UTF8.self)
}

if arguments.count == 2, let text = rulesScript(arguments[1]) {
  let program = URL(fileURLWithPath: arguments[1]).lastPathComponent
  do {
    let answering = try Rules(
      text: text, channel: Channel(descriptor: descriptor), program: program, path: arguments[1])
    exit(answering.run())
  } catch {
    Replay.log("rules: can't read the rules script \(arguments[1]): \(error)")
    exit(2)
  }
}

if let rules = file(mode: "rules", suffix: ".rules.json") {
  let own = executablePath() ?? "wrappa-test-handler"
  let program = URL(fileURLWithPath: own).lastPathComponent
  do {
    let answering = try Rules(
      file: rules, channel: Channel(descriptor: descriptor), program: program, path: own)
    exit(answering.run())
  } catch {
    Replay.log("rules: can't read \(rules.path(percentEncoded: false)): \(error)")
    exit(2)
  }
}

await TestHandlerProgram.main()
