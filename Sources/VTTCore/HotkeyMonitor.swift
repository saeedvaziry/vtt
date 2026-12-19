import AppKit
import ApplicationServices
import Carbon.HIToolbox
import Foundation

public enum HotkeyEvent: Sendable, Equatable {
    case pressStart
    case releaseStop
    case lockToggleStart
    case cancel
}

/// Global CGEventTap listener matching Hex's macOS hold-to-talk behavior.
/// Default hotkey: either Option key (hold to talk, release to paste, optional double-tap lock, Esc cancels).
public final class HotkeyMonitor: @unchecked Sendable {
    private let lock = NSLock()
    private var eventTap: CFMachPort?
    private var runLoopSource: CFRunLoopSource?
    private var isHotkeyDown = false
    private var isLocked = false
    private var otherKeyPressedWhileDown = false
    private var lastTapReleaseTime: CFAbsoluteTime = 0

    public var hotkey: DictationHotkey = .option {
        didSet {
            lock.lock()
            isHotkeyDown = false
            isLocked = false
            otherKeyPressedWhileDown = false
            lock.unlock()
        }
    }

    public var doubleTapLock: Bool = true
    public var onEvent: (@Sendable (HotkeyEvent) -> Void)?

    public init() {}

    deinit {
        stop()
    }

    public var isRunning: Bool {
        lock.lock()
        defer { lock.unlock() }
        return eventTap != nil
    }

    @discardableResult
    public func start() -> Bool {
        guard eventTap == nil else { return true }
        let mask: CGEventMask =
            (1 << CGEventType.flagsChanged.rawValue) |
            (1 << CGEventType.keyDown.rawValue)

        let selfPtr = Unmanaged.passUnretained(self).toOpaque()
        guard let tap = CGEvent.tapCreate(
            tap: .cgSessionEventTap,
            place: .headInsertEventTap,
            options: .listenOnly,
            eventsOfInterest: mask,
            callback: { _, type, event, refcon -> Unmanaged<CGEvent>? in
                guard let refcon else { return Unmanaged.passUnretained(event) }
                let monitor = Unmanaged<HotkeyMonitor>.fromOpaque(refcon).takeUnretainedValue()
                monitor.handle(type: type, event: event)
                return Unmanaged.passUnretained(event)
            },
            userInfo: selfPtr
        ) else {
            return false
        }

        let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0)
        lock.lock()
        eventTap = tap
        runLoopSource = source
        lock.unlock()

        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: tap, enable: true)
        return true
    }

    public func stop() {
        lock.lock()
        let tap = eventTap
        let source = runLoopSource
        eventTap = nil
        runLoopSource = nil
        isHotkeyDown = false
        isLocked = false
        lock.unlock()

        if let tap {
            CGEvent.tapEnable(tap: tap, enable: false)
        }
        if let source {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes)
        }
    }

    private func handle(type: CGEventType, event: CGEvent) {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            lock.lock()
            let tap = eventTap
            lock.unlock()
            if let tap {
                CGEvent.tapEnable(tap: tap, enable: true)
            }
            return
        }

        if type == .keyDown {
            let keyCode = Int(event.getIntegerValueField(.keyboardEventKeycode))
            lock.lock()
            let down = isHotkeyDown
            let locked = isLocked
            if keyCode == kVK_Escape && (down || locked) {
                isHotkeyDown = false
                isLocked = false
                otherKeyPressedWhileDown = false
                let cb = onEvent
                lock.unlock()
                cb?(.cancel)
                return
            }
            if down {
                // User pressed a shortcut combo like Option+Left or Option+C — cancel hold-to-talk cleanly.
                otherKeyPressedWhileDown = true
            }
            lock.unlock()
            return
        }

        guard type == .flagsChanged else { return }
        let keyCode = Int(event.getIntegerValueField(.keyboardEventKeycode))
        let flags = event.flags
        let matches = isHotkeyMatched(flags: flags, keyCode: keyCode, hotkey: hotkey)

        var emitted: HotkeyEvent?
        let now = CFAbsoluteTimeGetCurrent()

        lock.lock()
        if matches && !isHotkeyDown {
            isHotkeyDown = true
            otherKeyPressedWhileDown = false
            if isLocked {
                // Pressing hotkey while locked stops recording.
                isLocked = false
                emitted = .releaseStop
            } else {
                emitted = .pressStart
            }
        } else if !matches && isHotkeyDown {
            let hadCombo = otherKeyPressedWhileDown
            isHotkeyDown = false
            otherKeyPressedWhileDown = false
            if hadCombo {
                emitted = .cancel
            } else if doubleTapLock && (now - lastTapReleaseTime) < 0.32 {
                // Quick double-tap locks hands-free recording.
                lastTapReleaseTime = 0
                isLocked = true
                emitted = .lockToggleStart
            } else {
                lastTapReleaseTime = now
                emitted = .releaseStop
            }
        }
        let cb = onEvent
        lock.unlock()

        if let emitted {
            cb?(emitted)
        }
    }

    private func isHotkeyMatched(flags: CGEventFlags, keyCode: Int, hotkey: DictationHotkey) -> Bool {
        let raw = flags.rawValue
        let hasOpt = flags.contains(.maskAlternate)
        let hasCmd = flags.contains(.maskCommand)
        let hasCtrl = flags.contains(.maskControl)
        let hasShift = flags.contains(.maskShift)
        let hasFn = flags.contains(.maskSecondaryFn)

        let leftOpt = (raw & 0x0000_0020) != 0
        let rightOpt = (raw & 0x0000_0040) != 0
        let rightCmd = (raw & 0x0000_0010) != 0
        let rightCtrl = (raw & 0x0000_2000) != 0

        switch hotkey {
        case .option:
            return hasOpt && !hasCmd && !hasCtrl && !hasShift
        case .rightOption:
            return (rightOpt || (hasOpt && keyCode == kVK_RightOption)) && !hasCmd && !hasCtrl && !hasShift
        case .leftOption:
            return (leftOpt || (hasOpt && keyCode == kVK_Option)) && !hasCmd && !hasCtrl && !hasShift
        case .fn:
            return hasFn && !hasCmd && !hasCtrl && !hasOpt && !hasShift
        case .rightCommand:
            return (rightCmd || (hasCmd && keyCode == kVK_RightCommand)) && !hasOpt && !hasCtrl && !hasShift
        case .rightControl:
            return (rightCtrl || (hasCtrl && keyCode == kVK_RightControl)) && !hasCmd && !hasOpt && !hasShift
        case .controlOption:
            return hasCtrl && hasOpt && !hasCmd && !hasShift
        case .optionCommand:
            return hasOpt && hasCmd && !hasCtrl && !hasShift
        }
    }
}
