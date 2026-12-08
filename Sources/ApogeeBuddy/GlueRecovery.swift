import AppKit
import os

/// Works around ApogeeGlue forgetting the Duet 3's headphone level when the Mac wakes: it then reports 0 dB /
/// unmuted while the hardware is unchanged (Apogee Control 2 shows the same wrong value; only restarting Glue
/// makes it read the hardware again). After every wake the service is restarted, which needs a one-time sudoers
/// rule for exactly that command (`scripts/install-glue-reset.sh`). Without the rule nothing is changed.
@MainActor
final class GlueRecovery: ObservableObject {
    nonisolated static let command = ["/bin/launchctl", "kickstart", "-k", "system/com.apogeedigital.apogeeglue"]

    /// Whether the sudoers rule is in place; nil until the first check finishes.
    @Published private(set) var isInstalled: Bool?
    @Published private(set) var commandCopied = false

    private static let log = Logger(subsystem: "local.apogee-buddy", category: "glue-recovery")
    /// Time for the interface to come back after wake, and the longest wait for it to reappear.
    private static let settleDelay: TimeInterval = 3
    private static let deviceWait: TimeInterval = 30
    /// Wakes closer together than this don't restart Glue again.
    private static let minInterval: TimeInterval = 30

    private weak var device: DeviceController?
    private weak var glue: GlueClient?
    private var observers: [NSObjectProtocol] = []
    private var pending: DispatchWorkItem?
    private var lastReset = Date.distantPast

    func attach(device: DeviceController, glue: GlueClient) {
        self.device = device
        self.glue = glue
        guard observers.isEmpty else { return }
        let center = NSWorkspace.shared.notificationCenter
        observers = [
            center.addObserver(forName: NSWorkspace.willSleepNotification, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.cancelPending() }
            },
            center.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.systemDidWake() }
            },
        ]
        refresh()
    }

    /// Re-checks the sudoers rule, e.g. when the panel opens after the user ran the setup command.
    func refresh() {
        Task { @MainActor in
            // `sudo -l <command>` succeeds for any admin even if a password would be needed, so look for the rule itself.
            isInstalled = Self.hasPasswordlessRule(in: await Self.sudo(["-l"]).output)
            if isInstalled == true { commandCopied = false }
        }
    }

    /// True when `sudo -l` output lists a no-password rule that covers the restart command.
    nonisolated static func hasPasswordlessRule(in listing: String) -> Bool {
        let rule = command.joined(separator: " ")
        return listing.split(separator: "\n").contains { line in
            line.contains("NOPASSWD") && (line.contains(rule) || line.hasSuffix("NOPASSWD: ALL"))
        }
    }

    /// Copies the command that installs the rule, for pasting into Terminal.
    func copySetupCommand() {
        let script = Bundle.main.url(forResource: "install-glue-reset", withExtension: "sh")?.path
            ?? "scripts/install-glue-reset.sh"
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString("sudo bash \"\(script)\"", forType: .string)
        commandCopied = true
    }

    // MARK: Wake handling

    private func systemDidWake() {
        schedule(after: Self.settleDelay, deadline: Date().addingTimeInterval(Self.deviceWait))
    }

    private func cancelPending() {
        pending?.cancel()
        pending = nil
    }

    private func schedule(after delay: TimeInterval, deadline: Date) {
        cancelPending()
        let work = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated { self?.attemptReset(deadline: deadline) }
        }
        pending = work
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
    }

    private func attemptReset(deadline: Date) {
        pending = nil
        // A dark wake (maintenance with the display off) isn't worth restarting anything for; the next full wake is.
        guard CGDisplayIsAsleep(CGMainDisplayID()) == 0, let device, let glue else { return }
        guard device.isConnected else {
            if Date() < deadline { schedule(after: 2, deadline: deadline) }
            return
        }
        guard device.model?.usesGlue == true, Date().timeIntervalSince(lastReset) > Self.minInterval else { return }
        lastReset = Date()
        glue.expectRestart()
        Task { @MainActor in
            let restarted = await Self.sudo(Self.command).succeeded
            Self.log.info("Restarted ApogeeGlue after wake: \(restarted, privacy: .public)")
            if !restarted {
                glue.cancelExpectedRestart()
                isInstalled = false
            }
        }
    }

    /// Runs `sudo -n …` off the main thread. `-n` never asks for a password.
    private static func sudo(_ arguments: [String]) async -> (succeeded: Bool, output: String) {
        await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .utility).async {
                let process = Process()
                process.executableURL = URL(fileURLWithPath: "/usr/bin/sudo")
                process.arguments = ["-n"] + arguments
                let pipe = Pipe()
                process.standardInput = FileHandle.nullDevice
                process.standardOutput = pipe
                process.standardError = FileHandle.nullDevice
                do {
                    try process.run()
                    let data = pipe.fileHandleForReading.readDataToEndOfFile()
                    process.waitUntilExit()
                    continuation.resume(returning: (process.terminationStatus == 0, String(decoding: data, as: UTF8.self)))
                } catch {
                    continuation.resume(returning: (false, ""))
                }
            }
        }
    }
}
