import Foundation
import IOKit.ps

/// Watches the three power conditions the engine can pause on: system Low
/// Power Mode, a low battery while unplugged, and a hot Mac. Purely
/// observational — EngineController decides what to do with the state.
public final class PowerMonitor {
    public private(set) var isLowPowerMode = ProcessInfo.processInfo.isLowPowerModeEnabled
    public private(set) var isLowBattery = false
    /// Read here, before `start` observes it: macOS only posts thermal
    /// changes to an app that has asked for the state once.
    public private(set) var isHot = macIsHot(ProcessInfo.processInfo.thermalState, wasHot: false)
    /// Fired on the main queue whenever a flag flips.
    public var onChange: (() -> Void)?

    private var runLoopSource: CFRunLoopSource?
    private var observer: NSObjectProtocol?
    private var thermalObserver: NSObjectProtocol?

    public init() {}

    public func start() {
        isLowBattery = PowerMonitor.readLowBattery()

        observer = NotificationCenter.default.addObserver(
            forName: .NSProcessInfoPowerStateDidChange,
            object: nil, queue: nil
        ) { [weak self] _ in
            // Delivered on an arbitrary queue — state read + callback on main.
            DispatchQueue.main.async { self?.refreshLowPowerMode() }
        }
        thermalObserver = NotificationCenter.default.addObserver(
            forName: ProcessInfo.thermalStateDidChangeNotification,
            object: nil, queue: nil
        ) { [weak self] _ in
            DispatchQueue.main.async { self?.refreshHeat() }
        }

        // IOKit fires this on any power-source change (plug/unplug and every
        // capacity tick), on the run loop the source is added to.
        let context = Unmanaged.passUnretained(self).toOpaque()
        if let source = IOPSNotificationCreateRunLoopSource({ context in
            guard let context else { return }
            Unmanaged<PowerMonitor>.fromOpaque(context).takeUnretainedValue().refreshBattery()
        }, context)?.takeRetainedValue() {
            CFRunLoopAddSource(CFRunLoopGetMain(), source, .defaultMode)
            runLoopSource = source
        }
    }

    deinit {
        if let observer { NotificationCenter.default.removeObserver(observer) }
        if let thermalObserver { NotificationCenter.default.removeObserver(thermalObserver) }
        if let runLoopSource {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), runLoopSource, .defaultMode)
        }
    }

    private func refreshLowPowerMode() {
        let now = ProcessInfo.processInfo.isLowPowerModeEnabled
        guard now != isLowPowerMode else { return }
        isLowPowerMode = now
        onChange?()
    }

    private func refreshBattery() {
        let now = PowerMonitor.readLowBattery()
        guard now != isLowBattery else { return }
        isLowBattery = now
        onChange?()
    }

    private func refreshHeat() {
        let now = macIsHot(ProcessInfo.processInfo.thermalState, wasHot: isHot)
        guard now != isHot else { return }
        isHot = now
        onChange?()
    }

    /// True when the internal battery is discharging below 20%. Macs without
    /// a battery report no internal-battery source, so this stays false.
    public static func readLowBattery() -> Bool {
        guard let snapshot = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let sources = IOPSCopyPowerSourcesList(snapshot)?.takeRetainedValue() as? [CFTypeRef]
        else { return false }
        for source in sources {
            guard let description = IOPSGetPowerSourceDescription(snapshot, source)?
                .takeUnretainedValue() as? [String: Any],
                description[kIOPSTypeKey] as? String == kIOPSInternalBatteryType
            else { continue }
            let onBattery = description[kIOPSPowerSourceStateKey] as? String == kIOPSBatteryPowerValue
            let current = description[kIOPSCurrentCapacityKey] as? Int ?? 100
            let max = description[kIOPSMaxCapacityKey] as? Int ?? 100
            let percent = max > 0 ? (current * 100) / max : 100
            if onBattery && percent < 20 { return true }
        }
        return false
    }
}


/// Whether the Mac counts as hot: from serious, where macOS slows it down and
/// asks apps to do less, until it is back to normal. Fair, in between, keeps
/// the last answer, so a Mac hovering around the limit pauses once instead of
/// stopping and starting.
public func macIsHot(_ state: ProcessInfo.ThermalState, wasHot: Bool) -> Bool {
    switch state {
    case .nominal: return false
    case .serious, .critical: return true
    default: return wasHot
    }
}

/// Whether the power settings pause playback right now. The wallpapers obey
/// it in the engine, and Home's banner video obeys the same rule, so the app
/// stops spending power the moment the desktop does.
public func powerPausesPlayback(
    lowPowerMode: Bool, lowBattery: Bool, hot: Bool,
    autoPauseLowPower: Bool, autoPauseBattery: Bool, autoPauseHot: Bool
) -> Bool {
    (autoPauseLowPower && lowPowerMode) || (autoPauseBattery && lowBattery) || (autoPauseHot && hot)
}
