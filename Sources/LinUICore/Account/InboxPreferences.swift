import Foundation

/// Inbox behaviour settings stored in `UserDefaults`. They are preferences,
/// not account data, so they survive sign-out.
public enum InboxPreferences {
    /// `UserDefaults` key for marking a row read when it is opened.
    public static let autoMarkReadKey = "inbox.autoMarkReadOnOpen"
    public static let autoMarkReadDefault = true
}
