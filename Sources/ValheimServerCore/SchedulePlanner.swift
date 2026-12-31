import Foundation

public enum ScheduledAction: String, Equatable, Sendable, Codable {
    case backup
    case restart
    case update

    /// Restarts and SteamCMD updates take the dedicated server down. Backups copy files live.
    public var interruptsPlayers: Bool {
        switch self {
        case .backup: false
        case .restart, .update: true
        }
    }
}

public struct PendingJob: Equatable, Sendable, Codable {
    public var action: ScheduledAction
    public var deadline: Date
    public var firedWarnings: [Int]

    public init(action: ScheduledAction, deadline: Date, firedWarnings: [Int] = []) {
        self.action = action
        self.deadline = deadline
        self.firedWarnings = firedWarnings
    }
}

public struct ScheduleMemory: Equatable, Sendable, Codable {
    public var lastBackupAt: Date?
    public var lastRestartAt: Date?
    public var lastUpdateAt: Date?
    public var pending: PendingJob?

    public init(
        lastBackupAt: Date? = nil,
        lastRestartAt: Date? = nil,
        lastUpdateAt: Date? = nil,
        pending: PendingJob? = nil
    ) {
        self.lastBackupAt = lastBackupAt
        self.lastRestartAt = lastRestartAt
        self.lastUpdateAt = lastUpdateAt
        self.pending = pending
    }
}

public struct ScheduleWarning: Equatable, Sendable {
    public var action: ScheduledAction
    public var minutes: Int

    public init(action: ScheduledAction, minutes: Int) {
        self.action = action
        self.minutes = minutes
    }
}

public struct ScheduleDecision: Equatable, Sendable {
    public var memory: ScheduleMemory
    public var warnings: [ScheduleWarning]
    public var fire: ScheduledAction?
    public var nextDescription: String?

    public init(
        memory: ScheduleMemory,
        warnings: [ScheduleWarning] = [],
        fire: ScheduledAction? = nil,
        nextDescription: String? = nil
    ) {
        self.memory = memory
        self.warnings = warnings
        self.fire = fire
        self.nextDescription = nextDescription
    }
}

public enum SchedulePlanner {
    public static let updateCheckHours = 6
    public static let overdueGraceSeconds: TimeInterval = 90

    public static func decide(
        now: Date,
        operations: Operations,
        memory: ScheduleMemory,
        playerCount: Int,
        calendar: Calendar = Calendar(identifier: .gregorian)
    ) -> ScheduleDecision {
        var memory = memory
        // Anchor a new interval once, instead of moving its deadline every tick.
        if case .everyHours = operations.restart, memory.lastRestartAt == nil { memory.lastRestartAt = now }
        if operations.update == .whenAvailableIfEmpty || operations.update == .whenAvailableWithCountdown {
            if memory.lastUpdateAt == nil { memory.lastUpdateAt = now }
        }
        if memory.pending?.action == .restart && operations.restart == .off {
            memory.pending = nil
        }
        if memory.pending?.action == .update &&
            (operations.update == .manual || (operations.update == .whenAvailableIfEmpty && playerCount > 0)) {
            memory.pending = nil
        }
        let skipWarnings = operations.skipWarningsIfEmpty && playerCount == 0
        let maxWarnMinutes = operations.warningMinutes.max() ?? 1
        let window = TimeInterval(maxWarnMinutes) * 60

        if memory.pending == nil, let candidate = nextCandidate(
            now: now,
            operations: operations,
            memory: memory,
            playerCount: playerCount,
            calendar: calendar
        ) {
            let dueNow = candidate.deadline <= now
            let inWindow = candidate.deadline.timeIntervalSince(now) <= window + overdueGraceSeconds
            if !candidate.action.interruptsPlayers {
                if dueNow {
                    return ScheduleDecision(
                        memory: memory,
                        fire: candidate.action,
                        nextDescription: describe(action: candidate.action, deadline: now)
                    )
                }
            } else if inWindow {
                if dueNow, skipWarnings {
                    return ScheduleDecision(
                        memory: memory,
                        fire: candidate.action,
                        nextDescription: describe(action: candidate.action, deadline: now)
                    )
                }
                let deadline = dueNow
                    ? now.addingTimeInterval(window)
                    : candidate.deadline
                memory.pending = PendingJob(action: candidate.action, deadline: deadline)
            }
        }

        if var pending = memory.pending {
            if !pending.action.interruptsPlayers {
                let action = pending.action
                memory.pending = nil
                return ScheduleDecision(
                    memory: memory,
                    fire: action,
                    nextDescription: describe(action: action, deadline: now)
                )
            }
            let remaining = pending.deadline.timeIntervalSince(now)
            if remaining <= 0 {
                let action = pending.action
                memory.pending = nil
                return ScheduleDecision(
                    memory: memory,
                    fire: action,
                    nextDescription: describe(action: action, deadline: now)
                )
            }
            if !skipWarnings {
                for minutes in operations.warningMinutes.sorted(by: >) {
                    if remaining <= Double(minutes) * 60 + 1, !pending.firedWarnings.contains(minutes) {
                        pending.firedWarnings.append(minutes)
                    }
                }
            }
            let warnings = pending.firedWarnings
                .filter { minutes in
                    let alreadyAnnounced = memory.pending?.firedWarnings.contains(minutes) == true
                    return !alreadyAnnounced
                }
                .map { ScheduleWarning(action: pending.action, minutes: $0) }
            memory.pending = pending
            return ScheduleDecision(
                memory: memory,
                warnings: warnings,
                nextDescription: describe(action: pending.action, deadline: pending.deadline)
            )
        }

        let next = nextCandidate(
            now: now,
            operations: operations,
            memory: memory,
            playerCount: playerCount,
            calendar: calendar
        )
        return ScheduleDecision(
            memory: memory,
            nextDescription: next.map { describe(action: $0.action, deadline: $0.deadline) }
        )
    }

    public static func markFired(_ action: ScheduledAction, in memory: inout ScheduleMemory, at now: Date) {
        switch action {
        case .backup: memory.lastBackupAt = now
        case .restart: memory.lastRestartAt = now
        case .update: memory.lastUpdateAt = now
        }
        if memory.pending?.action == action {
            memory.pending = nil
        }
    }

    private struct Candidate {
        var action: ScheduledAction
        var deadline: Date
        var priority: Int
    }

    private static func nextCandidate(
        now: Date,
        operations: Operations,
        memory: ScheduleMemory,
        playerCount: Int,
        calendar: Calendar
    ) -> Candidate? {
        var candidates: [Candidate] = []

        let backupDue = (memory.lastBackupAt ?? .distantPast)
            .addingTimeInterval(TimeInterval(operations.backup.frequencyHours) * 3600)
        candidates.append(Candidate(action: .backup, deadline: backupDue, priority: 3))

        switch operations.restart {
        case .off:
            break
        case .daily(let hour, let minute):
            if let deadline = nextWallClock(
                hour: hour,
                minute: minute,
                lastFired: memory.lastRestartAt,
                now: now,
                calendar: calendar
            ) {
                candidates.append(Candidate(action: .restart, deadline: deadline, priority: 1))
            }
        case .everyHours(let hours):
            let due = (memory.lastRestartAt ?? now).addingTimeInterval(TimeInterval(hours) * 3600)
            candidates.append(Candidate(action: .restart, deadline: due, priority: 1))
        }

        switch operations.update {
        case .manual:
            break
        case .maintenanceWindow(let hour, let minute):
            if let deadline = nextWallClock(
                hour: hour,
                minute: minute,
                lastFired: memory.lastUpdateAt,
                now: now,
                calendar: calendar
            ) {
                candidates.append(Candidate(action: .update, deadline: deadline, priority: 2))
            }
        case .whenAvailableIfEmpty:
            if playerCount == 0 {
                let due = (memory.lastUpdateAt ?? now)
                    .addingTimeInterval(TimeInterval(updateCheckHours * 3600))
                candidates.append(Candidate(action: .update, deadline: due, priority: 2))
            }
        case .whenAvailableWithCountdown:
            let due = (memory.lastUpdateAt ?? now)
                .addingTimeInterval(TimeInterval(updateCheckHours * 3600))
            candidates.append(Candidate(action: .update, deadline: due, priority: 2))
        }

        return candidates
            .sorted { lhs, rhs in
                if lhs.deadline != rhs.deadline { return lhs.deadline < rhs.deadline }
                return lhs.priority < rhs.priority
            }
            .first
    }

    public static func nextWallClock(
        hour: Int,
        minute: Int,
        lastFired: Date?,
        now: Date,
        calendar: Calendar
    ) -> Date? {
        var parts = calendar.dateComponents([.year, .month, .day], from: now)
        parts.hour = hour
        parts.minute = minute
        parts.second = 0
        guard let today = calendar.date(from: parts) else { return nil }
        guard let tomorrow = calendar.date(byAdding: .day, value: 1, to: today) else { return nil }

        if let lastFired, lastFired >= today.addingTimeInterval(-overdueGraceSeconds) {
            return tomorrow
        }
        if now < today.addingTimeInterval(overdueGraceSeconds) {
            return today
        }
        return tomorrow
    }

    public static func describe(action: ScheduledAction, deadline: Date) -> String {
        let formatter = DateFormatter()
        formatter.dateStyle = .none
        formatter.timeStyle = .short
        return "Next \(action.rawValue) \(formatter.string(from: deadline))"
    }
}
