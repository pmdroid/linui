#if canImport(CoreGraphics)
    import CoreGraphics
#endif
import Foundation

public enum LiveMouseButton: Hashable, Sendable {
    case left
    case right
    /// Middle and further buttons, by AppKit's button number (2 and up).
    case other(Int)
}

/// A scroll in the live picture, already in the source window's points.
public struct LiveScroll: Hashable, Sendable {
    public var deltaX: Double
    public var deltaY: Double
    /// Trackpad or Magic Mouse (pixel deltas) rather than wheel lines.
    public var isPrecise: Bool
    /// AppKit's `NSEvent.Phase` and momentum phase raw values, 0 when none.
    public var phase: UInt
    public var momentumPhase: UInt

    public init(deltaX: Double, deltaY: Double, isPrecise: Bool, phase: UInt = 0, momentumPhase: UInt = 0) {
        self.deltaX = deltaX
        self.deltaY = deltaY
        self.isPrecise = isPrecise
        self.phase = phase
        self.momentumPhase = momentumPhase
    }
}

/// A key as the stream view received it. The virtual key code is sent on
/// unchanged, so the source app's keyboard layout and input method (IME,
/// dead keys) turn it into text, not LinUI.
public struct LiveKey: Hashable, Sendable {
    public var keyCode: UInt16
    /// What AppKit typed for it, sent along as the event's Unicode string.
    /// Empty for dead keys and while composing.
    public var characters: String
    public var isRepeat: Bool

    public init(keyCode: UInt16, characters: String = "", isRepeat: Bool = false) {
        self.keyCode = keyCode
        self.characters = characters
        self.isRepeat = isRepeat
    }

    /// Esc: releases interaction instead of being sent (⇧Esc sends it).
    public static let escapeKeyCode: UInt16 = 53
}

/// One input event for a live window.
public struct LiveInputEvent: Equatable, Sendable {
    public enum Kind: Hashable, Sendable {
        case mouseDown(LiveMouseButton)
        case mouseUp(LiveMouseButton)
        case mouseDragged(LiveMouseButton)
        case mouseMoved
        case scroll(LiveScroll)
        case keyDown(LiveKey)
        case keyUp(LiveKey)
        /// A modifier key went down or up; `flags` has the new state.
        case flagsChanged(keyCode: UInt16)
    }

    public var kind: Kind
    /// In the source window's points from its top-left corner. Nil for keys.
    public var windowPoint: CGPoint?
    public var isClamped = false
    public var clickCount: Int
    /// Modifier flags, with the bit layout `NSEvent.ModifierFlags` and
    /// `CGEventFlags` share (shift 1 << 17, control 1 << 18, …).
    public var flags: UInt64

    public init(kind: Kind, windowPoint: CGPoint? = nil, clickCount: Int = 0, flags: UInt64 = 0) {
        self.kind = kind
        self.windowPoint = windowPoint
        self.clickCount = clickCount
        self.flags = flags
    }

    public var isMouse: Bool {
        switch kind {
        case .mouseDown, .mouseUp, .mouseDragged, .mouseMoved, .scroll:
            true
        case .keyDown, .keyUp, .flagsChanged:
            false
        }
    }
}

/// How events reach the source window.
public enum LiveInputDelivery: String, Hashable, Sendable, Codable, CaseIterable {
    /// Keyboard events go to the target process and pointer events go through the window server.
    case background
    /// Fallback for apps that ignore events while in the background: the
    /// window is raised and its app activated, the event posted, and LinUI
    /// immediately requests focus back.
    case raiseWindow
}

/// The window an event goes to.
public struct LiveInputTarget: Equatable, Sendable {
    public var pid: Int32
    public var windowID: UInt32
    /// Global top-left corner (CoreGraphics space) and size as last listed.
    /// The backend looks the window up again before posting, in case it moved.
    public var frame: CGRect
    public var delivery: LiveInputDelivery

    public init(pid: Int32, windowID: UInt32, frame: CGRect, delivery: LiveInputDelivery) {
        self.pid = pid
        self.windowID = windowID
        self.frame = frame
        self.delivery = delivery
    }
}

/// Sends clicks, scrolls and keys to other apps' windows. The macOS app
/// implements it with `CGEvent` and the Accessibility API; tests use a fake.
/// `LiveWindowsController` calls none of it while the switch is off, and
/// asks for Accessibility only when the user first interacts with a picture.
@MainActor
public protocol LiveInputBackend: AnyObject {
    /// Whether LinUI may post events (Accessibility). Never prompts.
    func accessibilityTrusted() -> Bool
    /// Asks macOS for Accessibility. macOS shows its prompt only the first
    /// time; it usually returns false until the user turns LinUI on in
    /// System Settings.
    func requestAccessibility() -> Bool
    /// Delivers the event. `windowPoint` is in the target window's points.
    func post(_ event: LiveInputEvent, to target: LiveInputTarget)
    func postPointer(_ event: LiveInputEvent, to target: LiveInputTarget, context: LiveInputTrace.Context)
    func diagnosticState() -> String
    /// Interaction with the target ended.
    func endDelivery(to target: LiveInputTarget)
}

public extension LiveInputBackend {
    func postPointer(_ event: LiveInputEvent, to target: LiveInputTarget, context _: LiveInputTrace.Context) {
        post(event, to: target)
    }

    func diagnosticState() -> String {
        "unavailable"
    }
}

/// What happens to a click on a picture that isn't being interacted with.
public enum LiveInteractionStart: Equatable, Sendable {
    /// Interacting: the click and what follows go to the window.
    case interacting
    /// LinUI explains Accessibility first (`accessibilityPromptTileID`).
    case needsPermission
    /// No Accessibility, or nothing to interact with: the app was brought
    /// to the front, as in the view-only panel.
    case viewOnly
}
