import Foundation
import Wrappa

/// A recorded build drawn as `pretty` draws it, as an asciicast v2 recording: its header,
/// then each frame's bytes with the seconds since the first event, as a terminal would have
/// been written them (docs/implementation-notes.md § "`wrappa replay`"). Made without
/// waiting: the frames fall when `PrettyReporter`'s ticks would, every 50 ms from the first
/// event, each drawing what the events before it did.
enum Cast {
  /// The seconds between frames: `PrettyReporter.frameInterval`'s.
  static let frameInterval: Double = {
    let interval = PrettyReporter.frameInterval.components
    return Double(interval.seconds) + Double(interval.attoseconds) / 1e18
  }()

  /// The recording of `events`, drawn as `settings` say (always coloured, as `pretty` on a
  /// terminal is) for a terminal `width` by `height`.
  static func record(
    _ events: [JSONValue], settings: ReporterSettings, width: Int, height: Int
  ) -> String {
    var screen = PrettyScreen(
      table: BuildTable(options: settings.tableOptions(.pretty)), width: width, height: height,
      colour: true, ascii: settings.ascii)
    let times = events.map { BuildTable.date($0["time"]?.stringValue) }
    let start = times.compactMap { $0 }.first ?? Date(timeIntervalSince1970: 0)
    var recording = header(width: width, height: height, start: start)
    // Frame k falls at start + k × the interval.
    var frame = 0
    var dirty = false
    func at(_ frame: Int) -> Date { start.addingTimeInterval(Double(frame) * frameInterval) }
    func draw(_ frame: Int) {
      guard let bytes = screen.frame(at: at(frame)) else { return }
      recording += line(seconds: Double(frame) * frameInterval, bytes)
    }
    for (event, time) in zip(events, times) {
      let time = max(time ?? at(frame), at(frame))
      let due = Int((time.timeIntervalSince(start) / frameInterval).rounded(.down))
      // The frames before it: each, while something on the screen moves; else only the
      // first, which draws what the last event changed.
      while frame < due {
        frame += 1
        if dirty || screen.isLive {
          draw(frame)
          dirty = false
        } else {
          frame = due
        }
      }
      screen.apply(event)
      dirty = true
    }
    // The last frame writes what's left and shows the cursor again.
    frame += 1
    let end = screen.end(at: at(frame))
    if !end.isEmpty { recording += line(seconds: Double(frame) * frameInterval, end) }
    return recording
  }

  /// The recording's first line.
  static func header(width: Int, height: Int, start: Date) -> String {
    "{\"version\": 2, \"width\": \(width), \"height\": \(height), \"timestamp\": "
      + "\(Int(start.timeIntervalSince1970)), \"env\": {\"TERM\": \"xterm-256color\"}}\n"
  }

  /// An output event: `[<seconds>, "o", <bytes>]`, the bytes as a terminal is given them:
  /// each line's end a carriage return and a line feed, as a pty's `ONLCR` makes it.
  static func line(seconds: Double, _ bytes: String) -> String {
    let written = bytes.replacingOccurrences(of: "\n", with: "\r\n")
    return "[\(String(format: "%.3f", seconds)), \"o\", \(jsonString(written))]\n"
  }

  /// Text as a JSON string, its control characters (the escapes) as `\u001b`.
  static func jsonString(_ text: String) -> String {
    var result = "\""
    for scalar in text.unicodeScalars {
      switch scalar {
      case "\"": result += "\\\""
      case "\\": result += "\\\\"
      case "\n": result += "\\n"
      case "\r": result += "\\r"
      case "\t": result += "\\t"
      case _ where scalar.value < 0x20 || scalar.value == 0x7F:
        result += String(format: "\\u%04x", scalar.value)
      default: result.unicodeScalars.append(scalar)
      }
    }
    return result + "\""
  }
}
