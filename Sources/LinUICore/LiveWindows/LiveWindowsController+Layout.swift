#if canImport(CoreGraphics)
    import CoreGraphics
#endif
import Foundation

/// Panel width, tile split, zoom and pan, hidden and collapsed tiles, and
/// overlays. Everything but the pan is saved (`LiveWindowsSettings.layout`).
public extension LiveWindowsController {
    /// Applies a layout change, and saves it unless `save` is false (while a
    /// splitter is dragged; the drag's end saves).
    func changeLayout(save: Bool = true, _ change: (inout LiveWindowsLayout) -> Void) {
        var next = layout
        change(&next)
        if next != layout {
            layout = next
        }
        if save {
            settings.layout = layout
        }
    }

    /// Saves the layout as it is (the end of a splitter drag).
    func saveLayout() {
        settings.layout = layout
    }

    func setPanelWidth(_ width: Double, save: Bool = true) {
        changeLayout(save: save) { $0.panelWidth = LiveWindowsLayout.clampedPanelWidth(width) }
    }

    /// Relative heights of the expanded tiles, by app id.
    func setTileWeights(_ weights: [String: Double], save: Bool = true) {
        changeLayout(save: save) { layout in
            for (id, weight) in weights where weight.isFinite && weight > 0 {
                layout.tileWeights[id] = weight
            }
        }
    }

    // MARK: Visibility

    /// Hides an app from the panel (and closes its overlay), or shows it
    /// again. A hidden app isn't captured.
    func setHidden(_ hidden: Bool, tileID: String) {
        changeLayout { layout in
            if hidden {
                layout.hidden.insert(tileID)
            } else {
                layout.hidden.remove(tileID)
            }
        }
        if hidden {
            if interactingTileID == tileID {
                endInteraction(tileID: tileID)
            }
            overlaysVisible.remove(tileID)
        }
        update()
    }

    func isHidden(_ tileID: String) -> Bool {
        layout.hidden.contains(tileID)
    }

    /// Shows only the tile's header. A collapsed tile isn't captured.
    func setCollapsed(_ collapsed: Bool, tileID: String) {
        changeLayout { layout in
            if collapsed {
                layout.collapsed.insert(tileID)
            } else {
                layout.collapsed.remove(tileID)
            }
        }
        if collapsed, interactingTileID == tileID, !layout.poppedOut.contains(tileID) {
            endInteraction(tileID: tileID)
        }
        update()
    }

    // MARK: Overlays

    /// Moves the app's picture into its own floating overlay.
    func popOut(tileID: String) {
        if interactingTileID == tileID {
            endInteraction(tileID: tileID)
        }
        changeLayout { layout in
            layout.poppedOut.insert(tileID)
            layout.hidden.remove(tileID)
        }
        update()
    }

    /// Puts the picture back into the panel; the overlay closes.
    func snapBack(tileID: String) {
        if interactingTileID == tileID {
            endInteraction(tileID: tileID)
        }
        changeLayout { $0.poppedOut.remove(tileID) }
        overlaysVisible.remove(tileID)
        update()
    }

    func isPoppedOut(_ tileID: String) -> Bool {
        layout.poppedOut.contains(tileID)
    }

    /// The apps whose overlay should be open: popped out, not hidden, with
    /// the switch on and Screen Recording allowed.
    var overlayTileIDs: [String] {
        guard isArmed, permission == .granted else {
            return []
        }
        return watchedApps.map(\.id).filter { layout.poppedOut.contains($0) && !layout.hidden.contains($0) }
    }

    func setOverlayOpacity(_ opacity: Double, tileID: String, save: Bool = true) {
        changeLayout(save: save) { $0.overlayOpacity[tileID] = LiveWindowsLayout.clampedOpacity(opacity) }
    }

    /// The overlay appeared, or was covered, moved to another Space or
    /// closed. A popped-out picture captures only while it is visible.
    func setOverlayVisible(_ visible: Bool, tileID: String) {
        let wasVisible = overlaysVisible.contains(tileID)
        guard visible != wasVisible, !visible || layout.poppedOut.contains(tileID) else {
            return
        }
        if visible {
            overlaysVisible.insert(tileID)
        } else {
            overlaysVisible.remove(tileID)
        }
        update()
    }

    // MARK: Zoom and pan

    /// The tile's picture geometry from its last reported size, window and
    /// zoom. Nil until the tile has a window.
    func geometry(for tileID: String, imageSize: CGSize? = nil) -> LiveStreamGeometry? {
        guard let window = tiles.first(where: { $0.id == tileID })?.window else {
            return nil
        }
        let box = tileBoxes[tileID] ?? .fallback
        return LiveStreamGeometry(
            viewSize: CGSize(width: box.width, height: box.height),
            windowSize: CGSize(width: window.width, height: window.height),
            imageSize: imageSize,
            zoom: layout.zoom(for: tileID),
            pan: pans[tileID] ?? .zero
        )
    }

    /// Sets the zoom, keeping the window point under `anchor` (the view's
    /// center when nil) in place. The stream's resolution follows.
    func setZoom(_ zoom: LiveZoom, tileID: String, anchor: CGPoint? = nil) {
        let next = geometry(for: tileID)?.zoomed(to: zoom, anchor: anchor)
        applyZoom(next?.zoom ?? zoom, pan: next?.pan ?? .zero, tileID: tileID)
    }

    /// Zooms by a factor of the current scale: a pinch, + or −.
    func zoom(by factor: Double, tileID: String, anchor: CGPoint? = nil) {
        guard let next = geometry(for: tileID)?.zoomed(by: factor, anchor: anchor) else {
            return
        }
        applyZoom(next.zoom, pan: next.pan, tileID: tileID)
    }

    func zoomIn(tileID: String) {
        zoom(by: LiveZoom.step, tileID: tileID)
    }

    func zoomOut(tileID: String) {
        zoom(by: 1 / LiveZoom.step, tileID: tileID)
    }

    /// Scrolls a zoomed picture by view points. Nothing while it fits.
    func pan(tileID: String, byX deltaX: Double, y deltaY: Double) {
        guard let next = geometry(for: tileID)?.panned(byX: deltaX, y: deltaY) else {
            return
        }
        if pans[tileID] != next.pan {
            pans[tileID] = next.pan
        }
    }

    private func applyZoom(_ zoom: LiveZoom, pan: CGPoint, tileID: String) {
        let changed = layout.zoom(for: tileID) != zoom
        changeLayout { $0.zooms[tileID] = zoom == .fit ? nil : zoom }
        pans[tileID] = pan == .zero ? nil : pan
        if changed, streams[tileID] != nil {
            update()
        }
    }
}
