import Foundation
import Darwin
import ValheimServerCore

func cpu(_ pid: Int32, binary: URL) throws -> Double {
    let p = Process(); let pipe = Pipe()
    p.executableURL = binary; p.arguments = ["stat", String(pid)]; p.standardOutput = pipe
    try p.run(); let bytes = pipe.fileHandleForReading.readDataToEndOfFile(); p.waitUntilExit()
    return Double(String(decoding: bytes, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines))!
}
let binary = URL(fileURLWithPath: CommandLine.arguments[1])
let helper = URL(fileURLWithPath: CommandLine.arguments[2])
let child = Process(); child.executableURL = binary; try child.run()
defer { if child.isRunning { kill(child.processIdentifier, SIGCONT); child.terminate(); child.waitUntilExit() } }
let limiter = IdleCPUThrottler()
limiter.observe("Opened Steam server")
limiter.observe("ZDOMan.LoadChunks done [2ms]")
limiter.update(pid: child.processIdentifier, binary: binary, enabled: true, allow: true, helperBinary: helper)
Thread.sleep(forTimeInterval: 15.1)
limiter.update(pid: child.processIdentifier, binary: binary, enabled: true, allow: true, helperBinary: helper)
precondition(limiter.status.contains("cap active"), limiter.status)
Thread.sleep(forTimeInterval: 0.5)
let before = try cpu(child.processIdentifier, binary: binary)
Thread.sleep(forTimeInterval: 1)
limiter.update(pid: child.processIdentifier, binary: binary, enabled: true, allow: true, helperBinary: helper)
let after = try cpu(child.processIdentifier, binary: binary)
print("Capped disposable fixture CPU seconds over 1 second:", after-before)
precondition(after-before < 0.12 && after-before > 0.005, "cap did not hold")
limiter.update(pid: child.processIdentifier, binary: binary, enabled: false, allow: true, helperBinary: helper)
precondition(limiter.status.contains("Disabled"))
let fullBefore = try cpu(child.processIdentifier, binary: binary)
Thread.sleep(forTimeInterval: 0.3)
let fullAfter = try cpu(child.processIdentifier, binary: binary)
precondition(fullAfter-fullBefore > 0.1, "disabling must resume without restart")
limiter.update(pid: child.processIdentifier, binary: binary, enabled: true, allow: true, helperBinary: helper)
precondition(limiter.status.contains("cap active"))
limiter.observe("PlayFab listen socket child connected to remote player fixture")
let awakeBefore = try cpu(child.processIdentifier, binary: binary)
Thread.sleep(forTimeInterval: 0.3)
let awakeAfter = try cpu(child.processIdentifier, binary: binary)
precondition(awakeAfter-awakeBefore > 0.1, "connection must resume promptly")
limiter.reset()
print("Passed actual helper cap, disable, re-enable, and connection wake against disposable process.")
