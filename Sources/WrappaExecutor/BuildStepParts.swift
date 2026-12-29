import Foundation
import WrappaCoreInstructions
import WrappaExtensionKit

/// Where a step is in its build.
package struct StepPlace: Sendable, Hashable {
  /// Its number in the run order, from 1.
  package var number: Int
  /// Its stage's place in the plan's stages.
  package var stage: Int
  /// Its line's `AS` name, for a `RUN --detach`.
  package var asName: String?

  package init(number: Int = 0, stage: Int = 0, asName: String? = nil) {
    self.number = number
    self.stage = stage
    self.asName = asName
  }
}

/// A download no checksum pins, fetched while the build looked for a layer: the file, and
/// the hash its step's key holds (docs/building/what-builds-keep.md § "What a source adds to a key").
package struct Prefetched: Sendable {
  package var file: URL
  package var sha256: String

  package init(file: URL, sha256: String) {
    self.file = file
    self.sha256 = sha256
  }
}

/// What registered handlers do of a step, as the build runs it.
package struct StepHandling: Sendable {
  /// Each path or URL a path scheme's handler downloads: given where to write what it got.
  package var downloads: [String: @Sendable (URL) async throws -> Void] = [:]
  /// Unpacks a level with the unpacker that handles it, or nil for wrappa's own: given the
  /// archive, the level, the path in it the level takes, and a `fetch` mount's URL.
  package var unpack: (@Sendable (URL, Int, String?, String?) async throws -> UnpackedByHandler?)?

  package init() {}
}

/// What a process a `RUN --detach` began reports, for the builder's events: each line it writes,
/// and how it ended (docs/formats/events.md § "The builder's events").
package struct StartedProcessEvents: Sendable {
  package var output: @Sendable (OutputStream, String) -> Void
  package var ended: @Sendable (ProcessEnding) -> Void

  package init(
    output: @escaping @Sendable (OutputStream, String) -> Void,
    ended: @escaping @Sendable (ProcessEnding) -> Void
  ) {
    self.output = output
    self.ended = ended
  }
}
