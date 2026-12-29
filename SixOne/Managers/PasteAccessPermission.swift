//  PasteAccessPermission.swift
//  SixOne

import AppKit
import ApplicationServices
import IOKit.hid
import Observation

/// 管理「⌘V 投递到其他应用」所需的系统授权；macOS 27.3 起归入「系统与App保护覆盖」。
@Observable
final class PasteAccessPermission {
    static let shared = PasteAccessPermission()

    enum Status: Equatable {
        case authorized
        /// 仅通过「选取App」授权；模拟按键仍会被系统丢弃。
        case limited
        case notGranted
    }

    private(set) var status: Status = .notGranted
    var isAuthorized: Bool { status == .authorized }
    var isLimited: Bool { status == .limited }

    private var hasRequestedAuthorization = false

    private var activationObserver: NSObjectProtocol?

    /// macOS 27.3 把旧辅助功能拆成「无障碍」与「系统与App保护覆盖」。
    static var usesProtectionOverride: Bool {
        ProcessInfo.processInfo.isOperatingSystemAtLeast(
            OperatingSystemVersion(majorVersion: 27, minorVersion: 3, patchVersion: 0)
        )
    }

    /// 当前系统里该权限在设置中的名称。
    static var settingsPaneName: String {
        if usesProtectionOverride {
            return Localizer.string("System & App Protection Override")
        }
        if ProcessInfo.processInfo.isOperatingSystemAtLeast(
            OperatingSystemVersion(majorVersion: 27, minorVersion: 0, patchVersion: 0)
        ) {
            return Localizer.string("Device Control and Data Access")
        }
        return Localizer.string("Accessibility")
    }

    /// 27.3+：全局覆盖才算授权；仅选取 App 为受限；未加入列表为未授权。
    static func protectionOverrideStatus(
        isProcessTrusted: Bool,
        isTrustedForAllApps: Bool
    ) -> Status {
        guard isProcessTrusted else { return .notGranted }
        return isTrustedForAllApps ? .authorized : .limited
    }

    var denialMessage: String {
        if Self.usesProtectionOverride {
            if isLimited {
                return String(
                    format: Localizer.string("Paste needs full access under “%@”. Turn on “Control Your Entire Mac and All Apps” for SixOne, then try again."),
                    Self.settingsPaneName
                )
            }
            return String(
                format: Localizer.string("Paste needs full access under “%@”. Add SixOne with +, choose “Override System Protections”, then try again."),
                Self.settingsPaneName
            )
        }
        return String(
            format: Localizer.string("Paste into other apps needs “%@” permission. Allow SixOne in System Settings, then try again."),
            Self.settingsPaneName
        )
    }

    private init() {
        refresh()
        activationObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didBecomeActiveNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.refresh()
            }
        }
    }

    isolated deinit {
        if let activationObserver {
            NotificationCenter.default.removeObserver(activationObserver)
        }
    }

    func refresh() {
        guard Self.usesProtectionOverride else {
            let legacyAuthorized = CGPreflightPostEventAccess()
                || IOHIDCheckAccess(kIOHIDRequestTypePostEvent).rawValue == kIOHIDAccessTypeGranted.rawValue
                || AXIsProcessTrusted()
                || (hasRequestedAuthorization && canCreateModifyingEventTap())
            status = legacyAuthorized ? .authorized : .notGranted
            return
        }
        // 不用 CGPreflightPostEventAccess：它缓存启动时的结果；通配目标检查会实时反映授权变化。
        status = Self.protectionOverrideStatus(
            isProcessTrusted: AXIsProcessTrusted(),
            isTrustedForAllApps: Self.isTrustedForAllApplications()
        )
    }

    /// 粘贴前调用：完全授权才放行；首次未授权会登记到「最近请求」，本次不投递。
    @discardableResult
    func ensureGranted() -> Bool {
        refresh()
        if isAuthorized { return true }
        if status == .notGranted, !hasRequestedAuthorization {
            requestSystemAuthorization()
        }
        return false
    }

    func request() {
        refresh()
        guard !isAuthorized else { return }
        if Self.usesProtectionOverride {
            // 27.3 不再系统弹框：登记到「最近请求」后直接打开设置页。
            requestSystemAuthorization()
            openSystemSettings()
            return
        }
        // 已拒绝时系统不会再弹授权提示，直接带用户去系统设置。
        let isDenied = IOHIDCheckAccess(kIOHIDRequestTypePostEvent).rawValue == kIOHIDAccessTypeDenied.rawValue
        if hasRequestedAuthorization || isDenied {
            openSystemSettings()
        } else {
            requestSystemAuthorization()
        }
    }

    func openSystemSettings() {
        hasRequestedAuthorization = true
        guard let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")
        else { return }
        NSWorkspace.shared.open(url)
    }

    private static func isTrustedForAllApplications() -> Bool {
        if #available(macOS 27.3, *) {
            let options: [CFString: Any] = [
                kAXTrustedCheckOptionTargetBundleIdentifier: kAXTrustedCheckTargetAllApplications,
            ]
            return AXIsProcessTrustedWithOptions(options as CFDictionary)
        }
        return AXIsProcessTrusted()
    }

    private func canCreateModifyingEventTap() -> Bool {
        let mask = CGEventMask(1 << CGEventType.keyDown.rawValue)
        guard let tap = CGEvent.tapCreate(
            tap: .cgSessionEventTap,
            place: .headInsertEventTap,
            options: .defaultTap,
            eventsOfInterest: mask,
            callback: { _, _, event, _ in Unmanaged.passUnretained(event) },
            userInfo: nil
        ) else {
            return false
        }
        CFMachPortInvalidate(tap)
        return true
    }

    private func requestSystemAuthorization() {
        hasRequestedAuthorization = true
        CGRequestPostEventAccess()
        guard !Self.usesProtectionOverride else { return }
        // 稍后刷新，让实时探测尽快反映授权结果。
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self] in
            self?.refresh()
        }
    }
}
