import DiskImages
import Foundation
import WrappaExtensionKit

/// What stops a build's processes, and detaches the disk images it attached, when the
/// process running wrappa ends mid-build without doing so itself
/// (docs/wrapp/processes-and-mounts.md § "A `RUN`'s processes"; how and why:
/// docs/internals/sandbox-and-processes.md § "When wrappa ends mid-build").
///
/// A build starts a watcher (``Watcher``): the launcher it ships, run as
/// `wrappa-launcher --watch-build <work> <session>` in a session of its own, reading a
/// pipe only wrappa can write. wrappa writes `done` when the build has ended, having
/// stopped everything itself; the pipe ending without it means wrappa has gone, however
/// it went, and the watcher stops what the build left. The next `Wrappa.init` does the
/// same for a build whose watcher was killed too.
package enum BuildWatch {
  /// Where a build keeps what it starts and attaches: its work folder (`builds/<id>`,
  /// with its steps' containers in `containment/`) and its session's folder (its started
  /// processes' containers in `processes/<n>/containment`).
  package struct Folders: Sendable, Equatable {
    package var work: URL
    package var session: URL

    package init(work: URL, session: URL) {
      self.work = work
      self.session = session
    }
  }

  /// The containers a build made, whether or not anything is still in them.
  package static func containers(of folders: Folders) -> [Container] {
    let manager = FileManager.default
    func subfolders(of folder: URL) -> [URL] {
      let names =
        (try? manager.contentsOfDirectory(atPath: folder.path(percentEncoded: false))) ?? []
      return names.sorted().map { folder.appending(path: $0, directoryHint: .isDirectory) }
    }
    let steps = subfolders(of: folders.work.appending(path: "containment"))
    let started = subfolders(of: folders.session.appending(path: "processes")).map {
      $0.appending(path: "containment", directoryHint: .isDirectory)
    }
    return (steps + started).compactMap(Container.init(existing:))
  }

  /// Stops what's in each of a build's containers, as `STOP` does, then detaches each disk
  /// image whose file, or a volume's mount point, is in its folders. Returns what couldn't
  /// be ended (stuck in the kernel).
  @discardableResult
  package static func stopAll(_ folders: Folders, tools: DiskImages.Tools = .system) async
    -> [pid_t]
  {
    let left = await withTaskGroup(of: [pid_t].self) { group in
      for container in containers(of: folders) {
        group.addTask { await container.stop() }
      }
      return await group.reduce(into: []) { $0 += $1 }
    }
    // After the processes, so none still has a file open on an image.
    _ = try? await offThePool {
      let info = try DiskImages.info(tools: tools)
      for device in DiskImages.attachedDevices(
        within: [folders.work, folders.session], in: info)
      {
        DiskImages.detach(device, tools: tools)
      }
    }
    return left
  }

  /// What the watcher writes when the build has ended by itself.
  static let doneLine = "done\n"

  /// The watcher's side, run by `wrappa-launcher --watch-build`: reads its input until it
  /// ends; ended without `done`, wrappa has gone mid-build, and what the build left is
  /// stopped.
  package static func watch(_ folders: Folders, input: Int32 = STDIN_FILENO) async {
    let said = (try? await offThePool { readToEnd(input) }) ?? ""
    guard !said.contains(doneLine) else { return }
    await stopAll(folders)
  }

  /// Everything read from `descriptor` until it ends or fails.
  private static func readToEnd(_ descriptor: Int32) -> String {
    var data = Data()
    var buffer = [UInt8](repeating: 0, count: 256)
    while true {
      let count = read(descriptor, &buffer, buffer.count)
      if count > 0 {
        data.append(contentsOf: buffer.prefix(count))
      } else if count < 0 && errno == EINTR {
        continue
      } else {
        break
      }
    }
    return String(decoding: data, as: UTF8.self)
  }

  /// A build's watcher, from wrappa's side.
  package final class Watcher: Sendable {
    private let pipe: Locked<Int32?>

    private init(pipe: Int32) {
      self.pipe = Locked(pipe)
    }

    /// Starts `launcher` watching a build's folders. The pipe's write end is wrappa's
    /// alone: close-on-exec, so no program it starts holds it open after it ends.
    package static func start(launcher: URL, folders: Folders) throws -> Watcher {
      var ends: [Int32] = [0, 0]
      guard Darwin.pipe(&ends) == 0 else { throw SpawnError(code: errno, program: "pipe") }
      for end in ends { _ = fcntl(end, F_SETFD, FD_CLOEXEC) }
      // A watcher that has gone makes a write fail, never end wrappa with SIGPIPE.
      _ = fcntl(ends[1], F_SETNOSIGPIPE, 1)
      let null = open("/dev/null", O_WRONLY | O_CLOEXEC)
      defer {
        close(ends[0])
        if null >= 0 { close(null) }
      }
      do {
        _ = try SpawnedProcess.spawn(
          launcher.path(percentEncoded: false),
          arguments: [
            "--watch-build", folders.work.path(percentEncoded: false),
            folders.session.path(percentEncoded: false),
          ],
          environment: [:], workingDirectory: URL(fileURLWithPath: "/"), output: null,
          input: ends[0])
      } catch {
        close(ends[1])
        throw error
      }
      return Watcher(pipe: ends[1])
    }

    /// The build has ended, having stopped what it started itself: the watcher exits
    /// without looking. Called again, it does nothing.
    package func done() {
      var taken: Int32?
      pipe.update { end in
        taken = end
        end = nil
      }
      guard let end = taken else { return }
      _ = BuildWatch.doneLine.withCString { write(end, $0, strlen($0)) }
      close(end)
    }

    deinit { done() }
  }
}
