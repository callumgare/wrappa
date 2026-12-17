import Foundation
import Wrappa

/// Builds the examples gallery's Stay Awake, an app made from one shell script.
func buildStayAwake(
  from folder: URL, to app: URL, configuration: Configuration = .init()
) async throws {
  let wrappa = try Wrappa(configuration: configuration)

  var request = BuildRequest(file: folder.appending(path: "app.wap"))
  request.access = .init(paths: [folder.appending(path: "stay-awake.sh")])
  request.destination = .init(app)

  // What's wrong with the file, as `wrappa lint` prints it.
  let report = try await wrappa.lint(request)
  for problem in report.problems + report.warnings { print(problem) }

  // What a build would do, as `wrappa plan` prints it. A file with problems throws.
  print(try await wrappa.plan(request).text)

  // Build it, and install it at `app`.
  try await wrappa.build(request) { event in print(event.kind) }
  print("Built \(app.path)")

  // Old layers are pruned in the background: a process waits for that before it exits.
  await wrappa.layers.waitForPruning()
}
