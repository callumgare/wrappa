import AppKit
import Testing

@testable import WineHostKit

/// docs/internals/wine.md § "The windows" - a bottom-up picture is flipped about its centre,
/// so it's shown in its container, the right way up.
@MainActor @Suite struct HostedLayerTests {
  /// A picture whose top half is red and bottom half blue, 4 by 4.
  static func halves() throws -> CGImage {
    let context = try #require(
      CGContext(
        data: nil, width: 4, height: 4, bitsPerComponent: 8, bytesPerRow: 16,
        space: CGColorSpaceCreateDeviceRGB(),
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
    // A bitmap context's origin is its bottom left.
    context.setFillColor(red: 0, green: 0, blue: 1, alpha: 1)
    context.fill(CGRect(x: 0, y: 0, width: 4, height: 2))
    context.setFillColor(red: 1, green: 0, blue: 0, alpha: 1)
    context.fill(CGRect(x: 0, y: 2, width: 4, height: 2))
    return try #require(context.makeImage())
  }

  /// The colour at a point of the container drawn into a 40 by 40 context, its origin the
  /// top left, as a window's canvas is.
  static func colour(of layer: HostedLayer, atTop top: Bool) throws -> (red: UInt8, blue: UInt8) {
    var pixels = [UInt8](repeating: 0, count: 40 * 40 * 4)
    try pixels.withUnsafeMutableBytes { bytes in
      let context = try #require(
        CGContext(
          data: bytes.baseAddress, width: 40, height: 40, bitsPerComponent: 8, bytesPerRow: 160,
          space: CGColorSpaceCreateDeviceRGB(),
          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
      context.translateBy(x: 0, y: 40)
      context.scaleBy(x: 1, y: -1)
      layer.container.render(in: context)
    }
    // Memory's first row is the top of the picture drawn.
    let row = top ? 5 : 35
    let index = (row * 40 + 20) * 4
    return (pixels[index], pixels[index + 2])
  }

  static func layer(showing image: CGImage, flipped: Bool) -> HostedLayer {
    let layer = HostedLayer()
    layer.container.isHidden = false
    layer.container.isGeometryFlipped = true
    layer.container.frame = CGRect(x: 0, y: 0, width: 40, height: 40)
    layer.contents.contents = image
    layer.fill(flipped: flipped)
    return layer
  }

  @Test func aTopDownPictureFillsItsContainerAsItIs() throws {
    let layer = Self.layer(showing: try Self.halves(), flipped: false)
    let top = try Self.colour(of: layer, atTop: true)
    let bottom = try Self.colour(of: layer, atTop: false)
    #expect(top.red > 200 || top.blue > 200, "nothing drawn at the top")
    #expect(bottom.red > 200 || bottom.blue > 200, "nothing drawn at the bottom")
    #expect((top.red > 200) != (bottom.red > 200), "both halves the same colour")
  }

  @Test func aBottomUpPictureIsShownFlippedInsideItsContainer() throws {
    let image = try Self.halves()
    let plain = Self.layer(showing: image, flipped: false)
    let flipped = Self.layer(showing: image, flipped: true)
    let plainTop = try Self.colour(of: plain, atTop: true)
    let top = try Self.colour(of: flipped, atTop: true)
    let bottom = try Self.colour(of: flipped, atTop: false)
    #expect(top.red > 200 || top.blue > 200, "the flipped picture left the top empty")
    #expect(bottom.red > 200 || bottom.blue > 200, "the flipped picture left the bottom empty")
    #expect((top.red > 200) != (plainTop.red > 200), "the picture wasn't flipped")
    #expect(flipped.contents.frame.integral == flipped.container.bounds)
  }
}
