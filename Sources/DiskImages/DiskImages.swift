import Foundation

/// Disk images through `hdiutil`, which ships with macOS: attaching, detaching, making
/// and converting one, each under the lock wrappa takes on the Mac
/// (docs/implementation-notes.md § "Attaching disk images").
///
/// Shared by wrappa's own unpacker and `WineKit`'s prefix image, so both take the same
/// lock and detach the same way. It depends on no other target.
package enum DiskImages {
  /// How long attaching may take before it's given up on: longer than the two minutes
  /// after which a stuck `hdiutil attach` gives up by itself and lets the disk go.
  package static let attachTimeout: TimeInterval = 150
  /// How long each try at detaching, and each of `hdiutil`'s quick verbs, may take.
  package static let detachTimeout: TimeInterval = 30
  /// How long making or converting an image may take.
  package static let createTimeout: TimeInterval = 15 * 60
  /// How long another image's attach, copy and detach is waited for.
  package static let lockWait: TimeInterval = 30 * 60

  /// The lock wrappa takes on the Mac from before an attach until its detach has
  /// finished (docs/implementation-notes.md § "Attaching disk images").
  package static let attachLock = "/tmp/wrappa-disk-image-attach.lock"

  /// The programs used, and the attach lock taken: macOS's own and the Mac's, or stand-ins
  /// and a lock of its own a test gives, so a test never waits on a real image's attach.
  package struct Tools: Sendable, Equatable {
    package var hdiutil: String
    package var diskutil: String
    package var attachLock: String

    package init(
      hdiutil: String = "/usr/bin/hdiutil", diskutil: String = "/usr/sbin/diskutil",
      attachLock: String = DiskImages.attachLock
    ) {
      self.hdiutil = hdiutil
      self.diskutil = diskutil
      self.attachLock = attachLock
    }

    package static let system = Tools()
  }

  /// An image attached: its whole device and its first volume's folder.
  package struct Attached: Sendable, Equatable {
    /// The whole image's device, `/dev/diskN`, which detaching takes.
    package var device: String
    package var volume: URL

    package init(device: String, volume: URL) {
      self.device = device
      self.volume = volume
    }
  }

  /// Why an `hdiutil` verb failed: what it printed, for the caller to word.
  package struct Failure: Error, CustomStringConvertible {
    package var result: SystemProgram.Result
    package var description: String { "hdiutil: \(result.summary)" }
  }

  /// A failure of the lock itself.
  package struct LockFailure: Error, CustomStringConvertible {
    package var description: String
  }

  /// Runs `body` holding the attach lock: one image at a time on the Mac, across
  /// processes, as several attaches at once can make diskarbitration lose a disk, and a
  /// detach whose unmount stalls, with an attach in that window, can latch it.
  package static func withAttachLock<T>(
    at attachLock: String = attachLock, _ body: () throws -> T
  ) throws -> T {
    // Never through a link: one planted at the lock's path mustn't have a file elsewhere
    // made or its mode changed.
    var descriptor = open(attachLock, O_RDWR | O_CREAT | O_NOFOLLOW | O_CLOEXEC, 0o666)
    if descriptor < 0 && errno == EACCES {
      // Another account's, not writable by this one: read-only takes the lock as well.
      descriptor = open(attachLock, O_RDONLY | O_NOFOLLOW | O_CLOEXEC)
    }
    guard descriptor >= 0 else {
      throw LockFailure(
        description:
          "the disk image lock \(attachLock) can't be opened: \(String(cString: strerror(errno)))"
      )
    }
    defer { close(descriptor) }
    var info = stat()
    guard fstat(descriptor, &info) == 0, info.st_mode & S_IFMT == S_IFREG else {
      throw LockFailure(description: "the disk image lock \(attachLock) isn't a file")
    }
    // Every account's wrappa takes it; only its owner may make it so.
    if info.st_uid == geteuid() { fchmod(descriptor, 0o666) }
    let deadline = Date().addingTimeInterval(lockWait)
    while flock(descriptor, LOCK_EX | LOCK_NB) != 0 {
      guard Date() < deadline else {
        throw LockFailure(
          description:
            "another disk image has been attached for over \(Int(lockWait / 60)) minutes: gave up waiting for it"
        )
      }
      usleep(200_000)
    }
    defer { flock(descriptor, LOCK_UN) }
    return try body()
  }

  /// Attaches an image with `hdiutil attach -plist <options> <image>`; the caller holds
  /// the attach lock.
  ///
  /// Not `diskutil image attach`: one that's stuck hangs for good, its disk served by
  /// `diskimagesiod` (running as `_diskimagesiod`, which only root can stop), while a
  /// stuck `hdiutil attach` gives up after about two minutes and lets the disk go. One
  /// given up on, or failing having attached something, has any disk it attached
  /// detached before this throws.
  package static func attach(
    _ image: URL, options: [String], input: String? = nil, environment: [String: String] = [:],
    tools: Tools = .system
  ) throws -> Attached {
    let result = try SystemProgram.run(
      tools.hdiutil, ["attach", "-plist"] + options + [image.path(percentEncoded: false)],
      timeout: attachTimeout, input: input, environment: environment)
    if result.status == 0, let attached = parseHdiutil(plistPart(of: result.output)) {
      return attached
    }
    var devices = Set(wholeDevice(in: result.output).map { [$0] } ?? [])
    if result.timedOut {
      devices.formUnion((try? attachedDevices(of: image, tools: tools)) ?? [])
    }
    for device in devices { detach(device, tools: tools) }
    throw Failure(result: result)
  }

  /// Detaches an image, forcing it when asked nicely fails, each try with a deadline:
  /// `hdiutil detach`, then `-force`, then `diskutil unmountDisk force` and `eject`.
  /// Whether the device is gone: a try that succeeds counts only once `hdiutil info` no
  /// longer lists the device, as an unmount alone leaves it attached.
  @discardableResult
  package static func detach(_ device: String, tools: Tools = .system) -> Bool {
    let tries: [(String, [String])] = [
      (tools.hdiutil, ["detach", device]),
      (tools.hdiutil, ["detach", device, "-force"]),
      (tools.diskutil, ["unmountDisk", "force", device]),
      (tools.diskutil, ["eject", device]),
    ]
    for (program, arguments) in tries
    where (try? SystemProgram.run(program, arguments, timeout: detachTimeout))?.status == 0 {
      if (try? isAttached(device: device, tools: tools)) == false { return true }
    }
    return false
  }

  /// Runs one of `hdiutil`'s verbs that makes an image (`create`, `convert`), failing
  /// with what it said.
  package static func make(_ arguments: [String], tools: Tools = .system) throws {
    let result = try SystemProgram.run(tools.hdiutil, arguments, timeout: createTimeout)
    guard result.status == 0 else { throw Failure(result: result) }
  }

  /// The whole devices `hdiutil info` lists as attached from an image, by its path;
  /// failing when it can't be asked.
  package static func attachedDevices(of image: URL, tools: Tools = .system) throws -> [String] {
    attachedDevices(of: image, in: try info(tools: tools))
  }

  /// The whole devices `hdiutil info` lists with a volume mounted at a folder; failing
  /// when it can't be asked.
  package static func attachedDevices(mountedAt folder: URL, tools: Tools = .system) throws
    -> [String]
  {
    attachedDevices(mountedAt: folder, in: try info(tools: tools))
  }

  /// Whether `hdiutil info` lists a whole device as attached from any image; failing
  /// when it can't be asked, which is never taken for "not attached".
  package static func isAttached(device: String, tools: Tools = .system) throws -> Bool {
    devices(in: try info(tools: tools)) { _ in true }.contains(device)
  }

  /// `hdiutil info -plist`'s output, failing with what it said.
  package static func info(tools: Tools = .system) throws -> String {
    let result = try SystemProgram.run(tools.hdiutil, ["info", "-plist"], timeout: detachTimeout)
    guard result.status == 0, !result.timedOut else { throw Failure(result: result) }
    return result.output
  }

  /// `hdiutil info -plist`'s images.
  static func images(in output: String) -> [[String: Any]] {
    guard
      let plist = try? PropertyListSerialization.propertyList(
        from: Data(output.utf8), format: nil) as? [String: Any],
      let images = plist["images"] as? [[String: Any]]
    else { return [] }
    return images
  }

  /// `hdiutil info -plist`'s whole devices attached from an image.
  package static func attachedDevices(of image: URL, in output: String) -> [String] {
    let paths: Set<String> = [MacPath.text(image), MacPath.realText(image)]
    return devices(in: output) { entry in
      guard let path = entry["image-path"] as? String else { return false }
      return paths.contains(MacPath.normalized(path))
        || paths.contains(MacPath.realText(URL(fileURLWithPath: path)))
    }
  }

  /// `hdiutil info -plist`'s whole devices with a volume mounted at a folder.
  package static func attachedDevices(mountedAt folder: URL, in output: String) -> [String] {
    let paths: Set<String> = [MacPath.text(folder), MacPath.realText(folder)]
    return devices(in: output) { entry in
      let entities = entry["system-entities"] as? [[String: Any]] ?? []
      return entities.contains { entity in
        guard let mount = entity["mount-point"] as? String else { return false }
        return paths.contains(MacPath.normalized(mount))
          || paths.contains(MacPath.realText(URL(fileURLWithPath: mount)))
      }
    }
  }

  /// `hdiutil info -plist`'s whole devices whose image file, or a volume's mount point,
  /// is in one of `folders`: what a build attached, as it attaches images only from its
  /// work folders, or mounts them there.
  package static func attachedDevices(within folders: [URL], in output: String) -> [String] {
    let roots = folders.flatMap { folder in
      [MacPath.text(folder), MacPath.realText(folder)].map { $0.hasSuffix("/") ? $0 : $0 + "/" }
    }
    func isIn(_ path: String) -> Bool {
      let forms = [MacPath.normalized(path), MacPath.realText(URL(fileURLWithPath: path))]
      return forms.contains { form in roots.contains { (form + "/").hasPrefix($0) } }
    }
    return devices(in: output) { entry in
      if let image = entry["image-path"] as? String, isIn(image) { return true }
      let entities = entry["system-entities"] as? [[String: Any]] ?? []
      return entities.contains { ($0["mount-point"] as? String).map(isIn) ?? false }
    }
  }

  /// The whole devices of the images in `hdiutil info`'s output that `matches` picks.
  static func devices(in output: String, where matches: ([String: Any]) -> Bool) -> [String] {
    var devices: [String] = []
    for entry in images(in: output) where matches(entry) {
      let entities = entry["system-entities"] as? [[String: Any]] ?? []
      for device in entities.compactMap({ ($0["dev-entry"] as? String).flatMap(wholeDevice) })
      where !devices.contains(device) {
        devices.append(device)
      }
    }
    return devices
  }

  /// A tool's output from its property list on: an agreement shown first comes before it.
  package static func plistPart(of output: String) -> String {
    guard let start = output.range(of: "<?xml") else { return output }
    return String(output[start.lowerBound...])
  }

  /// The first `/dev/diskN` a tool printed.
  package static func wholeDevice(in output: String) -> String? {
    guard let range = output.range(of: #"/dev/disk[0-9]+"#, options: .regularExpression) else {
      return nil
    }
    return String(output[range])
  }

  /// `hdiutil attach -plist`'s first volume, and the image's device.
  package static func parseHdiutil(_ output: String) -> Attached? {
    guard
      let plist = try? PropertyListSerialization.propertyList(
        from: Data(output.utf8), format: nil) as? [String: Any],
      let entities = plist["system-entities"] as? [[String: Any]],
      let device = entities.compactMap({ $0["dev-entry"] as? String }).first.flatMap(wholeDevice),
      let mount = entities.compactMap({ $0["mount-point"] as? String }).first
    else { return nil }
    return Attached(device: device, volume: URL(fileURLWithPath: mount))
  }
}

/// Runs one of macOS's own programs to its end, or until a deadline, reading its output.
package enum SystemProgram {
  package struct Result: Sendable {
    package var status: Int32
    package var output: String
    package var errorOutput: String
    package var timedOut: Bool

    package init(status: Int32, output: String, errorOutput: String, timedOut: Bool) {
      self.status = status
      self.output = output
      self.errorOutput = errorOutput
      self.timedOut = timedOut
    }

    package var summary: String {
      if timedOut { return "it didn't finish in time" }
      let text = (errorOutput.isEmpty ? output : errorOutput)
        .trimmingCharacters(in: .whitespacesAndNewlines)
      return "exit \(status)" + (text.isEmpty ? "" : ": \(text)")
    }
  }

  /// `input` is written to its standard input, which is otherwise empty; `environment`
  /// is added to this process's own.
  package static func run(
    _ executable: String, _ arguments: [String], timeout: TimeInterval,
    input: String? = nil, environment: [String: String] = [:]
  ) throws -> Result {
    let folder = FileManager.default.temporaryDirectory
      .appending(path: "wrappa-program-\(UUID().uuidString)", directoryHint: .isDirectory)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: folder) }
    let outputFile = folder.appending(path: "out")
    let errorFile = folder.appending(path: "err")
    FileManager.default.createFile(atPath: outputFile.path(percentEncoded: false), contents: nil)
    FileManager.default.createFile(atPath: errorFile.path(percentEncoded: false), contents: nil)
    let process = Process()
    process.executableURL = URL(fileURLWithPath: executable)
    process.arguments = arguments
    process.standardOutput = try FileHandle(forWritingTo: outputFile)
    process.standardError = try FileHandle(forWritingTo: errorFile)
    if !environment.isEmpty {
      process.environment = ProcessInfo.processInfo.environment.merging(environment) { $1 }
    }
    let inputPipe = input.map { _ in Pipe() }
    process.standardInput = inputPipe ?? FileHandle.nullDevice
    try process.run()
    if let inputPipe, let input {
      // Small enough for the pipe's buffer, so writing never waits on the program.
      try? inputPipe.fileHandleForWriting.write(contentsOf: Data(input.utf8))
      try? inputPipe.fileHandleForWriting.close()
    }
    let deadline = Date().addingTimeInterval(timeout)
    var timedOut = false
    while process.isRunning {
      if Date() > deadline {
        timedOut = true
        process.terminate()
        usleep(500_000)
        if process.isRunning { kill(process.processIdentifier, SIGKILL) }
        break
      }
      usleep(20_000)
    }
    process.waitUntilExit()
    return Result(
      status: process.terminationStatus,
      output: String(decoding: (try? Data(contentsOf: outputFile)) ?? Data(), as: UTF8.self),
      errorOutput: String(decoding: (try? Data(contentsOf: errorFile)) ?? Data(), as: UTF8.self),
      timedOut: timedOut)
  }
}
