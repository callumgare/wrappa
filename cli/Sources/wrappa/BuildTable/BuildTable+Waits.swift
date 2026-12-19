import Foundation
import Wrappa

extension BuildTable {
  // MARK: Waits, downloads and layers

  /// A wait for a lock: a note while it waits, then how long it waited
  /// (docs/cli.md § "Waits and downloads").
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
      if isPlain, state.visible { plainNote(id, state.waiting ?? "") }
    case "lock-taken":
      let waited = TableText.time(time.timeIntervalSince(state.waitingSince ?? time))
      let label =
        isDownload
        ? "Waited \(waited) for another build's download of it"
        : "Waited \(waited) for store \(store)"
      state.waiting = nil
      if !isPlain { state.endLabels.append([TableSpan("(\(label))", style: TableStyle.added)]) }
      runs[id] = state
      if isPlain, state.visible { plainNote(id, "(\(label))") }
    default:
      state.waiting = nil
      runs[id] = state
    }
  }

  /// `plain`'s note under a step, written once, at every detail level.
  mutating func plainNote(_ id: Int, _ text: String) {
    head(id)
    guard let state = runs[id] else { return }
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
      state.downloading =
        event["total"]?.numberValue.map { "Downloading \(received) of \(TableText.bytes($0))" }
        ?? "Downloading \(received)"
    case "download-finished":
      state.downloading = nil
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
    default:
      state.downloading = nil
    }
    runs[id] = state
  }

  /// A layer kept after a step, or restored for a stage: a note while it's going on, kept by
  /// debug (docs/cli.md § "Layers in the table").
  mutating func layer(_ kind: String, _ event: JSONValue, at time: Date) {
    guard let id = event["run"]?.intValue, var state = runs[id] else { return }
    let outcome = event["outcome"]?.stringValue ?? "succeeded"
    let duration = TableText.time(event["duration"]?.numberValue ?? 0)
    switch kind {
    case "layer-restoring-started":
      restoring = (id, time)
    case "layer-restoring-finished":
      restoring = nil
      if isDebug, outcome == "succeeded" {
        append([labelRestored(id, "(Restored a layer in \(duration))")])
      }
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
          + failureSpans(event["error"])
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

  /// debug's note of a layer restored, under its stage's row.
  func labelRestored(_ id: Int, _ text: String) -> TableRow {
    var stage = plan?.runs[id]?.parent
    while let found = stage, plan?.runs[found]?.stage == nil { stage = plan?.runs[found]?.parent }
    let depth = stage.flatMap { runs[$0]?.depth }.map { $0 + 1 } ?? 0
    return bodyLabelRow(String(text.dropFirst().dropLast()), depth: depth, muted: false)
  }
}
