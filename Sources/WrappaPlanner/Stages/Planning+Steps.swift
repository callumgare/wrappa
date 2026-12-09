import WrappaExtensionKit
import WrappaSyntax

// What a plan has to build, and its problems each said once.
extension Planning {
  /// Problems with each said once: the scope check and the run order can find the same
  /// one, at the same place.
  static func once(_ problems: [Problem]) -> [Problem] {
    var seen: Set<String> = []
    return problems.filter { problem in
      let place = problem.location.map { "\($0)" } ?? problem.message
      return seen.insert("\(problem.check)@\(place)").inserted
    }
  }

  /// Whether the top level has a step, in any branch, or something that may be one: a
  /// custom or module instruction's use.
  static func hasSteps(_ nodes: [BoundNode]) -> Bool {
    nodes.contains { node in
      switch node.meaning {
      // An unknown keyword's been reported, and may have been meant as a step.
      case .custom, .unchecked, .unknown: return true
      case .keyword(let keyword):
        if keyword.name == "STAGE" || keyword.words[0] == "REGISTER" || keyword.name == "LAUNCH" {
          return false
        }
        if treeKeywords.contains(keyword.name) { return true }
        return hasSteps(node.body ?? []) || node.branches.contains { hasSteps($0) }
      }
    }
  }

  /// Plans one node. What runs a process or changes the tree is skipped where there's
  /// none (docs/execution-model.md § "The top level and the tree"). What M2 binds but
  /// doesn't plan yet fails the plan, naming the part that plans it, never silently.
  mutating func planNode(_ node: BoundNode) async {
    switch node.meaning {
    case .keyword(let keyword):
      if ["INPUT", "CONST", "STATE", "SET"].contains(keyword.name) {
        planDeclaration(keyword.name, node)
      } else if let instruction = keyword.instruction {
        guard hasTree || !Self.treeKeywords.contains(keyword.name) else { return }
        await planInstruction(instruction, node)
      } else {
        await planOther(keyword, node)
      }
    case .custom(let name):
      await planUse(of: node, name: name)
    case .unchecked(let name):
      problems.append(
        Problem(
          check: "not-yet-supported", message: "\(name) can't be planned yet",
          location: node.syntax.location))
    case .unknown:
      return
    }
  }

  /// A node of a keyword with no instruction of its own: a block, a `USE`, a `REGISTER`,
  /// a `LAUNCH`, a `RETURN`.
  private mutating func planOther(_ keyword: Keyword, _ node: BoundNode) async {
    switch keyword.name {
    case "STAGE", "PARAM":
      // A stage is planned where the run order needs it
      // (docs/wrappfile/instructions.md § "STAGE"); a PARAM is its signature's.
      return
    case "USE": await planUse(node)
    case "IF": await planIf(node)
    case "FOR": await planFor(node)
    case "LAYER-HINT": await planLayerHint(node)
    case "RETURN": await planReturn(node)
    case "LAUNCH" where node.syntax.body == nil: planLaunch(node.syntax)
    case "LAUNCH": recordLaunchBlock(node)
    case _ where keyword.words[0] == "REGISTER": planRegister(node, keyword)
    default:
      let form = node.syntax.body == nil ? "" : "'s block"
      problems.append(
        Problem(
          check: "not-yet-supported",
          message: "\(keyword.name)\(form) is planned from \(keyword.milestone)",
          location: node.syntax.location))
    }
  }
}
