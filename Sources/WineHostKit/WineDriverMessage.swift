import Foundation
import IOSurface
// The protocol's structs are this library's messages: a caller names them through it.
@_exported import WineHostProtocol

/// A message Wine's Mac driver sent the host, its payload the protocol header's own struct
/// (`app_embedded_protocol.h`, version 1).
///
/// Calls (`displaysGet`, `imeKey`, `windowGetFrame`, `cursorGet`) are answered with a
/// ``WineHostReply``; the rest are one-way. The driver's answers to the host's own
/// questions (`resize_size_reply`, `drag_done`) never come here: the connection keeps them
/// where a wait on the main thread can read them (``WineHostConnection/answer(to:within:)``).
///
/// Sources/WineHostKit/WineHostKit.docc/HostMode.md § "A program's windows in the app's own"
public enum WineDriverMessage: @unchecked Sendable {
  case windowCreate(wmh_window_create)
  case windowDestroy(wmh_window_ref)
  case windowFeatures(wmh_window_flags)
  case windowState(wmh_window_flags)
  case windowTitle(window: wmh_window_id, title: String)
  case windowOrder(wmh_window_order)
  case windowHide(wmh_window_ref)
  case windowFrame(wmh_window_frame)
  case windowParent(wmh_window_parent)
  case windowFocus(wmh_window_ref)
  case windowFrameReady(wmh_window_frame_ready)
  case focusRejected(wmh_window_ref)
  case windowMinMax(wmh_window_min_max)
  case viewCreate(wmh_view_ref)
  case viewDestroy(wmh_view_ref)
  case viewFrame(wmh_view_frame)
  case viewHidden(wmh_view_hidden)
  case viewFrameReady(wmh_view_frame_ready)
  case viewLayer(wmh_view_layer)
  /// The cursor; `name` a system cursor's, `image` an image cursor's picture.
  case cursorSet(wmh_cursor_set, name: String, image: IOSurfaceRef?)
  case cursorWarp(wmh_cursor_warp)
  case cursorClip(wmh_cursor_clip)
  /// A surface registered, the IOSurface its port named (nil if it couldn't be looked up).
  case surfaceAdd(wmh_surface_add, IOSurfaceRef?)
  case surfaceRemove(wmh_surface_ref)
  case windowGetFrame(wmh_window_get_frame)
  case cursorGet
  case displaysGet
  case imeKey(wmh_ime_key)
  case imeClear
  case imeRect(wmh_ime_rect)
  case quitReply(wmh_quit_reply)
  /// A kind this host doesn't know: ignored, or, as a call, answered unsupported.
  case unknown(kind: UInt32)

  /// Whether it's a call the host answers.
  public var isCall: Bool {
    switch self {
    case .windowGetFrame, .cursorGet, .displaysGet, .imeKey: true
    default: false
    }
  }

  /// The message `kind` with `payload` (`size` bytes as sent, zero past them), `port` its
  /// descriptor's right (consumed here); nil when it's shorter than its kind's struct,
  /// which the protocol drops. One case for each of the protocol's kinds.
  static func decode(  // swiftlint:disable:this cyclomatic_complexity
    kind: UInt32, payload: UnsafeRawBufferPointer, size: Int, port: mach_port_t
  ) -> WineDriverMessage? {
    defer { if port != mach_port_t(MACH_PORT_NULL) { wmh_port_release(port) } }
    func load<T: BitwiseCopyable>(_: T.Type) -> T? {
      size >= MemoryLayout<T>.size ? payload.loadUnaligned(as: T.self) : nil
    }
    func surface() -> IOSurfaceRef? {
      port == mach_port_t(MACH_PORT_NULL) ? nil : IOSurfaceLookupFromMachPort(port)
    }
    switch Int(kind) {
    case WMH_KIND_WINDOW_CREATE: return load(wmh_window_create.self).map { .windowCreate($0) }
    case WMH_KIND_WINDOW_DESTROY: return load(wmh_window_ref.self).map { .windowDestroy($0) }
    case WMH_KIND_WINDOW_FEATURES: return load(wmh_window_flags.self).map { .windowFeatures($0) }
    case WMH_KIND_WINDOW_STATE: return load(wmh_window_flags.self).map { .windowState($0) }
    case WMH_KIND_WINDOW_TITLE:
      return load(wmh_window_title.self).map {
        .windowTitle(window: $0.window, title: Self.text($0.title))
      }
    case WMH_KIND_WINDOW_ORDER: return load(wmh_window_order.self).map { .windowOrder($0) }
    case WMH_KIND_WINDOW_HIDE: return load(wmh_window_ref.self).map { .windowHide($0) }
    case WMH_KIND_WINDOW_FRAME: return load(wmh_window_frame.self).map { .windowFrame($0) }
    case WMH_KIND_WINDOW_PARENT: return load(wmh_window_parent.self).map { .windowParent($0) }
    case WMH_KIND_WINDOW_FOCUS: return load(wmh_window_ref.self).map { .windowFocus($0) }
    case WMH_KIND_WINDOW_FRAME_READY:
      return load(wmh_window_frame_ready.self).map { .windowFrameReady($0) }
    case WMH_KIND_FOCUS_REJECTED: return load(wmh_window_ref.self).map { .focusRejected($0) }
    case WMH_KIND_WINDOW_MIN_MAX: return load(wmh_window_min_max.self).map { .windowMinMax($0) }
    case WMH_KIND_VIEW_CREATE: return load(wmh_view_ref.self).map { .viewCreate($0) }
    case WMH_KIND_VIEW_DESTROY: return load(wmh_view_ref.self).map { .viewDestroy($0) }
    case WMH_KIND_VIEW_FRAME: return load(wmh_view_frame.self).map { .viewFrame($0) }
    case WMH_KIND_VIEW_HIDDEN: return load(wmh_view_hidden.self).map { .viewHidden($0) }
    case WMH_KIND_VIEW_FRAME_READY:
      return load(wmh_view_frame_ready.self).map { .viewFrameReady($0) }
    case WMH_KIND_VIEW_LAYER: return load(wmh_view_layer.self).map { .viewLayer($0) }
    case WMH_KIND_CURSOR_SET:
      return load(wmh_cursor_set.self).map {
        .cursorSet(
          $0, name: Self.text($0.name),
          image: $0.type == WMH_CURSOR_IMAGE ? surface() : nil)
      }
    case WMH_KIND_CURSOR_WARP: return load(wmh_cursor_warp.self).map { .cursorWarp($0) }
    case WMH_KIND_CURSOR_CLIP: return load(wmh_cursor_clip.self).map { .cursorClip($0) }
    case WMH_KIND_SURFACE_ADD:
      return load(wmh_surface_add.self).map { .surfaceAdd($0, surface()) }
    case WMH_KIND_SURFACE_REMOVE: return load(wmh_surface_ref.self).map { .surfaceRemove($0) }
    case WMH_KIND_WINDOW_GET_FRAME:
      return load(wmh_window_get_frame.self).map { .windowGetFrame($0) }
    case WMH_KIND_CURSOR_GET: return .cursorGet
    case WMH_KIND_DISPLAYS_GET: return .displaysGet
    case WMH_KIND_IME_KEY: return load(wmh_ime_key.self).map { .imeKey($0) }
    case WMH_KIND_IME_CLEAR: return .imeClear
    case WMH_KIND_IME_RECT: return load(wmh_ime_rect.self).map { .imeRect($0) }
    case WMH_KIND_QUIT_REPLY: return load(wmh_quit_reply.self).map { .quitReply($0) }
    default: return .unknown(kind: kind)
    }
  }

  /// The UTF-8 text of a fixed, NUL-terminated field.
  static func text<T>(_ field: T) -> String {
    withUnsafeBytes(of: field) { bytes in
      String(decoding: bytes.prefix { $0 != 0 }, as: UTF8.self)
    }
  }
}

/// A host's answer to a call, its reply struct; ``failed`` answers `WMH_STATUS_FAILED`.
/// A call the host has no answer for is answered `WMH_STATUS_UNSUPPORTED`, and the driver
/// uses its fallback.
public enum WineHostReply: @unchecked Sendable {
  case rect(wmh_reply_rect)
  case point(wmh_reply_point)
  case displays(wmh_reply_displays)
  case imeKey(wmh_reply_ime_key)
  case failed

  /// The status and the reply struct's bytes, as `WMH_KIND_REPLY` carries them.
  var payload: Data {
    func bytes<T>(_ status: UInt32, _ value: T) -> Data {
      var data = withUnsafeBytes(of: wmh_reply(status: status, reserved: 0)) { Data($0) }
      withUnsafeBytes(of: value) { data.append(contentsOf: $0) }
      return data
    }
    switch self {
    case .rect(let value): return bytes(UInt32(WMH_STATUS_OK), value)
    case .point(let value): return bytes(UInt32(WMH_STATUS_OK), value)
    case .displays(let value): return bytes(UInt32(WMH_STATUS_OK), value)
    case .imeKey(let value): return bytes(UInt32(WMH_STATUS_OK), value)
    case .failed:
      return withUnsafeBytes(of: wmh_reply(status: UInt32(WMH_STATUS_FAILED), reserved: 0)) {
        Data($0)
      }
    }
  }

  /// `WMH_STATUS_UNSUPPORTED`, with nothing after it.
  static let unsupported = withUnsafeBytes(
    of: wmh_reply(status: UInt32(WMH_STATUS_UNSUPPORTED), reserved: 0)
  ) { Data($0) }
}
