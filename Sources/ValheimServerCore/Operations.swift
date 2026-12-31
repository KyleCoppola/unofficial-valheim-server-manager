import Foundation

public struct Operations: Equatable, Sendable, Codable {
    public var restart: RestartSchedule
    public var update: UpdateSchedule
    public var backup: BackupSchedule
    public var ramBudgetMegabytes: Int
    public var warningMinutes: [Int]
    public var skipWarningsIfEmpty: Bool
    public var idleCPUThrottlingEnabled: Bool

    public init(
        restart: RestartSchedule = .daily(hour: 4, minute: 0),
        update: UpdateSchedule = .manual,
        backup: BackupSchedule = BackupSchedule(),
        ramBudgetMegabytes: Int = 4096,
        warningMinutes: [Int] = [15, 5, 1],
        skipWarningsIfEmpty: Bool = true,
        idleCPUThrottlingEnabled: Bool = true
    ) {
        self.restart = restart
        self.update = update
        self.backup = backup
        self.ramBudgetMegabytes = ramBudgetMegabytes
        self.warningMinutes = warningMinutes
        self.skipWarningsIfEmpty = skipWarningsIfEmpty
        self.idleCPUThrottlingEnabled = idleCPUThrottlingEnabled
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            restart: try c.decodeIfPresent(RestartSchedule.self, forKey: .restart) ?? .daily(hour: 4, minute: 0),
            update: try c.decodeIfPresent(UpdateSchedule.self, forKey: .update) ?? .manual,
            backup: try c.decodeIfPresent(BackupSchedule.self, forKey: .backup) ?? BackupSchedule(),
            ramBudgetMegabytes: try c.decodeIfPresent(Int.self, forKey: .ramBudgetMegabytes) ?? 4096,
            warningMinutes: try c.decodeIfPresent([Int].self, forKey: .warningMinutes) ?? [15, 5, 1],
            skipWarningsIfEmpty: try c.decodeIfPresent(Bool.self, forKey: .skipWarningsIfEmpty) ?? true,
            idleCPUThrottlingEnabled: try c.decodeIfPresent(Bool.self, forKey: .idleCPUThrottlingEnabled) ?? true
        )
    }

    func validate() throws {
        if ramBudgetMegabytes < 2048 {
            throw OperationsError.ramBudgetTooLow
        }
        switch restart {
        case .everyHours(let hours) where hours <= 0: throw OperationsError.invalidSchedule
        case .daily(let h, let m) where !(0...23).contains(h) || !(0...59).contains(m): throw OperationsError.invalidSchedule
        default: break
        }
        if case .maintenanceWindow(let h, let m) = update, !(0...23).contains(h) || !(0...59).contains(m) {
            throw OperationsError.invalidSchedule
        }
        guard warningMinutes.allSatisfy({ $0 > 0 }) else {
            throw OperationsError.invalidWarningLadder
        }
        try backup.validate()
    }
}

public enum RestartSchedule: Equatable, Hashable, Sendable, Codable {
    case off
    case daily(hour: Int, minute: Int)
    case everyHours(Int)
}

public enum UpdateSchedule: Equatable, Hashable, Sendable, Codable {
    case manual
    case maintenanceWindow(hour: Int, minute: Int)
    case whenAvailableIfEmpty
    case whenAvailableWithCountdown
}

public struct BackupSchedule: Equatable, Sendable, Codable {
    public var frequencyHours: Int
    public var keepUniqueCount: Int

    public init(frequencyHours: Int = 6, keepUniqueCount: Int = 14) {
        self.frequencyHours = frequencyHours
        self.keepUniqueCount = keepUniqueCount
    }

    func validate() throws {
        guard frequencyHours >= 1 else { throw OperationsError.invalidBackupFrequency }
        guard keepUniqueCount >= 1 else { throw OperationsError.invalidBackupRetention }
    }
}

public enum OperationsError: Error, Equatable, Sendable, LocalizedError {
    case ramBudgetTooLow
    case invalidSchedule
    case invalidWarningLadder
    case invalidBackupFrequency
    case invalidBackupRetention

    public var errorDescription: String? {
        switch self {
        case .invalidBackupRetention: "Keep at least one active snapshot per world."
        case .invalidBackupFrequency: "Choose a backup interval of at least one hour."
        case .ramBudgetTooLow: "Set the memory budget to at least 2048 MB."
        case .invalidSchedule: "Check the maintenance time and restart interval."
        case .invalidWarningLadder: "Warning intervals must be positive numbers of minutes."
        }
    }
}

public struct WarningLadder: Equatable, Sendable {
    public var minutes: [Int]

    public init(minutes: [Int]) {
        self.minutes = minutes.sorted(by: >)
    }

    public func remainingSteps(until deadline: Date, now: Date = Date()) -> [Int] {
        let remaining = deadline.timeIntervalSince(now) / 60
        return minutes.filter { Double($0) <= remaining + 0.05 }
    }
}
