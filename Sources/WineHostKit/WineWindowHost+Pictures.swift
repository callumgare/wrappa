import AppKit
import IOSurface
import QuartzCore
import WineHostProtocol

// What a program draws: its windows' GDI surfaces, its OpenGL views' surfaces, and its
// Metal views' layer trees (Sources/WineHostKit/WineHostKit.docc/HostMode.md § "The host's windows", § "Metal views").
extension WineWindowHost {
  /// Handles a picture message; whether it was one.
  func handlePicture(_ message: WineDriverMessage, _ state: ConnectionState) -> Bool {
    switch message {
    case .surfaceAdd(let added, let surface):
      state.surfaces[added.surface] = Surface(
        surface: surface, width: added.width, height: added.height)
    case .surfaceRemove(let ref): state.surfaces.removeValue(forKey: ref.surface)
    case .windowFrameReady(let ready): windowFrame(ready, state)
    case .viewCreate(let ref): state.views[ref.view] = HostedLayer()
    case .viewDestroy(let ref): destroyView(ref.view, state)
    case .viewFrame(let frame): placeView(frame, state)
    case .viewHidden(let hidden): hideView(hidden.view, hidden.hidden != 0, state)
    case .viewFrameReady(let ready): viewFrame(ready, state)
    case .viewLayer(let layer): showLayerTree(layer, state)
    default: return false
    }
    return true
  }

  /// A window's picture: the surface at the rect's origin at its own size, over black. A
  /// frame whose size isn't its surface's is dropped and the surface given back.
  private func windowFrame(_ ready: wmh_window_frame_ready, _ state: ConnectionState) {
    let connection = state.connection
    guard let window = window(ready.window, of: connection),
      let surface = state.surfaces[ready.surface],
      surface.width == ready.width, surface.height == ready.height, let picture = surface.surface
    else {
      connection.releaseSurface(ready.surface)
      return
    }
    let hosted = window.hosted
    let old = hosted.shownSurface
    CATransaction.begin()
    CATransaction.setDisableActions(true)
    hosted.pictureLayer.frame = CGRect(
      x: ready.rect.x, y: ready.rect.y, width: Double(ready.width), height: Double(ready.height))
    hosted.pictureLayer.contents = picture
    hosted.shownSurface = ready.surface
    if old != 0, old != ready.surface { releaseOnceShown(old, state) }
    CATransaction.commit()
    drew(in: window)
  }

  /// The program drew in a window: the picture now is for its frame now.
  func drew(in window: WineProgramWindow) {
    window.lastDrawn = Date()
    if window.hosted.drawnSize != window.programFrame.size {
      window.hosted.drawnSize = window.programFrame.size
      window.hosted.layoutPicture()
    }
    considerCovering(window)
  }

  /// Gives a surface back once something newer has replaced it on screen and the
  /// compositor is done with it: after the transaction that replaced it commits,
  /// `IOSurfaceIsInUse` false (alone it isn't enough: a surface sent but not yet shown
  /// looks free), or after a second.
  func releaseOnceShown(_ id: wmh_surface_id, _ state: ConnectionState) {
    let held = HeldSurface(
      id: id, surface: state.surfaces[id]?.surface, connection: state.connection)
    CATransaction.setCompletionBlock {
      held.release(deadline: Date().addingTimeInterval(1))
    }
  }

  // MARK: Views

  private func placeView(_ placed: wmh_view_frame, _ state: ConnectionState) {
    guard let view = state.views[placed.view] else { return }
    let before = state.viewWindows[placed.view]
    if before != placed.window {
      if let before, let old = window(before, of: state.connection) {
        old.hosted.views.removeValue(forKey: placed.view)
        old.hosted.viewOrder.removeAll { $0 == placed.view }
      }
      view.container.removeFromSuperlayer()
      state.viewWindows[placed.view] = placed.window == 0 ? nil : placed.window
      if let window = window(placed.window, of: state.connection) {
        window.hosted.views[placed.view] = view
        window.hosted.viewOrder.append(placed.view)
        window.hosted.canvas.addSublayer(view.container)
      }
    }
    CATransaction.begin()
    CATransaction.setDisableActions(true)
    view.frame = CGRect(
      x: placed.frame.x, y: placed.frame.y, width: placed.frame.width, height: placed.frame.height)
    view.container.frame = view.frame
    view.contents.frame = view.container.bounds
    view.layerTree?.bounds = view.container.bounds
    view.container.isHidden = view.hidden || placed.window == 0
    CATransaction.commit()
    windowOfView(placed.view, state)?.hosted.coverPicture()
  }

  private func hideView(_ id: UInt32, _ hidden: Bool, _ state: ConnectionState) {
    guard let view = state.views[id] else { return }
    if hidden, !view.hidden { view.hiddenAt = Date() }
    view.hidden = hidden
    CATransaction.begin()
    CATransaction.setDisableActions(true)
    view.container.isHidden = hidden || state.viewWindows[id] == nil
    CATransaction.commit()
    let window = windowOfView(id, state)
    window?.hosted.coverPicture()
    if hidden {
      DispatchQueue.main.asyncAfter(deadline: .now() + 0.26) { [weak window] in
        window?.hosted.coverPicture()
      }
    }
  }

  /// A view's picture: scaled to its frame, flipped when drawn bottom-up, as OpenGL draws.
  private func viewFrame(_ ready: wmh_view_frame_ready, _ state: ConnectionState) {
    guard let view = state.views[ready.view], let surface = state.surfaces[ready.surface],
      surface.width == ready.width, surface.height == ready.height, let picture = surface.surface
    else {
      state.connection.releaseSurface(ready.surface)
      return
    }
    let old = view.shownSurface
    CATransaction.begin()
    CATransaction.setDisableActions(true)
    view.contents.contents = picture
    let flipped = ready.flags & WMH_SURFACE_BOTTOM_UP != 0
    view.contents.setAffineTransform(flipped ? CGAffineTransform(scaleX: 1, y: -1) : .identity)
    view.contents.frame = view.container.bounds
    view.shownSurface = ready.surface
    if old != 0, old != ready.surface { releaseOnceShown(old, state) }
    CATransaction.commit()
    windowOfView(ready.view, state).map(drew)
  }

  /// A Metal view's picture: the layer tree of the Core Animation context the program's
  /// process exports, shown with a `CALayerHost` as the view's one sublayer, its origin
  /// its top left and its bounds the view's size; context 0 ends it.
  ///
  /// Sources/WineHostKit/WineHostKit.docc/HostMode.md § "Metal views"
  private func showLayerTree(_ given: wmh_view_layer, _ state: ConnectionState) {
    guard let view = state.views[given.view] else { return }
    CATransaction.begin()
    CATransaction.setDisableActions(true)
    view.layerTree?.removeFromSuperlayer()
    view.layerTree = nil
    if given.context != 0, let tree = Self.layerHost(context: given.context) {
      tree.anchorPoint = .zero
      tree.isGeometryFlipped = true
      tree.bounds = view.container.bounds
      tree.contentsScale = given.contents_scale
      view.contents.isHidden = true
      view.container.addSublayer(tree)
      view.layerTree = tree
    } else {
      view.contents.isHidden = false
    }
    CATransaction.commit()
    windowOfView(given.view, state).map(drew)
  }

  /// A `CALayerHost` for a context, where Core Animation has the class.
  static func layerHost(context: UInt32) -> CALayer? {
    guard let type = NSClassFromString("CALayerHost") as? CALayer.Type else { return nil }
    let layer = type.init()
    layer.setValue(NSNumber(value: context), forKey: "contextId")
    return layer
  }

  /// Whether this Mac can show another process's layer tree.
  public static var canShowLayerTrees: Bool { NSClassFromString("CALayerHost") != nil }

  private func destroyView(_ id: UInt32, _ state: ConnectionState) {
    guard let view = state.views.removeValue(forKey: id) else { return }
    let window = windowOfView(id, state)
    window?.hosted.views.removeValue(forKey: id)
    window?.hosted.viewOrder.removeAll { $0 == id }
    state.viewWindows.removeValue(forKey: id)
    view.layerTree?.removeFromSuperlayer()
    view.container.removeFromSuperlayer()
    if view.shownSurface != 0 { state.connection.releaseSurface(view.shownSurface) }
    window?.hosted.coverPicture()
  }

  private func windowOfView(_ id: UInt32, _ state: ConnectionState) -> WineProgramWindow? {
    state.viewWindows[id].flatMap { window($0, of: state.connection) }
  }

  /// A window going: its views' layer trees end, and what it showed is given back.
  func dropPictures(of window: WineProgramWindow, _ state: ConnectionState) {
    for (id, windowID) in state.viewWindows where windowID == window.windowID {
      state.viewWindows.removeValue(forKey: id)
      state.views[id]?.layerTree?.removeFromSuperlayer()
      state.views[id]?.layerTree = nil
      state.views[id]?.container.removeFromSuperlayer()
    }
    if window.hosted.shownSurface != 0 {
      state.connection.releaseSurface(window.hosted.shownSurface)
      window.hosted.shownSurface = 0
    }
  }
}

/// A surface the host holds until the compositor is done with it.
private struct HeldSurface: @unchecked Sendable {
  let id: wmh_surface_id
  let surface: IOSurfaceRef?
  let connection: WineHostConnection

  func release(deadline: Date) {
    if let surface, IOSurfaceIsInUse(surface), Date() < deadline {
      DispatchQueue.main.asyncAfter(deadline: .now() + 0.004) { release(deadline: deadline) }
      return
    }
    connection.releaseSurface(id)
  }
}
