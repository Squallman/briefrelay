import Foundation
import os

/// Shared logging configuration.
///
/// Rule (AGENTS.md §3): interpolated values are `.private` unless clearly non-sensitive.
/// Never log message content, stream names, addresses, tokens or keys.
public enum BriefRelayLog {
    public static let subsystem = Bundle.main.bundleIdentifier ?? "BriefRelay"

    public static func logger(category: String) -> Logger {
        Logger(subsystem: subsystem, category: category)
    }
}
