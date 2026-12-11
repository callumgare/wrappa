// gen-cli-docs: writes the CLI reference's pages, one per command, from what
// `wrappa --experimental-dump-help` prints (docs/documentation-tooling.md § "Decision").
// Run by Scripts/build-website; the pages it writes are never committed.
//
//   gen-cli-docs <dump-help.json | -> <folder> [--guide <url>]
import Foundation

func fail(_ message: String) -> Never {
  FileHandle.standardError.write(Data("gen-cli-docs: \(message)\n".utf8))
  exit(2)
}

var arguments = Array(CommandLine.arguments.dropFirst())
var guide: String?
if let index = arguments.firstIndex(of: "--guide") {
  guard index + 1 < arguments.count else { fail("--guide needs a URL") }
  guide = arguments[index + 1]
  arguments.removeSubrange(index...(index + 1))
}
guard arguments.count == 2 else {
  fail("usage: gen-cli-docs <dump-help.json | -> <folder> [--guide <url>]")
}

let data: Data
do {
  data =
    arguments[0] == "-"
    ? FileHandle.standardInput.readDataToEndOfFile()
    : try Data(contentsOf: URL(fileURLWithPath: arguments[0]))
} catch {
  fail("can't read \(arguments[0]): \(error.localizedDescription)")
}

let help: DumpHelp
do {
  help = try JSONDecoder().decode(DumpHelp.self, from: data)
} catch {
  fail("the dump-help JSON isn't the shape this reads: \(error)")
}

let folder = URL(fileURLWithPath: arguments[1], isDirectory: true)
do {
  try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
  let pages = Pages(help: help, guide: guide).pages()
  for page in pages {
    try page.text.write(to: folder.appending(path: page.name), atomically: true, encoding: .utf8)
  }
  print("gen-cli-docs: wrote \(pages.count) pages to \(folder.path(percentEncoded: false))")
} catch {
  fail("can't write the pages: \(error.localizedDescription)")
}
