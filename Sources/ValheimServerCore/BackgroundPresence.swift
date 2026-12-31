import Foundation

public enum BackgroundPresence {
    /// The command center stays in the Dock and menu bar while the dedicated server is up,
    /// including when the background agent owns the process.
    public static func staysResident(runState: ServerRunState) -> Bool {
        runState != .stopped
    }

    public static func statusLabel(runState: ServerRunState, agentLoaded: Bool) -> String {
        switch runState {
        case .running where agentLoaded:
            return "Running in background"
        case .starting where agentLoaded:
            return "Starting in background"
        case .running:
            return "Running"
        case .starting:
            return "Starting"
        case .draining:
            return "Restarting"
        case .stopping:
            return "Stopping"
        case .updating:
            return "Updating"
        case .stopped:
            return "Stopped"
        }
    }
}
