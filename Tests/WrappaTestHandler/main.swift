// wrappa-test-handler: the executable handler the handler fixtures register and the kit
// cases drive (Tests/Fixtures/handlers/README.md). Test-only, never a product; `swift test`
// builds it beside the test bundles, as it does wrappa-test-helper.
//
//   wrappa-test-handler replay <transcript>   plays a transcript (Replay.swift)
//   wrappa-test-handler                       plays `<its own path>.replay.jsonl` if
//                                             there is one; otherwise serves its kit
//                                             types (Tests/WrappaTestHandlerTypes) as one
//                                             program
//
// The protocol's descriptor is `WRAPPA_PROTOCOL_FD` (3 if it isn't set).
import Foundation

#if M5A_PENDING
  import WrappaTestHandlerTypes
#endif

let descriptor = ProcessInfo.processInfo.environment["WRAPPA_PROTOCOL_FD"].flatMap(Int32.init) ?? 3
let arguments = CommandLine.arguments

/// The transcript to play, if any: given, or beside the program (a copy a fixture made).
func transcript() -> URL? {
  if arguments.count == 3, arguments[1] == "replay" {
    return URL(fileURLWithPath: arguments[2])
  }
  var size = UInt32(PATH_MAX)
  var path = [CChar](repeating: 0, count: Int(size))
  guard _NSGetExecutablePath(&path, &size) == 0 else { return nil }
  let executable = String(decoding: path.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }, as: UTF8.self)
  let beside = URL(fileURLWithPath: executable + ".replay.jsonl")
  return FileManager.default.fileExists(atPath: beside.path(percentEncoded: false)) ? beside : nil
}

if let transcript = transcript() {
  do {
    var replay = try Replay(transcript: transcript, channel: Channel(descriptor: descriptor))
    exit(replay.run())
  } catch {
    Replay.log("replay: can't read \(transcript.path(percentEncoded: false)): \(error)")
    exit(2)
  }
}

#if M5A_PENDING
  await TestHandlerProgram.main()
#else
  Replay.log(
    "wrappa-test-handler: serving kit types needs the kit's main, which is M5a's"
      + " (Tests/WrappaTestHandlerTypes, under #if M5A_PENDING)")
  exit(2)
#endif
