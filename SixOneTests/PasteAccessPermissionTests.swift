//  PasteAccessPermissionTests.swift
//  SixOneTests

import Testing
@testable import SixOne

@Suite("粘贴权限状态")
struct PasteAccessPermissionTests {
    @Test("27.3+：完全覆盖才授权，仅选取 App 受限，未加入列表未授权")
    func protectionOverrideStatus() {
        #expect(PasteAccessPermission.protectionOverrideStatus(
            isProcessTrusted: true, isTrustedForAllApps: true
        ) == .authorized)
        #expect(PasteAccessPermission.protectionOverrideStatus(
            isProcessTrusted: true, isTrustedForAllApps: false
        ) == .limited)
        #expect(PasteAccessPermission.protectionOverrideStatus(
            isProcessTrusted: false, isTrustedForAllApps: true
        ) == .notGranted)
        #expect(PasteAccessPermission.protectionOverrideStatus(
            isProcessTrusted: false, isTrustedForAllApps: false
        ) == .notGranted)
    }
}
