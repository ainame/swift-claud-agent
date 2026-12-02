import Foundation

/// A string value from an open set: the CLI may send values this SDK does not
/// list yet, so unknown values are kept verbatim instead of failing to decode.
public protocol OpenStringValue: RawRepresentable, Hashable, Sendable, ExpressibleByStringLiteral,
    CustomStringConvertible where RawValue == String
{
    init(rawValue: String)
}

extension OpenStringValue {
    public init(stringLiteral value: String) {
        self.init(rawValue: value)
    }

    public var description: String { rawValue }
}

/// Status reported by a `rate_limit_event`.
public struct RateLimitStatus: OpenStringValue {
    public let rawValue: String
    public init(rawValue: String) { self.rawValue = rawValue }

    public static let allowed: RateLimitStatus = "allowed"
    public static let allowedWarning: RateLimitStatus = "allowed_warning"
    public static let rejected: RateLimitStatus = "rejected"
}

/// Rate limit window reported by a `rate_limit_event`.
public struct RateLimitType: OpenStringValue {
    public let rawValue: String
    public init(rawValue: String) { self.rawValue = rawValue }

    public static let fiveHour: RateLimitType = "five_hour"
    public static let sevenDay: RateLimitType = "seven_day"
    public static let sevenDayOpus: RateLimitType = "seven_day_opus"
    public static let sevenDaySonnet: RateLimitType = "seven_day_sonnet"
    public static let overage: RateLimitType = "overage"
}

/// Task status carried in a `task_updated` patch.
public struct TaskUpdatedStatus: OpenStringValue {
    public let rawValue: String
    public init(rawValue: String) { self.rawValue = rawValue }

    public static let pending: TaskUpdatedStatus = "pending"
    public static let running: TaskUpdatedStatus = "running"
    public static let paused: TaskUpdatedStatus = "paused"
    public static let completed: TaskUpdatedStatus = "completed"
    public static let failed: TaskUpdatedStatus = "failed"
    public static let killed: TaskUpdatedStatus = "killed"

    /// Whether the task has finished (see ``terminalTaskStatuses``).
    public var isTerminal: Bool { terminalTaskStatuses.contains(rawValue) }
}

/// Task statuses that mean a task has finished, across both lifecycle
/// vocabularies: `task_notification` reports `stopped` while `task_updated`
/// reports `killed`. Clear a task from active tracking when either message
/// carries one of these.
public let terminalTaskStatuses: Set<String> = ["completed", "failed", "stopped", "killed"]

extension TaskNotificationStatus {
    /// Whether the task has finished (always true for notification statuses).
    public var isTerminal: Bool { terminalTaskStatuses.contains(rawValue) }
}

/// Kind of a ``MessageOrigin``. Treat unrecognized kinds as "not human".
public struct MessageOriginKind: OpenStringValue {
    public let rawValue: String
    public init(rawValue: String) { self.rawValue = rawValue }

    public static let human: MessageOriginKind = "human"
    public static let channel: MessageOriginKind = "channel"
    public static let peer: MessageOriginKind = "peer"
    public static let taskNotification: MessageOriginKind = "task-notification"
    public static let coordinator: MessageOriginKind = "coordinator"
    public static let unclassified: MessageOriginKind = "unclassified"
    public static let observer: MessageOriginKind = "observer"
    public static let autoContinuation: MessageOriginKind = "auto-continuation"
    public static let observerActivity: MessageOriginKind = "observer-activity"
}

/// Subkind of a ``MessageOrigin`` whose kind is `task-notification`.
public struct TaskNotificationOriginSubkind: OpenStringValue {
    public let rawValue: String
    public init(rawValue: String) { self.rawValue = rawValue }

    public static let scheduledTrigger: TaskNotificationOriginSubkind = "scheduled-trigger"
    public static let peerSendMessage: TaskNotificationOriginSubkind = "peer-send-message"
}

/// Fast mode state reported in ``SystemInitData``.
public struct FastModeState: OpenStringValue {
    public let rawValue: String
    public init(rawValue: String) { self.rawValue = rawValue }

    public static let off: FastModeState = "off"
    public static let cooldown: FastModeState = "cooldown"
    public static let on: FastModeState = "on"
}

/// Why fast mode cannot serve right now, reported in ``SystemInitData``.
public struct FastModeDisabledReason: OpenStringValue {
    public let rawValue: String
    public init(rawValue: String) { self.rawValue = rawValue }

    public static let free: FastModeDisabledReason = "free"
    public static let preference: FastModeDisabledReason = "preference"
    public static let extraUsageDisabled: FastModeDisabledReason = "extra_usage_disabled"
    public static let networkError: FastModeDisabledReason = "network_error"
    public static let unknown: FastModeDisabledReason = "unknown"
    public static let notFirstParty: FastModeDisabledReason = "not_first_party"
    public static let disabledByEnv: FastModeDisabledReason = "disabled_by_env"
    public static let modelNotAllowed: FastModeDisabledReason = "model_not_allowed"
    public static let sdkOptInRequired: FastModeDisabledReason = "sdk_opt_in_required"
    public static let pending: FastModeDisabledReason = "pending"
}
