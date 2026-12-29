//  Preferences.swift
//  SixOne
//  配置读写门面：保留既有 UserDefaults key，设置与快捷键共用一套存储口。

import Foundation

/// 快捷键配置原样落盘的三元组。
struct HotKeySettings: Equatable {
    static let defaultKeyCode: UInt32 = 9
    static let defaultModifiers = ModifierMasks.cmd | ModifierMasks.control
    static var `default`: HotKeySettings {
        HotKeySettings(isConfigured: true, keyCode: defaultKeyCode, modifiers: defaultModifiers)
    }

    var isConfigured: Bool
    var keyCode: UInt32
    var modifiers: UInt32
}

final class Preferences {
    /// 保留旧 key 名称，升级后已有配置照常读得到。
    private enum Key {
        static let retention = "historyRetention"
        static let storageLimit = "historyStorageLimit"
        static let ignoredApps = "privacyIgnoredApps"
        static let recordsUniversalClipboard = "privacyRecordsUniversalClipboard"
        static let returnsToHistoryListOnNewCopy = "panelReturnsToHistoryListOnNewCopy"
        static let highlightsSearchMatches = "searchHighlightsMatches"
        static let hotKeyConfigured = "globalHotKeyConfigured"
        static let hotKeyCode = "globalHotKeyCode"
        static let hotKeyModifiers = "globalHotKeyModifiers"
    }

    static let defaultRetention: HistoryRetention = .threeMonths
    static let defaultStorageLimit: HistoryStorageLimit = .gigabytes2
    static let defaultRecordsUniversalClipboard = false
    static let defaultReturnsToHistoryListOnNewCopy = true
    static let defaultHighlightsSearchMatches = true

    private let storage: SettingsStorage

    init(storage: SettingsStorage = UserDefaults.standard) {
        self.storage = storage
    }

    var historyRetention: HistoryRetention {
        get {
            let raw = storage.object(forKey: Key.retention) as? Int
            return raw.flatMap(HistoryRetention.init(rawValue:)) ?? Self.defaultRetention
        }
        set {
            storage.set(newValue.rawValue, forKey: Key.retention)
        }
    }

    var storageLimit: HistoryStorageLimit {
        get {
            let raw = storage.object(forKey: Key.storageLimit) as? Int
            return raw.flatMap(HistoryStorageLimit.init(rawValue:)) ?? Self.defaultStorageLimit
        }
        set {
            storage.set(newValue.rawValue, forKey: Key.storageLimit)
        }
    }

    var ignoredAppsData: Data? {
        get { storage.object(forKey: Key.ignoredApps) as? Data }
        set { storage.set(newValue, forKey: Key.ignoredApps) }
    }

    var recordsUniversalClipboard: Bool {
        get {
            storage.object(forKey: Key.recordsUniversalClipboard) as? Bool
                ?? Self.defaultRecordsUniversalClipboard
        }
        set {
            storage.set(newValue, forKey: Key.recordsUniversalClipboard)
        }
    }

    /// 有新复制时唤出回列表；默认开启。
    var returnsToHistoryListOnNewCopy: Bool {
        get {
            storage.object(forKey: Key.returnsToHistoryListOnNewCopy) as? Bool
                ?? Self.defaultReturnsToHistoryListOnNewCopy
        }
        set {
            storage.set(newValue, forKey: Key.returnsToHistoryListOnNewCopy)
        }
    }

    /// 搜索时高亮并居中命中内容；默认开启。
    var highlightsSearchMatches: Bool {
        get {
            storage.object(forKey: Key.highlightsSearchMatches) as? Bool
                ?? Self.defaultHighlightsSearchMatches
        }
        set {
            storage.set(newValue, forKey: Key.highlightsSearchMatches)
        }
    }

    var hotKey: HotKeySettings {
        get {
            let hasSavedConfiguration = storage.object(forKey: Key.hotKeyConfigured) != nil
            let configured = hasSavedConfiguration
                ? (storage.object(forKey: Key.hotKeyConfigured) as? Bool ?? false)
                : true
            let keyCode = UInt32(
                storage.object(forKey: Key.hotKeyCode) as? Int
                    ?? Int(HotKeySettings.defaultKeyCode)
            )
            let modifiers = UInt32(
                storage.object(forKey: Key.hotKeyModifiers) as? Int
                    ?? Int(HotKeySettings.defaultModifiers)
            )
            return HotKeySettings(
                isConfigured: configured,
                keyCode: keyCode,
                modifiers: modifiers
            )
        }
        set {
            storage.set(newValue.isConfigured, forKey: Key.hotKeyConfigured)
            storage.set(Int(newValue.keyCode), forKey: Key.hotKeyCode)
            storage.set(Int(newValue.modifiers), forKey: Key.hotKeyModifiers)
        }
    }
}
