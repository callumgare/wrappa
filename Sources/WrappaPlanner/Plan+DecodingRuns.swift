import Foundation
import WrappaExtensionKit
import WrappaSyntax

// Reading the plan's statements and runs back (docs/formats/plan.md § "Statements",
// § "The run order").
extension PlanReader {
  /// A statement as `statements` lists it (docs/formats/plan.md § "Statements").
  func statement(_ value: JSONValue) throws -> PlanStatement {
    let instruction: PlanStatement.Instruction
    if let keyword = value["instruction"]?.stringValue {
      instruction = .keyword(keyword)
    } else {
      instruction = .registered(
        keyword: try string(value["instruction"]?["keyword"], "an instruction's keyword"),
        by: Int(try number(value["instruction"]?["registered-by"], "registered-by")))
    }
    var statement = PlanStatement(
      id: Int(try number(value["id"], "a statement's id")), instruction: instruction,
      content: try array(value["content"], "content").map { chunk in
        PlanChunk(
          text: chunk["text"]?.stringValue,
          at: try chunk["at"].map { try location($0).0 },
          display: try string(chunk["display"], "a chunk's display"),
          spans: try array(chunk["spans"], "spans").map { span in
            PlanChunk.Span(
              start: Int(try number(span["start"], "a span's start")),
              end: Int(try number(span["end"], "a span's end")),
              kind: try string(span["kind"], "a span's kind"))
          })
      })
    if let bodies = value["bodies"] {
      statement.bodies = try array(bodies, "bodies").map { body in
        body == .null ? nil : try array(body, "a body").map { Int(try number($0, "an id")) }
      }
    }
    statement.registers = value["registers"]
    if let origin = value["origin"] {
      statement.origin = PlanStatement.Origin(
        use: Int(try number(origin["use"], "an origin's use")),
        handler: try string(origin["handler"], "an origin's handler"))
    }
    statement.execute = value["execute"]?.boolValue ?? false
    statement.detached = value["detached"]?.boolValue ?? false
    return statement
  }

  /// A run as `run-order` and `build-end` list it (docs/formats/plan.md
  /// § "The run order"); a step's fields kept as read.
  func run(_ value: JSONValue) throws -> PlanRun {
    var run = PlanRun(
      run: Int(try number(value["run"], "a run's id")),
      statement: Int(try number(value["statement"], "a run's statement")))
    run.parent = value["in"]?.intValue
    run.round = value["round"]?.intValue
    for (field, given) in value.objectValue ?? [:] {
      switch field {
      case "run", "statement", "in", "round": continue
      case _ where PlanRun.ownFields.contains(field): run.fields[field] = given
      default: run.stepFields[field] = given
      }
    }
    return run
  }
}

extension JSONValue? {
  /// The value, or nil where there's none or it's `null`. `{ $0 == .null ? nil : $0 }`
  /// can't say it, as `nil` there is `JSONValue`'s own `null`.
  var nonNull: JSONValue? {
    guard let value = self, value != .null else { return nil }
    return value
  }
}
