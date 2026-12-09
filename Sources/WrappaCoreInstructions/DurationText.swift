/// A duration as text, in Docker's format, which is Go's: numbers, decimals allowed, each
/// followed by a unit, `ns`, `us` (or `µs`), `ms`, `s`, `m` or `h` (`30s`, `1h30m`)
/// (docs/wrappfile/types.md § "Text with a meaning").
package enum DurationText {
  /// The duration in seconds; nil for text that isn't one.
  package static func seconds(_ text: String) -> Double? {
    let units: [(String, Double)] = [
      ("ns", 1e-9), ("us", 1e-6), ("µs", 1e-6), ("ms", 1e-3), ("s", 1), ("m", 60), ("h", 3600),
    ]
    var rest = Substring(text)
    guard !rest.isEmpty else { return nil }
    var total = 0.0
    while !rest.isEmpty {
      let number = rest.prefix { $0.isASCII && ($0.isNumber || $0 == ".") }
      guard !number.isEmpty, number != ".", number.filter({ $0 == "." }).count <= 1,
        let value = Double(number.hasPrefix(".") ? "0" + number : String(number))
      else { return nil }
      rest = rest.dropFirst(number.count)
      // The longest unit first, so `ms` isn't read as `m`.
      guard
        let (unit, scale) = units.sorted(by: { $0.0.count > $1.0.count })
          .first(where: { rest.hasPrefix($0.0) })
      else { return nil }
      rest = rest.dropFirst(unit.count)
      total += value * scale
    }
    return total
  }
}
