// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation

/// Raw modifier flag bits of a CGEvent (`CGEventFlags.rawValue`), as IOKit defines them.
enum ModifierBits {
    // Device-independent.
    static let shift: UInt64 = 0x0002_0000
    static let control: UInt64 = 0x0004_0000
    static let option: UInt64 = 0x0008_0000
    static let command: UInt64 = 0x0010_0000
    static let function: UInt64 = 0x0080_0000

    // Device-dependent: which physical key of a pair is down (NX_DEVICE…KEYMASK).
    static let leftCommand: UInt64 = 0x0008
    static let rightCommand: UInt64 = 0x0010
    static let leftOption: UInt64 = 0x0020
    static let rightOption: UInt64 = 0x0040
}

enum KeyCode {
    static let escape: Int64 = 53
    static let rightCommand: Int64 = 54
    static let leftOption: Int64 = 58
    static let rightOption: Int64 = 61
    static let function: Int64 = 63
}

/// How the push-to-talk key shows up in key events.
struct HotkeyDefinition: Equatable, Sendable {
    /// Virtual key code of the modifier key.
    let keyCode: Int64
    /// Device-independent flag of its modifier class.
    let classMask: UInt64
    /// Device-dependent flag of this very key (0 when it has none, as for Fn).
    let ownMask: UInt64
    /// Device-dependent flag of its twin on the other side of the keyboard.
    let siblingMask: UInt64

    static let rightOption = HotkeyDefinition(
        keyCode: KeyCode.rightOption, classMask: ModifierBits.option,
        ownMask: ModifierBits.rightOption, siblingMask: ModifierBits.leftOption)
    static let leftOption = HotkeyDefinition(
        keyCode: KeyCode.leftOption, classMask: ModifierBits.option,
        ownMask: ModifierBits.leftOption, siblingMask: ModifierBits.rightOption)
    static let rightCommand = HotkeyDefinition(
        keyCode: KeyCode.rightCommand, classMask: ModifierBits.command,
        ownMask: ModifierBits.rightCommand, siblingMask: ModifierBits.leftCommand)
    static let function = HotkeyDefinition(
        keyCode: KeyCode.function, classMask: ModifierBits.function,
        ownMask: 0, siblingMask: 0)

    /// Is this key down, according to the flags of an event?
    func isDown(in flags: UInt64) -> Bool {
        if ownMask == 0 { return flags & classMask != 0 }
        if flags & ownMask != 0 { return true }
        // Some keyboards and remappers do not set the device-dependent bits at all; then the
        // class flag is all there is to go by.
        if flags & (ownMask | siblingMask) == 0 { return flags & classMask != 0 }
        return false
    }

    /// Is any other modifier held, i.e. is this a chord rather than the key alone?
    func otherModifiersDown(in flags: UInt64) -> Bool {
        let classes = [ModifierBits.shift, ModifierBits.control, ModifierBits.option,
                       ModifierBits.command, ModifierBits.function]
        for mask in classes where mask != classMask && flags & mask != 0 {
            return true
        }
        return siblingMask != 0 && flags & siblingMask != 0
    }
}

/// Decides, from raw key events, when push-to-talk starts and ends.
///
/// The rules:
/// - the key must go down alone, and stay down alone for the hold time before it counts
///   (a tap, or the start of Option+letter, never starts a recording);
/// - any other key or modifier while it is held cancels: the user is typing a combination;
/// - Esc cancels on purpose;
/// - releasing the key ends the recording.
///
/// Pure logic: no timers, no system calls. `HotkeyMonitor` feeds it events and runs the timer.
struct HotkeyStateMachine: Sendable {
    enum State: Equatable, Sendable {
        case idle
        /// Down, waiting for the hold time.
        case arming
        /// Held long enough: recording.
        case active
    }

    enum Input: Equatable, Sendable {
        /// A modifier key changed (`flagsChanged`).
        case modifiers(keyCode: Int64, flags: UInt64)
        /// A non-modifier key went down.
        case keyDown(keyCode: Int64)
        /// A mouse button went down.
        case mouseDown
        /// The hold time has passed since `pressed`.
        case holdElapsed
        /// A periodic look at the modifier state, in case the key-up event never arrived.
        case modifierState(flags: UInt64)
    }

    enum CancelReason: Equatable, Sendable {
        /// Released before the hold time: an ordinary tap.
        case tooShort
        /// Used as a modifier for another key or a click.
        case combination
        /// The user pressed Esc.
        case escape
    }

    enum Output: Equatable, Sendable {
        case none
        /// The key went down alone; start getting ready (and start the hold timer).
        case pressed
        /// Held alone for the hold time; the recording is on.
        case activated
        /// Released after activation; finish the recording.
        case released
        case cancelled(CancelReason)
        /// A click during an active recording. Not a cancellation by itself: the user may be
        /// clicking into the field the text should go to. The owner decides.
        case pointerDown
    }

    /// How long the key must be held alone before recording starts.
    static let holdDuration: TimeInterval = 0.15

    let hotkey: HotkeyDefinition
    private(set) var state: State = .idle

    init(hotkey: HotkeyDefinition) {
        self.hotkey = hotkey
    }

    mutating func handle(_ input: Input) -> Output {
        switch input {
        case .modifiers(let keyCode, let flags):
            let down = hotkey.isDown(in: flags)
            let chord = hotkey.otherModifiersDown(in: flags)
            switch state {
            case .idle:
                guard keyCode == hotkey.keyCode, down, !chord else { return .none }
                state = .arming
                return .pressed
            case .arming:
                if !down { return finish(.cancelled(.tooShort)) }
                if chord { return finish(.cancelled(.combination)) }
                return .none
            case .active:
                if !down { return finish(.released) }
                if chord { return finish(.cancelled(.combination)) }
                return .none
            }

        case .keyDown(let keyCode):
            guard state != .idle else { return .none }
            return finish(.cancelled(keyCode == KeyCode.escape ? .escape : .combination))

        case .mouseDown:
            switch state {
            case .idle: return .none
            case .arming: return finish(.cancelled(.combination))
            case .active: return .pointerDown
            }

        case .holdElapsed:
            guard state == .arming else { return .none }
            state = .active
            return .activated

        case .modifierState(let flags):
            // Only the class flag is reliable in a polled state.
            guard state != .idle, flags & hotkey.classMask == 0 else { return .none }
            return finish(state == .active ? .released : .cancelled(.tooShort))
        }
    }

    /// Forgets a hold in progress (the owner ended the recording by itself).
    mutating func reset() {
        state = .idle
    }

    private mutating func finish(_ output: Output) -> Output {
        state = .idle
        return output
    }
}
