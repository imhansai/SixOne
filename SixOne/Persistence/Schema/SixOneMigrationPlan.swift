//  SixOneMigrationPlan.swift
//  SixOne
//  历史库迁移：V1 → V2 补缺失的派生快照；V2 → V8 各版仅增字段/索引，均交给轻量迁移（V2→V3 id 索引与缩略图版本、V3→V4 别名、…、V7→V8 置顶顺序）。

import Foundation
import SwiftData
import os

nonisolated enum SixOneMigrationPlan: SchemaMigrationPlan {
    private static let logger = AppLog.logger("Migration")

    static var schemas: [any VersionedSchema.Type] {
        [
            SixOneSchemaV1.self, SixOneSchemaV2.self, SixOneSchemaV3.self,
            SixOneSchemaV4.self, SixOneSchemaV5.self, SixOneSchemaV6.self,
            SixOneSchemaV7.self, SixOneSchemaV8.self,
        ]
    }

    static var stages: [MigrationStage] {
        [
            migrateV1toV2, migrateV2toV3, migrateV3toV4, migrateV4toV5, migrateV5toV6,
            migrateV6toV7, migrateV7toV8,
        ]
    }

    /// 结构迁移交给 SwiftData；这里只补缺失的派生快照，健康数据不逐行写，避免大库首启卡住。
    static let migrateV1toV2 = MigrationStage.custom(
        fromVersion: SixOneSchemaV1.self,
        toVersion: SixOneSchemaV2.self,
        willMigrate: nil,
        didMigrate: { context in
            backfillMissingSnapshots(in: context)
        }
    )

    /// V3 只加索引与可空字段；旧缩略图版本保持 nil，由列表惰性重算。
    static let migrateV2toV3 = MigrationStage.lightweight(
        fromVersion: SixOneSchemaV2.self,
        toVersion: SixOneSchemaV3.self
    )

    /// V4 只加可空别名；旧条目保持 nil，无需回填。
    static let migrateV3toV4 = MigrationStage.lightweight(
        fromVersion: SixOneSchemaV3.self,
        toVersion: SixOneSchemaV4.self
    )

    /// V5 只加可空分组归属与空分组表；旧条目保持未分组。
    static let migrateV4toV5 = MigrationStage.lightweight(
        fromVersion: SixOneSchemaV4.self,
        toVersion: SixOneSchemaV5.self
    )

    /// V6 只加带默认值的排序位置；旧分组同为 0。
    static let migrateV5toV6 = MigrationStage.lightweight(
        fromVersion: SixOneSchemaV5.self,
        toVersion: SixOneSchemaV6.self
    )

    /// V7 只加可空置顶时间与索引；旧条目保持未置顶。
    static let migrateV6toV7 = MigrationStage.lightweight(
        fromVersion: SixOneSchemaV6.self,
        toVersion: SixOneSchemaV7.self
    )

    /// V8 只加带默认值的置顶顺序；旧置顶同为 0，按置顶时间兜底。
    static let migrateV7toV8 = MigrationStage.lightweight(
        fromVersion: SixOneSchemaV7.self,
        toVersion: SixOneSchemaV8.self
    )

    private static func backfillMissingSnapshots(in context: ModelContext) {
        // 此阶段目标库为 V2，须显式取 V2 模型而非当前类型别名。
        var changed = false
        changed = backfillContentKeys(in: context) || changed
        changed = backfillSearchTexts(in: context) || changed
        changed = backfillFilePaths(in: context) || changed
        guard changed else { return }

        do {
            try context.save()
        } catch {
            logger.error("迁移后保存派生快照失败：\(error.localizedDescription, privacy: .public)")
        }
    }

    private static func backfillContentKeys(in context: ModelContext) -> Bool {
        var descriptor = FetchDescriptor<SixOneSchemaV2.ClipboardItem>(
            predicate: #Predicate { $0.contentKeySnapshot == nil }
        )
        descriptor.propertiesToFetch = [
            \.id, \.kindRaw, \.text, \.imageData, \.filePath, \.filePaths,
            \.colorData, \.contentKeySnapshot, \.contentKeyVersion,
        ]
        guard let items = try? context.fetch(descriptor), !items.isEmpty else { return false }
        for item in items {
            item.refreshContentKey()
        }
        logger.notice("迁移补齐 \(items.count, privacy: .public) 条旧条目的去重快照")
        return true
    }

    private static func backfillSearchTexts(in context: ModelContext) -> Bool {
        // 文件/图片本无 searchText；先按类型过滤，避免重写健康数据。
        var descriptor = FetchDescriptor<SixOneSchemaV2.ClipboardItem>(
            predicate: #Predicate { $0.searchText == nil }
        )
        descriptor.propertiesToFetch = [\.id, \.kindRaw, \.text, \.colorData, \.searchText]
        guard let items = try? context.fetch(descriptor), !items.isEmpty else { return false }

        var changed = 0
        for item in items {
            let before = item.searchText
            if item.kind == .text || item.kind == .link {
                item.refreshSearchText()
            } else if item.kind == .color {
                item.refreshColorSearchText()
            } else {
                continue
            }
            if item.searchText != before { changed += 1 }
        }
        guard changed > 0 else { return false }
        logger.notice("迁移补齐 \(changed, privacy: .public) 条旧条目的搜索快照")
        return true
    }

    private static func backfillFilePaths(in context: ModelContext) -> Bool {
        // 仅带路径条目需要路径快照；文本条目保持 nil。
        var descriptor = FetchDescriptor<SixOneSchemaV2.ClipboardItem>(
            predicate: #Predicate { $0.filePathsSearchText == nil && $0.filePath != nil }
        )
        descriptor.propertiesToFetch = [\.id, \.filePath, \.filePaths, \.filePathsSearchText]
        guard let items = try? context.fetch(descriptor), !items.isEmpty else { return false }
        for item in items {
            item.refreshFilePathsSearchText()
        }
        logger.notice("迁移补齐 \(items.count, privacy: .public) 条旧条目的路径快照")
        return true
    }
}
