import Foundation
import IOKit.ps

/// User preference for balancing responsiveness and battery life.
public enum PowerModePreference: String, Codable, CaseIterable, Equatable, Sendable {
    case automatic
    case performance
    case eco

    public func displayName(language: ResolvedLanguage) -> String {
        switch self {
        case .automatic:
            return L10n.t("自动（插电高性能 / 电池省电）", "Auto (AC / Battery)", language: language)
        case .performance:
            return L10n.t("始终高性能", "Performance", language: language)
        case .eco:
            return L10n.t("始终省电", "Eco", language: language)
        }
    }
}

public enum PowerSourceKind: Equatable, Sendable {
    case acPower
    case battery

    public func displayName(language: ResolvedLanguage) -> String {
        switch self {
        case .acPower: return L10n.t("已插电源", "AC Power", language: language)
        case .battery: return L10n.t("使用电池", "Battery", language: language)
        }
    }
}

/// Observes macOS power source (AC vs battery) and system Low Power Mode via public IOKit /
/// ProcessInfo APIs with zero polling.
@MainActor
public final class PowerMonitor: ObservableObject {
    @Published public private(set) var source: PowerSourceKind = .acPower
    @Published public private(set) var isLowPowerMode: Bool = false

    private var powerSourceRunLoopSource: CFRunLoopSource?
    private var lowPowerObserver: NSObjectProtocol?

    public init() {
        refresh()
        setupObservers()
    }

    public func shutdown() {
        if let src = powerSourceRunLoopSource {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), src, .commonModes)
            powerSourceRunLoopSource = nil
        }
        if let obs = lowPowerObserver {
            NotificationCenter.default.removeObserver(obs)
            lowPowerObserver = nil
        }
    }

    public func refresh() {
        source = Self.currentPowerSource()
        isLowPowerMode = ProcessInfo.processInfo.isLowPowerModeEnabled
    }

    public nonisolated static func currentPowerSource() -> PowerSourceKind {
        guard let blob = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let type = IOPSGetProvidingPowerSourceType(blob)?.takeUnretainedValue() as String? else {
            return .acPower
        }
        return (type == kIOPSBatteryPowerValue) ? .battery : .acPower
    }

    public nonisolated static func effectiveIsEco(
        preference: PowerModePreference,
        source: PowerSourceKind,
        isLowPowerMode: Bool
    ) -> Bool {
        switch preference {
        case .automatic: return source == .battery || isLowPowerMode
        case .performance: return false
        case .eco: return true
        }
    }

    public nonisolated static func mediaPollInterval(isEco: Bool) -> TimeInterval {
        isEco ? 2.5 : 1.0
    }

    public nonisolated static func mediaPollTolerance(isEco: Bool) -> TimeInterval {
        isEco ? 0.25 : 0.1
    }

    private func setupObservers() {
        let context = UnsafeMutableRawPointer(Unmanaged.passUnretained(self).toOpaque())
        if let src = IOPSNotificationCreateRunLoopSource({ ctx in
            guard let ctx else { return }
            let monitor = Unmanaged<PowerMonitor>.fromOpaque(ctx).takeUnretainedValue()
            Task { @MainActor in
                monitor.refresh()
            }
        }, context)?.takeRetainedValue() {
            CFRunLoopAddSource(CFRunLoopGetMain(), src, .commonModes)
            powerSourceRunLoopSource = src
        }

        lowPowerObserver = NotificationCenter.default.addObserver(
            forName: .NSProcessInfoPowerStateDidChange,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.refresh()
            }
        }
    }
}
