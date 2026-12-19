import Foundation

/// The interface follows the system language (or the per-app setting).
/// Keys are the Simplified Chinese strings; English lives in en.lproj.
func L(_ key: String) -> String { NSLocalizedString(key, comment: "") }
