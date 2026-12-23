import Foundation
import Wrappa

extension BuildTable {
  // MARK: Waits, downloads and layers

  /// A wait for a lock: a note while it waits, then how long it waited
  /// (docs/cli/build.md § "Waits and downloads").
  mutating func lock(_ kind: String, _ event: JSONValue, at time: Date) {
    guard let id = event["run"]?.intValue, var state = runs[id] else { return }
    let lock = event["lock"]
    let store = (lock?["stores"]?.arrayValue?.compactMap(\.stringValue) ?? []).joined(
      separator: ", ")
    let isDownload = lock?["kind"]?.stringValue == "download"
    switch kind {
    case "lock-waiting":
      let holder = event["holder"]
      let isApp = holder?["kind"]?.stringValue == "app"
      let who: String
      if let holder, isApp {
        who =
          "\(holder["name"]?.stringValue ?? holder["app"]?.stringValue ?? "an app") (pid \(holder["pid"]?.intValue ?? 0))"
      } else if let holder {
        who = "another build (wrappa build, pid \(holder["pid"]?.intValue ?? 0))"
      } else {
        who = "another build or app"
      }
      if isDownload {
        state.waiting =
          isApp || holder == nil
          ? "Waiting for \(who) to finish downloading this"
          : "Waiting for another build to finish downloading this (wrappa build, pid \(holder?["pid"]?.intValue ?? 0))"
      } else {
        state.waiting = "Waiting for \(who) to close store \(store)"
      }
      state.waitingSince = time
      runs[id] = state
      if isPlain, state.visible || state.hiddenInCompact { plainNote(id, state.waiting ?? "") }
    case "lock-taken":
      let waited = TableText.time(time.timeIntervalSince(state.waitingSince ?? time))
      let label =
        isDownload
        ? "Waited \(waited) for another build's download of it"
        : "Waited \(waited) for store \(store)"
      state.waiting = nil
      if !isPlain { state.endLabels.append([TableSpan("(\(label))", style: TableStyle.added)]) }
      runs[id] = state
      if isPlain, state.visible || state.hiddenInCompact { plainNote(id, "(\(label))") }
    default:
      state.waiting = nil
      runs[id] = state
    }
  }

  /// `plain`'s note under a step, written once, at every detail level.
  mutating func plainNote(_ id: Int, _ text: String) {
    guard let state = runs[id] else { return }
    guard state.visible else {
      // compact's MOUNT, which has no row: the note alone.
      append([row([TableSpan(text, style: TableStyle.added)])], counted: 0)
      return
    }
    head(id)
    append(
      [labelRow([TableSpan(text, style: TableStyle.added)], depth: depth(state), grouped: true)],
      counted: 0)
  }

  /// A download: its progress while it goes, then, in debug, what it took.
  mutating func download(_ kind: String, _ event: JSONValue) {
    guard let id = event["run"]?.intValue, var state = runs[id] else { return }
    switch kind {
    case "download-progress":
      let received = TableText.bytes(event["received"]?.numberValue ?? 0)
      let text =
        event["total"]?.numberValue.map { "Downloading \(received) of \(TableText.bytes($0))" }
        ?? "Downloading \(received)"
      // Each download of the step a note of its own, by the URL it's downloading from.
      let url = event["url"]?.stringValue ?? ""
      if let index = state.downloading.firstIndex(where: { $0.url == url }) {
        state.downloading[index].text = text
      } else {
        state.downloading.append((url, text))
      }
    case "download-finished":
      // A mirror that served it finishes with its own URL: with one download, that's it.
      let url = event["url"]?.stringValue ?? ""
      if state.downloading.contains(where: { $0.url == url }) {
        state.downloading.removeAll { $0.url == url }
      } else if state.downloading.count == 1 {
        state.downloading = []
      }
      if isDebug, event["outcome"]?.stringValue == "succeeded" {
        let size = TableText.bytes(event["size"]?.numberValue ?? 0)
        let text: String
        if event["from-cache"]?.boolValue == true {
          text = "From the download cache"
        } else if let unpacked = event["unpacked"]?.numberValue {
          text =
            "Downloaded \(size) in \(TableText.time(event["duration"]?.numberValue ?? 0)), unpacked in \(TableText.time(unpacked))"
        } else {
          text = "Downloaded \(size)"
        }
        state.endLabels.append([TableSpan("(\(text))", style: TableStyle.added)])
      }
    default: break
    }
    runs[id] = state
  }

  /// A layer restored: it comes before anything it covers is reached, its stage's row
  /// perhaps included, so it hangs from its stage's row, once that's drawn.
  /// docs/cli/build.md § "Layers in the table"
  mutating func restored(
    _ kind: String, _ id: Int, outcome: String, duration: String, at time: Date
  ) {
    guard kind == "layer-restoring-finished" else {
      restoring = (id, time)
      return
    }
    restoring = nil
    guard isDebug, outcome == "succeeded" else { return }
    let text = "Restored a layer in \(duration)"
    if let stage = plan?.stageRun(of: id), runs[stage] == nil {
      restoredLater[stage] = text
      return
    }
    flushPending()
    append([labelRestored(id, text)])
  }

  /// A layer kept after a step, or restored for a stage: a note while it's going on, kept by
  /// debug (docs/cli/build.md § "Layers in the table").
  mutating func layer(_ kind: String, _ event: JSONValue, at time: Date) {
    guard var id = event["run"]?.intValue else { return }
    let outcome = event["outcome"]?.stringValue ?? "succeeded"
    let duration = TableText.time(event["duration"]?.numberValue ?? 0)
    if kind.hasPrefix("layer-restoring") {
      restored(kind, id, outcome: outcome, duration: duration, at: time)
      return
    }
    // A layer kept once nothing is alive hangs from the run at whose end it's kept, or, when
    // that has no row (compact's STOP), from the step whose result it holds.
    if let after = event["after"]?.intValue, runs[id]?.visible != true, runs[after] != nil {
      id = after
    }
    guard var state = runs[id] else { return }
    switch kind {
    case "layer-keeping-started":
      if state.written { keeping[id] = time } else { state.keepingSince = time }
    default:
      keeping[id] = nil
      state.keepingSince = nil
      let size = event["size"]?.numberValue.map { " of \(TableText.bytes($0))" } ?? ""
      var cap: [TableSpan]?
      switch outcome {
      case "succeeded":
        if isDebug {
          if state.written {
            flushPending()
            append([
              labelRow(
                [TableSpan("(Kept a layer\(size) in \(duration))", style: TableStyle.added)],
                depth: depth(state), grouped: false)
            ])
          } else {
            state.endLabels.append([
              TableSpan("(Kept a layer\(size) in \(duration))", style: TableStyle.added)
            ])
          }
        }
      case "cancelled":
        cap = [
          TableSpan(
            "Cancelled while keeping a layer", style: TableStyle.cancelled, mayShorten: false)
        ]
      default:
        cap =
          [TableSpan("Couldn't keep a layer: ", style: TableStyle.failure)]
          + failureSpans(event["error"], capitalised: false)
      }
      if let cap {
        if state.written {
          flushPending()
          append([capRow(cap, depth: depth(state))])
        } else {
          state.cap = cap
        }
      }
    }
    runs[id] = state
  }

  /// debug's note of a layer restored, under its stage's row: `(<text>)`.
  func labelRestored(_ id: Int, _ text: String) -> TableRow {
    let depth = plan?.stageRun(of: id).flatMap { runs[$0]?.depth }.map { $0 + 1 } ?? 0
    return bodyLabelRow(text, depth: depth, muted: false)
  }
}
