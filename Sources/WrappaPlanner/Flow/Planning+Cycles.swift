import WrappaSyntax

// A cycle through custom instructions met while planning.
extension Planning {
  /// Whether a use is inside its own expansion, directly or through others: true when it
  /// is, so it's not expanded again. A cycle through a code instruction, whose steps are
  /// known only once its handler answers, is reported here, at the use that closes it,
  /// naming the chain; one of blocks alone was reported at its `REGISTER`s already
  /// (docs/execution-model.md § "What may be computed when").
  mutating func reportCycle(through id: DeclID, useName: String, at location: SourceLocation)
    -> Bool
  {
    guard let start = expansion.expanding.firstIndex(of: id) else { return false }
    guard expansion.expanding[start...].contains(where: expansion.code.contains) else {
      return true
    }
    let offset = expansion.via.count - (expansion.expanding.count - start)
    let chain = Array(expansion.via.dropFirst(max(offset, 0))) + [useName]
    problems.append(
      Problem(
        check: "recursive-instruction",
        message: "the instruction \(useName) uses itself, through "
          + chain.joined(separator: " › ")
          + ": custom instructions are expanded where they're used, so never recursive, and a "
          + "code instruction's steps are part of it", location: location))
    return true
  }
}
