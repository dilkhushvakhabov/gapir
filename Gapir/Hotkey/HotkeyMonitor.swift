// SPDX-License-Identifier: GPL-3.0-or-later

import AppKit
import CoreGraphics

extension HotkeyChoice {
    var definition: HotkeyDefinition {
        switch self {
        case .rightOption: .rightOption
        case .leftOption: .leftOption
        case .rightCommand: .rightCommand
        case .fn: .function
        }
    }
}

/// Watches the keyboard for the push-to-talk key with a listen-only `CGEventTap`.
///
/// Listen-only means the tap can neither change nor swallow events: Option+letter, Option-click
/// and every other shortcut reach the focused app exactly as if Gapir were not running.
///
/// The tap needs Accessibility (or Input Monitoring). Until one is granted `start()` returns
/// false; call it again when the permission arrives, no relaunch needed.
@MainActor
final class HotkeyMonitor {
    /// Marks events Gapir posts itself (typed text), so the tap does not mistake them for the
    /// user pressing keys during the next recording.
    nonisolated static let syntheticEventTag: Int64 = 0x4761_7069 // "Gapi"

    var onOutput: ((HotkeyStateMachine.Output) -> Void)?

    var hotkey: HotkeyChoice {
        didSet {
            guard hotkey != oldValue else { return }
            cancelTimers()
            machine = HotkeyStateMachine(hotkey: hotkey.definition)
        }
    }

    private(set) var isRunning = false

    private var machine: HotkeyStateMachine
    private var tap: CFMachPort?
    private var runLoopSource: CFRunLoopSource?
    private var holdTimer: Timer?
    private var watchdog: Timer?

    init(hotkey: HotkeyChoice) {
        self.hotkey = hotkey
        self.machine = HotkeyStateMachine(hotkey: hotkey.definition)
    }

    /// Installs the event tap. Returns false when macOS refuses (no permission yet).
    @discardableResult
    func start() -> Bool {
        if isRunning { return true }

        let types: [CGEventType] = [.flagsChanged, .keyDown, .leftMouseDown, .rightMouseDown, .otherMouseDown]
        let mask = types.reduce(CGEventMask(0)) { $0 | (CGEventMask(1) << CGEventMask($1.rawValue)) }

        guard let tap = CGEvent.tapCreate(
            tap: .cgSessionEventTap,
            place: .headInsertEventTap,
            options: .listenOnly,
            eventsOfInterest: mask,
            callback: hotkeyEventCallback,
            userInfo: Unmanaged.passUnretained(self).toOpaque()
        ) else {
            Log.hotkey.info("event tap not created: no permission yet")
            return false
        }
        guard let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0) else {
            CFMachPortInvalidate(tap)
            return false
        }
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: tap, enable: true)

        self.tap = tap
        self.runLoopSource = source
        isRunning = true
        Log.hotkey.info("event tap installed")
        return true
    }

    func stop() {
        cancelTimers()
        machine.reset()
        if let runLoopSource {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), runLoopSource, .commonModes)
        }
        if let tap {
            CGEvent.tapEnable(tap: tap, enable: false)
            CFMachPortInvalidate(tap)
        }
        tap = nil
        runLoopSource = nil
        isRunning = false
    }

    /// The owner ended the recording on its own (time limit, error): forget the hold, so the
    /// key-up that follows is not taken for the end of a recording.
    func reset() {
        cancelTimers()
        machine.reset()
    }

    // MARK: Event handling

    fileprivate func tapWasDisabled() {
        // macOS switches a tap off when its callback is slow, or on some user input.
        guard let tap else { return }
        CGEvent.tapEnable(tap: tap, enable: true)
        Log.hotkey.info("event tap re-enabled")
    }

    fileprivate func receive(_ input: HotkeyStateMachine.Input) {
        let output = machine.handle(input)
        switch output {
        case .none:
            return
        case .pressed:
            startHoldTimer()
            startWatchdog()
        case .activated:
            break
        case .released, .cancelled:
            cancelTimers()
        case .pointerDown:
            break
        }
        onOutput?(output)
    }

    private func startHoldTimer() {
        holdTimer?.invalidate()
        let timer = Timer(timeInterval: HotkeyStateMachine.holdDuration, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { self?.receive(.holdElapsed) }
        }
        RunLoop.main.add(timer, forMode: .common)
        holdTimer = timer
    }

    /// While the key is held, checks now and then that it really still is: if the key-up
    /// event is lost (secure input kicking in, the tap being disabled), the recording would
    /// otherwise run until the time limit.
    private func startWatchdog() {
        watchdog?.invalidate()
        let timer = Timer(timeInterval: 0.25, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                let flags = CGEventSource.flagsState(.combinedSessionState).rawValue
                self?.receive(.modifierState(flags: flags))
            }
        }
        timer.tolerance = 0.05
        RunLoop.main.add(timer, forMode: .common)
        watchdog = timer
    }

    private func cancelTimers() {
        holdTimer?.invalidate()
        holdTimer = nil
        watchdog?.invalidate()
        watchdog = nil
    }
}

/// The tap's C callback. It runs on the main run loop, where the tap's source was added.
private func hotkeyEventCallback(
    proxy: CGEventTapProxy,
    type: CGEventType,
    event: CGEvent,
    userInfo: UnsafeMutableRawPointer?
) -> Unmanaged<CGEvent>? {
    // Listen-only: the return value is ignored, the event always goes on unchanged.
    let passthrough = Unmanaged.passUnretained(event)
    guard let userInfo else { return passthrough }

    // Read plain values out here so nothing non-sendable crosses into the main-actor closure.
    let keyCode = event.getIntegerValueField(.keyboardEventKeycode)
    let flags = event.flags.rawValue
    let isSynthetic = event.getIntegerValueField(.eventSourceUserData) == HotkeyMonitor.syntheticEventTag
    let address = UInt(bitPattern: userInfo)

    MainActor.assumeIsolated {
        guard let pointer = UnsafeRawPointer(bitPattern: address) else { return }
        let monitor = Unmanaged<HotkeyMonitor>.fromOpaque(pointer).takeUnretainedValue()
        switch type {
        case .tapDisabledByTimeout, .tapDisabledByUserInput:
            monitor.tapWasDisabled()
        case .flagsChanged:
            monitor.receive(.modifiers(keyCode: keyCode, flags: flags))
        case .keyDown:
            // Our own typed text must not cancel a recording the user has already started.
            if !isSynthetic { monitor.receive(.keyDown(keyCode: keyCode)) }
        case .leftMouseDown, .rightMouseDown, .otherMouseDown:
            monitor.receive(.mouseDown)
        default:
            break
        }
    }
    return passthrough
}
