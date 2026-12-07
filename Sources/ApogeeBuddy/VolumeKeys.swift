import ApplicationServices
import AppKit

enum VolumeKeyAction: Int {
    case up, down, mute
}

/// Pure decoding of keyboard events, kept separate from the event tap so it can be tested.
enum VolumeKeyDecoder {
    /// A media key arrives as a system-defined event whose `data1` is `keyCode << 16 | flags`.
    /// Returns nil for other media keys (play/pause, brightness, ...).
    static func mediaKey(data1: Int) -> (action: VolumeKeyAction, isDown: Bool, isRepeat: Bool)? {
        let flags = data1 & 0xFFFF
        let action: VolumeKeyAction
        switch (data1 & 0xFFFF_0000) >> 16 {
        case 0: action = .up      // NX_KEYTYPE_SOUND_UP
        case 1: action = .down    // NX_KEYTYPE_SOUND_DOWN
        case 7: action = .mute    // NX_KEYTYPE_MUTE
        default: return nil
        }
        return (action, (flags & 0xFF00) >> 8 == 0xA, flags & 0x1 != 0)
    }

    /// F10, F11, F12 as ordinary key events (keyboards set to use F-keys as standard function keys).
    static func functionKey(keyCode: Int) -> VolumeKeyAction? {
        switch keyCode {
        case 109: .mute
        case 103: .down
        case 111: .up
        default: nil
        }
    }

    /// Headphone keys are Cmd + the volume keys; other modifiers keep their system meaning
    /// (for example Option + volume opens Sound settings).
    static func isHeadphoneModifier(_ flags: CGEventFlags) -> Bool {
        flags.intersection([.maskCommand, .maskControl, .maskAlternate]) == .maskCommand
    }
}

/// Lets Cmd + F10/F11/F12 control the headphone output. Plain F10/F11/F12 stay with the system, which drives
/// the Duet's main (SP) volume whenever it is the default output.
///
/// Swallowing the keys needs an active event tap, which macOS only allows with Accessibility access.
@MainActor
final class VolumeKeys: ObservableObject {
    enum Status { case off, needsPermission, running }

    private static let defaultsKey = "headphoneVolumeKeys"
    private static let systemDefinedType: UInt32 = 14   // NX_SYSDEFINED
    private static let repeatInterval: TimeInterval = 0.05

    @Published private(set) var status: Status = .off
    @Published var isEnabled: Bool {
        didSet {
            UserDefaults.standard.set(isEnabled, forKey: Self.defaultsKey)
            apply(prompt: isEnabled)
        }
    }

    private var tap: CFMachPort?
    private var source: CFRunLoopSource?
    private var pollTimer: Timer?
    /// Keys whose press we consumed, so their release is consumed too.
    private var consumed = Set<Int>()
    private var lastStep = Date.distantPast
    private weak var glue: GlueClient?

    init() {
        isEnabled = UserDefaults.standard.bool(forKey: Self.defaultsKey)
    }

    func attach(glue: GlueClient) {
        self.glue = glue
        apply(prompt: false)
    }

    /// Re-checks the permission, e.g. when the panel opens after the user visited System Settings.
    func refresh() { apply(prompt: false) }

    func openAccessibilitySettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(url)
        }
    }

    private func apply(prompt: Bool) {
        guard isEnabled else {
            stopTap()
            stopPolling()
            status = .off
            return
        }
        if tap != nil {
            status = .running
            return
        }
        let trusted = prompt
            ? AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt": true] as CFDictionary)
            : AXIsProcessTrusted()
        if trusted, startTap() {
            stopPolling()
            status = .running
        } else {
            status = .needsPermission
            startPolling()
        }
    }

    // MARK: Event tap

    private func startTap() -> Bool {
        let mask = (1 << CGEventType.keyDown.rawValue) | (1 << CGEventType.keyUp.rawValue) | (1 << Self.systemDefinedType)
        guard let port = CGEvent.tapCreate(
            tap: .cgSessionEventTap, place: .headInsertEventTap, options: .defaultTap,
            eventsOfInterest: CGEventMask(mask), callback: volumeKeyTapCallback,
            userInfo: Unmanaged.passUnretained(self).toOpaque()
        ) else { return false }
        let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, port, 0)
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: port, enable: true)
        tap = port
        self.source = source
        return true
    }

    private func stopTap() {
        if let tap { CGEvent.tapEnable(tap: tap, enable: false) }
        if let source { CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes) }
        tap = nil
        source = nil
        consumed = []
    }

    private func startPolling() {
        guard pollTimer == nil else { return }
        pollTimer = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.apply(prompt: false) }
        }
    }

    private func stopPolling() {
        pollTimer?.invalidate()
        pollTimer = nil
    }

    /// Returns true when the event was consumed and must not reach the system.
    fileprivate func handle(type: CGEventType, event: CGEvent) -> Bool {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            if let tap { CGEvent.tapEnable(tap: tap, enable: true) }
            return false
        }

        let action: VolumeKeyAction
        let isDown: Bool
        let isRepeat: Bool
        let id: Int
        if type == .keyDown || type == .keyUp {
            let code = Int(event.getIntegerValueField(.keyboardEventKeycode))
            guard let found = VolumeKeyDecoder.functionKey(keyCode: code) else { return false }
            action = found
            isDown = type == .keyDown
            isRepeat = event.getIntegerValueField(.keyboardEventAutorepeat) != 0
            id = action.rawValue
        } else if type.rawValue == Self.systemDefinedType {
            guard let ns = NSEvent(cgEvent: event), ns.type == .systemDefined, ns.subtype.rawValue == 8,
                  let key = VolumeKeyDecoder.mediaKey(data1: ns.data1) else { return false }
            action = key.action
            isDown = key.isDown
            isRepeat = key.isRepeat
            id = 100 + action.rawValue
        } else {
            return false
        }

        if !isDown { return consumed.remove(id) != nil }
        guard VolumeKeyDecoder.isHeadphoneModifier(event.flags), adjustHeadphone(action, isRepeat: isRepeat) else {
            return false
        }
        consumed.insert(id)
        return true
    }

    /// Returns false when the headphone output can't be controlled, so the key keeps its normal meaning.
    private func adjustHeadphone(_ action: VolumeKeyAction, isRepeat: Bool) -> Bool {
        guard let glue, glue.status == .ready, let headphone = glue.headphone else { return false }
        switch action {
        case .mute:
            if !isRepeat { glue.toggleHeadphoneMute() }
        case .up, .down:
            let now = Date()
            if isRepeat, now.timeIntervalSince(lastStep) < Self.repeatInterval { return true }
            lastStep = now
            glue.setHeadphoneGain(headphone.gainDB.rounded() + (action == .up ? 1 : -1))
        }
        return true
    }
}

private let volumeKeyTapCallback: CGEventTapCallBack = { _, type, event, info in
    guard let info else { return Unmanaged.passUnretained(event) }
    let keys = Unmanaged<VolumeKeys>.fromOpaque(info).takeUnretainedValue()
    // The tap's run loop source is on the main run loop, so this runs on the main thread.
    let consumed = MainActor.assumeIsolated { keys.handle(type: type, event: event) }
    return consumed ? nil : Unmanaged.passUnretained(event)
}
