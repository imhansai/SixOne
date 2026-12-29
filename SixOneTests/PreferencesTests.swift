//  PreferencesTests.swift
//  SixOneTests
//  配置门面：默认值、旧 key 兼容与读写回环。

import Foundation
import Testing
@testable import SixOne

@Suite("配置门面")
@MainActor
struct PreferencesTests {
    @Test("空存储回落到默认值")
    func defaults() {
        let preferences = Preferences(storage: InMemorySettingsStorage())

        #expect(preferences.historyRetention == Preferences.defaultRetention)
        #expect(preferences.storageLimit == Preferences.defaultStorageLimit)
        #expect(preferences.hotKey == HotKeySettings.default)
        #expect(preferences.ignoredAppsData == nil)
        #expect(preferences.recordsUniversalClipboard == false)
        #expect(preferences.returnsToHistoryListOnNewCopy == true)
        #expect(preferences.highlightsSearchMatches == true)
    }

    @Test("沿用既有 key，升级后配置照常读得到")
    func readsLegacyKeys() {
        let storage = InMemorySettingsStorage([
            "historyRetention": HistoryRetention.unlimited.rawValue,
            "historyStorageLimit": HistoryStorageLimit.gigabytes10.rawValue,
            "privacyIgnoredApps": Data([1, 2, 3]),
            "privacyRecordsUniversalClipboard": true,
            "panelReturnsToHistoryListOnNewCopy": false,
            "globalHotKeyConfigured": false,
            "globalHotKeyCode": 8,
            "globalHotKeyModifiers": 0x0100,
        ])

        let preferences = Preferences(storage: storage)

        #expect(preferences.historyRetention == .unlimited)
        #expect(preferences.storageLimit == .gigabytes10)
        #expect(preferences.ignoredAppsData == Data([1, 2, 3]))
        #expect(preferences.recordsUniversalClipboard)
        #expect(preferences.returnsToHistoryListOnNewCopy == false)
        #expect(preferences.hotKey == HotKeySettings(
            isConfigured: false,
            keyCode: 8,
            modifiers: 0x0100
        ))
    }

    @Test("写入后能原样读回")
    func roundTrip() {
        let storage = InMemorySettingsStorage()
        let preferences = Preferences(storage: storage)

        preferences.historyRetention = .oneYear
        preferences.storageLimit = .megabytes500
        preferences.ignoredAppsData = Data([4, 5])
        preferences.recordsUniversalClipboard = true
        preferences.returnsToHistoryListOnNewCopy = false
        preferences.highlightsSearchMatches = false
        preferences.hotKey = HotKeySettings(
            isConfigured: true,
            keyCode: 7,
            modifiers: 0x0200
        )

        let reopened = Preferences(storage: storage)
        #expect(reopened.historyRetention == .oneYear)
        #expect(reopened.storageLimit == .megabytes500)
        #expect(reopened.ignoredAppsData == Data([4, 5]))
        #expect(reopened.recordsUniversalClipboard)
        #expect(reopened.returnsToHistoryListOnNewCopy == false)
        #expect(reopened.highlightsSearchMatches == false)
        #expect(reopened.hotKey == HotKeySettings(
            isConfigured: true,
            keyCode: 7,
            modifiers: 0x0200
        ))
    }
}
