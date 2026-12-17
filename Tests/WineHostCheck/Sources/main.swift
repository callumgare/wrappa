// The test host app: runs one Wine program with its windows shown as this app's own,
// through WineHostKit (Sources/WineHostKit/WineHostKit.docc/HostMode.md § "A program's windows in the app's own").
//
// Environment: WINE_FOLDER, an unpacked wine-mac-builds archive (holding bin/wine);
// WINE_PREFIX, the prefix's folder (made if missing); WINE_PROGRAM, what to run
// (`notepad` unless given); WINE_HOST_LOG, where to log (stderr unless given);
// WINE_HOST_EVENT_TIME, `0` for a Wine without host-event-time.

import AppKit
import WineHostKit

@MainActor
final class Check: NSObject, NSApplicationDelegate {
  let environment = ProcessInfo.processInfo.environment
  var host: WineWindowHost?
  var wine: Process?
  nonisolated let logFile: FileHandle?

  override init() {
    let path = ProcessInfo.processInfo.environment["WINE_HOST_LOG"]
    if let path {
      FileManager.default.createFile(atPath: path, contents: nil)
    }
    logFile = path.flatMap { FileHandle(forWritingAtPath: $0) }
    super.init()
  }

  /// Called from the service's queue too.
  nonisolated func log(_ line: String) {
    let text = Data("\(Date().timeIntervalSince1970) \(line)\n".utf8)
    (logFile ?? FileHandle.standardError).write(text)
  }

  var wineFolder: URL { URL(fileURLWithPath: environment["WINE_FOLDER"] ?? "wine") }
  var prefix: URL { URL(fileURLWithPath: environment["WINE_PREFIX"] ?? "prefix") }

  func applicationDidFinishLaunching(_ notification: Notification) {
    makeMenu()
    do {
      let service = try WineHostService(
        wineFolder: wineFolder, log: { [weak self] in self?.log($0) })
      let clock = WineHostClock(hostEventTime: environment["WINE_HOST_EVENT_TIME"] != "0")
      let host = WineWindowHost(
        service: service, clock: clock, log: { [weak self] in self?.log($0) })
      host.onCloseRequested = { window in host.askToQuit(window, name: "Notepad") }
      host.onWindowShown = { [weak self] window in
        self?.log("shown: \(window.programTitle) \(window.frame) key=\(window.isKeyWindow)")
      }
      host.installWindowMenu()
      self.host = host
      log("service \(service.name), features \(String(service.features, radix: 2))")
      Task { await self.start(service) }
    } catch {
      log("couldn't start: \(error)")
      NSApp.terminate(nil)
    }
  }

  func start(_ service: WineHostService) async {
    var variables = ProcessInfo.processInfo.environment.filter { !$0.key.hasPrefix("WINE") }
    variables["WINEPREFIX"] = prefix.path
    variables["WINEDEBUG"] = "-all,err+all"
    variables["WINEDLLOVERRIDES"] = "mscoree,mshtml="
    variables.merge(service.environment) { _, host in host }
    let hostWindows = [
      "reg", "add", #"HKCU\Software\Wine\Mac Driver"#, "/v", "HostWindows", "/t", "REG_SZ",
      "/d", "y", "/f",
    ]
    log("reg add: \(await run(hostWindows, variables, wait: true))")
    let program = environment["WINE_PROGRAM"] ?? "notepad"
    log("starting \(program)")
    _ = await run(program.split(separator: " ").map(String.init), variables, wait: false)
  }

  func run(_ arguments: [String], _ variables: [String: String], wait: Bool) async -> Int32 {
    let process = Process()
    process.executableURL = wineFolder.appending(path: "bin/wine")
    process.arguments = arguments
    process.environment = variables
    if let logFile { process.standardOutput = logFile; process.standardError = logFile }
    do { try process.run() } catch {
      log("wine didn't start: \(error)")
      return -1
    }
    guard wait else {
      wine = process
      process.terminationHandler = { [weak self] ended in
        self?.log("program ended: \(ended.terminationStatus)")
      }
      return 0
    }
    while process.isRunning { try? await Task.sleep(for: .milliseconds(100)) }
    return process.terminationStatus
  }

  func applicationWillTerminate(_ notification: Notification) {
    let kill = Process()
    kill.executableURL = wineFolder.appending(path: "bin/wineserver")
    kill.arguments = ["-k"]
    kill.environment = ["WINEPREFIX": prefix.path]
    try? kill.run()
    kill.waitUntilExit()
  }

  func makeMenu() {
    let bar = NSMenu()
    let appItem = NSMenuItem()
    let appMenu = NSMenu()
    appMenu.addItem(
      withTitle: "Quit Wine Host Check", action: #selector(NSApplication.terminate(_:)),
      keyEquivalent: "q")
    appItem.submenu = appMenu
    bar.addItem(appItem)
    NSApp.mainMenu = bar
  }
}

let app = NSApplication.shared
let check = Check()
app.delegate = check
app.setActivationPolicy(.regular)
app.run()
