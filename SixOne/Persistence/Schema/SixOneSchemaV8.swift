//  SixOneSchemaV8.swift
//  SixOne
//  当前模型（V8）：在 V7 上新增置顶区手动顺序（旧置顶按置顶时间排序）；改字段须从 V8 复制新版本。

import Foundation
import SwiftData

nonisolated enum SixOneSchemaV8: VersionedSchema {
    static var versionIdentifier: Schema.Version { Schema.Version(8, 0, 0) }

    static var models: [any PersistentModel.Type] { [ClipboardItem.self, ClipboardCollection.self] }

    /// `nonisolated` 供后台直接读；创建依赖有序 UUID 与 `Localizer`，少数成员标 `@MainActor`。
    @Model
    nonisolated final class ClipboardItem {
        /// 单列索引：`id` 按 id 取数、`recencyID` 倒序取窗、`lastActivityAt` 保留期裁剪、
        /// `contentKeySnapshot` 去重查询、`collectionID` 分组筛选、`pinnedAt` 置顶段取数；新增须随迁移落地。
        #Index<ClipboardItem>([
            \.id, \.recencyID, \.lastActivityAt, \.contentKeySnapshot, \.collectionID, \.pinnedAt,
        ])

        /// 稳定身份（UUIDv7）。
        var id: UUID
        /// 排序键（UUIDv7）：创建等于 id，触达时刷新。
        var recencyID: UUID
        var kindRaw: String
        var text: String?
        /// RTF 富文本；外部存储避免拖慢主表/WAL。
        @Attribute(.externalStorage) var attributedTextData: Data?
        /// 单行搜索快照：换行替换为空格，其余空白保留。
        var searchText: String?
        /// 位图原始数据；外部存储避免拖慢 WAL。
        @Attribute(.externalStorage) var imageData: Data?
        /// 列表缩略图，避免常驻原图。
        var thumbnailData: Data?
        /// 缩略图版本；nil/旧版本在列表显示时按当前尺寸重算。
        var thumbnailVersion: Int?
        /// 单路径列；多文件条目恒为 `filePaths.first`。
        var filePath: String?
        var filePaths: [String]?
        var securityScopeBookmark: Data?
        var securityScopeBookmarks: Data?
        /// 路径搜索快照：多文件以空格连接。
        var filePathsSearchText: String?
        var contentType: String?
        /// 归一 NSColor 归档，便于跨来源去重。
        var colorData: Data?
        var sourceAppBundleIdentifier: String?
        var sourceAppName: String?
        /// 首次捕获时间，之后不变。
        var firstCapturedAt: Date
        /// 最近触达时间；用于副标题与保留期裁剪。
        var lastActivityAt: Date
        /// 列表标题快照；nil 时现算，避免常驻超大正文。
        var titleSnapshot: String?
        /// 用户别名；非空时替换列表/预览标题并参与搜索，空白归一为 nil。
        var alias: String?
        /// 用户分组归属；nil 为未分组，仅参与筛选不参与排序。
        var collectionID: UUID?
        /// 去重 key 快照；供重复拷贝等值查询，空值不参与去重。
        var contentKeySnapshot: String?
        /// 去重 key 算法版本；nil 为 V1 旧数据，迁移时补算。
        var contentKeyVersion: Int?
        /// 置顶时间；nil 为未置顶，置顶段同 `pinOrder` 时按此倒序。
        var pinnedAt: Date?
        /// 置顶区手动顺序；升序，仅置顶条目有效。
        var pinOrder: Int = 0

        // MARK: - 初始化

        @MainActor
        init(
            kind: ClipboardItemKind,
            text: String? = nil,
            attributedTextData: Data? = nil,
            imageData: Data? = nil,
            thumbnailData: Data? = nil,
            filePath: String? = nil,
            filePaths: [String]? = nil,
            contentType: String? = nil,
            colorData: Data? = nil,
            sourceAppBundleIdentifier: String? = nil,
            sourceAppName: String? = nil,
            collectionID: UUID? = nil
        ) {
            let newID = OrderedUUID.make()
            self.id = newID
            self.recencyID = newID
            self.kindRaw = kind.rawValue
            self.text = text
            self.attributedTextData = attributedTextData
            self.searchText = nil
            self.imageData = imageData
            self.thumbnailData = thumbnailData
            // filePath 恒为首个文件。
            self.filePath = filePath ?? filePaths?.first
            self.filePaths = filePaths
            self.contentType = contentType
            self.colorData = colorData
            self.sourceAppBundleIdentifier = sourceAppBundleIdentifier
            self.sourceAppName = sourceAppName
            self.alias = nil
            self.collectionID = collectionID
            self.pinnedAt = nil
            self.pinOrder = 0
            let capturedAt = Date()
            self.firstCapturedAt = capturedAt
            self.lastActivityAt = capturedAt
            if kind == .text || kind == .link {
                refreshSearchText()
            } else if kind == .color {
                refreshColorSearchText()
            }
            refreshFilePathsSearchText()
        }

        // MARK: - 派生属性

        var kind: ClipboardItemKind {
            get { ClipboardItemKind(rawValue: kindRaw) ?? .text }
            set { kindRaw = newValue.rawValue }
        }

        /// 全部文件路径：多文件全部、单文件/图片一条，非文件为空。
        var allFilePaths: [String] {
            if let filePaths, !filePaths.isEmpty { return filePaths }
            return filePath.map { [$0] } ?? []
        }

        var fileCount: Int { allFilePaths.count }

        var colorHexString: String? {
            guard let colorData else { return nil }
            return PasteboardFormat.hexString(ofColorData: colorData)
        }

        // MARK: - 内容身份与去重

        /// 当前去重算法版本（独立于 schema）；改算法时递增，后台据此重算旧条目。
        static let currentContentKeyVersion = 2
        /// 当前缩略图版本；改尺寸/编码时递增，旧缩略图据此重算。
        static let currentThumbnailVersion = 2
        /// V2 缩略图版本（256px）；旧库迁移后保持 nil，列表见非当前版本惰性重算。
        static let legacyThumbnailVersion = 1
        /// 去重标识；文本哈希 SHA256，避免超大文本驻留内存。
        var contentKey: String {
            Self.contentKey(
                kind: kind,
                text: text,
                imageData: imageData,
                filePaths: allFilePaths,
                colorData: colorData
            )
        }

        static func contentKey(
            kind: ClipboardItemKind,
            text: String?,
            imageData: Data?,
            filePaths: [String],
            colorData: Data? = nil
        ) -> String {
            ContentFingerprint.key(
                kind: kind,
                text: text,
                imageData: imageData,
                filePaths: filePaths,
                colorData: colorData
            )
        }

        // MARK: - 标题与搜索快照

        /// 列表/提示标题：别名优先；文件组按当前语言现算，避免快照停留旧文案。
        @MainActor
        var displayTitle: String {
            if let alias = AliasNormalizer.displayable(alias) { return alias }
            if kind == .file, fileCount > 1 { return computeTitle() }
            if let titleSnapshot, !titleSnapshot.isEmpty {
                return titleSnapshot
            }
            return computeTitle()
        }

        @MainActor
        @discardableResult
        func refreshTitleSnapshot() -> String {
            let title = computeTitle()
            titleSnapshot = title
            return title
        }

        @discardableResult
        func refreshSearchText() -> String? {
            let normalized = SearchSnapshotter.normalized(text)
            searchText = normalized
            return normalized
        }

        @discardableResult
        func refreshColorSearchText() -> String? {
            searchText = colorHexString
            return searchText
        }

        /// 生成并写入去重快照；仅内容写入路径调用。
        @discardableResult
        func refreshContentKey() -> String {
            let key = contentKey
            contentKeySnapshot = key
            contentKeyVersion = Self.currentContentKeyVersion
            return key
        }

        @discardableResult
        func refreshFilePathsSearchText() -> String? {
            filePathsSearchText = SearchSnapshotter.filePaths(allFilePaths)
            return filePathsSearchText
        }

        static func normalizedSearchText(_ raw: String?) -> String? {
            SearchSnapshotter.normalized(raw)
        }

        static func normalizedAlias(_ raw: String?) -> String? {
            AliasNormalizer.normalized(raw)
        }

        // MARK: - 标题生成

        @MainActor
        private func computeTitle() -> String {
            ItemTitleFormatter.title(
                kind: kind,
                text: text,
                filePath: filePath,
                filePaths: allFilePaths,
                contentType: contentType,
                colorHex: colorHexString,
                lastActivityAt: lastActivityAt
            )
        }
    }

    /// 用户分组；条目通过 `collectionID` 单归属，不用 SwiftData 关系。
    @Model
    nonisolated final class ClipboardCollection {
        #Index<ClipboardCollection>([\.id], [\.name])

        var id: UUID
        var name: String
        var createdAt: Date
        /// 排序位置；旧库分组同为 0。
        var sortOrder: Int = 0

        init(
            id: UUID = UUID(),
            name: String,
            createdAt: Date = Date(),
            sortOrder: Int = 0
        ) {
            self.id = id
            self.name = name
            self.createdAt = createdAt
            self.sortOrder = sortOrder
        }
    }
}

/// 当前版本别名；升级 schema 时只改这里，勿改已冻结旧版本。
typealias ClipboardItem = SixOneSchemaV8.ClipboardItem
typealias ClipboardCollection = SixOneSchemaV8.ClipboardCollection
