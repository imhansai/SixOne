# SixOne

**简体中文 · [English](README.en.md)**

macOS 菜单栏剪贴板历史工具。按 `⌃⌘V`（默认）唤出浮层面板，浏览、搜索、预览、就地编辑并粘回历史条目。支持五类内容：**文本 / 图片 / 文件（含多文件组）/ 链接 / 颜色**。

- 菜单栏图标左键开关面板，右键打开菜单（剪贴板 / 设置… / 退出）。面板贴在唤出处：状态栏图标下方、指针处或屏幕居中。
- 原生搜索框：按正文、标题与文件路径过滤，输入经 200 ms 防抖后查询数据库；命中词在行标题中高亮，长文本把首个命中水平居中并在裁切侧淡出，标题快照未命中的正文命中按可见行读取前后文摘要，可在设置 → 通用关闭。搜索有结果时，行右键菜单提供「在历史记录中显示」（`⌘G`）：清空搜索并定位到该条目在最近一窗历史里的上下文位置，同时保持在视口里的同一行位置（条目需在最近 1000 条内）。
- 筛选：搜索框右侧筛选按钮打开系统 popover（原生箭头与定位），分「类型 / 来源 / 分组 / 日期」四区。四区均可多选，同一区内取并集。生效条件会铺在顶栏下方的筛选条上：点任意 chip 移除，只要有条件生效就显示「清除筛选」按钮；弹层统一由顶栏筛选按钮打开。来源较多时先显示前 8 个，与「更多」在三列网格里凑满三整行，可展开 / 收起，已选来源始终可见；内容按三列固定宽排布并常驻一条滚动条通道，超过高度上限后在弹层内滚动。有筛选生效时按钮变为实心；筛选跨收起 / 唤出保留，收起期间有新复制时默认唤出回到历史列表并清除筛选（可在设置 → 通用关闭）。来源候选只列最近一窗出现过的 App。
- 预览：文本（富文本、就地编辑、`⌘F` 查找）、图片（缩放 / 平移）、文件（图片 / 视频 / 网页 / PDF / 文本 / Quick Look）、多文件列表（组内按名称 / 路径筛选）、链接、颜色。文件与磁盘图片预览底部显示来源路径，可拖选片段或一键拷贝完整路径。
- 用户分组：在「更多操作 → 分组」里新建、按组重命名 / 删除；分组顺序按创建顺序，拖拽排序已移除。筛选弹层的分组区可选择多个分组；行右键菜单仍可把条目移到分组，或新建分组并直接移入。全部视图里，已分组条目的副标题会带一个很轻的分组名标记；移入成功且行仍留在当前视图时给短暂提示。分组筛选跨收起 / 唤出保留；若收起期间有新复制，唤出时同样回到历史列表并清除全部筛选。已分组条目与置顶一样不参与保留期与存储上限裁剪，清空历史时保留；删除分组后条目回到未分组，不再免清理。
- 条目动作：复制回剪贴板、粘贴进上一个应用（合成 `⌘V`）、分享、用默认应用打开 / 在访达中显示、移动到分组、置顶 / 取消置顶、删除、纯文本拷贝 / 粘贴（`⇧⌘C` / `⇧⌘V`）。上一个应用已退出或未回到前台时，只提示音并把内容留在剪贴板，不会粘进当前前台应用。
- 置顶：行右键菜单可置顶或取消置顶。置顶条目始终排在列表最前，新置顶排在最前，副标题带小图钉标记；置顶区内可在行右键菜单选「上移 / 下移」、用 `⌥↑` / `⌥↓` 调整顺序，或按住置顶行直接拖拽排序：拖动时源行只留空槽，其余置顶行随指针位置实时动画让位，松手按当前预览落位（筛选 / 搜索态按当前可见的置顶行移动；原位与未置顶区不接受放置，取消后源行动画回到原位；拖拽期间面板不收起）。搜索与四维筛选同样作用于置顶条目；复制命中置顶条目只刷新内容与时间，不改变置顶顺序。置顶不参与保留期与存储上限裁剪，清空历史时保留。
- 拖拽导出：任意历史行与多文件组预览里的文件行都可拖出到其他应用（文本含 RTF、图片、链接、颜色与文件沿用复制写回的粘贴板格式；文件组一项一个 URL，拖拽期间保持安全作用域；历史列表里的多文件组条目一次拖出整组，组预览里可按单个文件拖出）。拖出门外成功后该条目按一次使用触达并收起面板，不额外写回剪贴板、不抢回目标应用焦点；取消或拖回未置顶区不计使用。内容不可用（图片缺数据、文件都解析不到）时置顶行仍可只带内部类型排序，未置顶行不起拖。
- 设置：忽略应用、保留时长、存储上限、全局快捷键、开机自启、有新复制时回到历史列表、清空历史。语言跟随 macOS 的「按 App 语言」设置（系统设置 → 通用 → 语言与地区 → 应用程序），修改后重新打开 SixOne 生效。
- 面板会话：收起期间复制了新内容时，重新打开面板会退出之前的预览 / 编辑、清空搜索与筛选并回到历史列表顶部，方便直接看到刚复制的条目；该行为默认开启，可在 **设置 → 通用** 关闭，关闭后唤出恢复上次的界面与位置。没有新复制时始终恢复上次的预览、选中与滚动位置。

## 截图

一段录屏：唤出面板、打开预览、缩放图片、拷贝来源路径，再回到列表搜索：

![SixOne：唤出面板、预览并缩放图片、拷贝路径、搜索列表](docs/images/demo.gif)

| 面板 | 搜索 | 预览 | 设置 |
| --- | --- | --- | --- |
| <a href="docs/images/panel.jpg"><img src="docs/images/panel.jpg" alt="面板列表，含文本、图片与文件条目" width="180"></a> | <a href="docs/images/panel-search.jpg"><img src="docs/images/panel-search.jpg" alt="搜索框过滤列表" width="180"></a> | <a href="docs/images/preview.jpg"><img src="docs/images/preview.jpg" alt="面板内的图片预览" width="180"></a> | <a href="docs/images/settings.jpg"><img src="docs/images/settings.jpg" alt="设置窗口：通用面板，含开机启动、语言与粘贴权限" width="180"></a> |

## 项目状态

**1.0.0，源码发布。** 不提供预编译包。库已版本化（当前 schema **V8**），由 `SixOneMigrationPlan` 打开；从 V1 升级会原地迁移，改 schema 不再需要清空历史。迁移单向：回退旧版本前先备份库文件。

**非目标：** 云同步、账号体系、多设备历史、iOS 客户端、自动更新。SixOne 只在本机、只服务单台 Mac。

## 环境要求

- **macOS 27 或更高，Apple 芯片。** 部署目标 27.0（筛选查询使用系统的 `Predicate(all:)` / `Predicate(any:)` 组合；Liquid Glass 本身从 26 起可用），文档命令指定 `arm64`。
- 验证组合：**Xcode 27.1（27A9275）+ Swift 6.4**；其他带 ≥ 27 SDK 的 Xcode 未经验证。
- 命令行构建不需要开发证书（`CODE_SIGNING_ALLOWED=NO`）；Xcode 构建请把 `DEVELOPMENT_TEAM` 改成自己的团队。

## 隐私与数据

完整规则见 **[PRIVACY.md](PRIVACY.md)**。要点：

- **数据只在本机。** 无遥测、账号、云同步、自动更新或第三方 SDK。库位于 `~/Library/Application Support/SixOne/SixOne.store`（签名后位于沙盒容器内）。
- **默认情况下，两道过滤都在读取剪贴板字节之前完成：** 密码管理器写入的「不要记录」标记，以及来源应用忽略列表（默认忽略「密码」与「钥匙串访问」）。标记判定才是关键，见 PRIVACY.md §1。
- **通用剪贴板默认忽略。** 在 **设置 → 隐私 → 通用剪贴板** 开启「记录通用剪贴板」后，iPhone/iPad 上复制的内容才会被读取并写入历史；读取会触发从设备的传输。
- **除容器权限与 FileVault 外不额外加密。**
- **唯一能联网的是 HTML 预览，且已围栏：** 不执行内容脚本、不允许离开本地文件，外传通道（`document`、`script`、`raw`、`popup`）全部阻断。远程图片与样式有意放行，代价是远程请求会暴露你的 IP。
- **“系统与App保护覆盖”权限只用于一件事：** 向唤出面板前的应用合成一次 `⌘V`；macOS 27.3 之前对应“辅助功能”。

## 键盘快捷键

| 动作 | 按键 |
| --- | --- |
| 唤出 / 收起面板 | `⌃⌘V`（可在设置中修改） |
| 搜索 | `⌥⌘F`（列表内 `⌘F` 也可）；`Esc` 清空，再按离开输入框 |
| 移动选中 | `↑` / `↓`（未选中时 `↓` 落首行、`↑` 不动）；`⌘↑` / `⌘↓` 跳到窗口内最新 / 最旧 |
| 回到搜索框 | 在第一行按 `↑` |
| 粘贴进上一个应用 | `Return` 或 `⌘V` |
| 快速粘贴可见行 | 按住 `⌘` 显示编号，按 `⌘1`…`⌘9` 粘贴完整可见行（多文件组总览粘贴组内文件；外层列表加 `⇧` 为纯文本） |
| 复制回剪贴板 | `⌘C` |
| 保存编辑 | `⌘S`（仅编辑态，保存后继续编辑；`Return` 仍换行） |
| 拷贝 / 粘贴为纯文本 | `⇧⌘C` / `⇧⌘V` |
| 开关预览 | `Space` |
| 预览中切换条目 | `↑` / `↓`（多文件组只能从列表打开，切到组时停在当前条目并提示） |
| 文件组列表 | `↑` / `↓` 只在组内移动；首行 `↑` 回到筛选框，末行 `↓` 停住；`⌘↑` / `⌘↓` 跳组内首 / 末项；`Space` 预览选中文件，`Esc` 关闭组预览 |
| 组内文件预览 | `↑` / `↓` 切换文件；`⌘↑` / `⌘↓` 跳组内首 / 末项；`Space` / `Esc` / `×` 回到组列表 |
| 筛选组内文件 | 列表顶栏筛选框（`⌘F` 聚焦；`Esc` 先清空、再退出） |
| 删除选中条目 | `⌫` / `⌘⌫` / `⌦`（会先确认） |
| 打开 / 在访达中显示 | `⌘O` / `⇧⌘R` |
| 取消编辑、关预览、再收面板 | `Esc`（分层：筛选弹层 → 查找栏 → 取消编辑并恢复原文 → 关闭预览 → 收起面板；有改动会先确认） |
| 筛选 | 搜索框右侧筛选按钮；聚焦时 `Space` / `Return` 开合，`Esc` 先关弹层再收面板 |
| 循环搜索框 / 筛选 / 更多操作 / 列表 | `Tab` / `⇧Tab`（`Control+Tab` / `Control+Shift+Tab` 同） |
| 收面板 / 退出 / 设置 | `⌘W` / `⌘Q` / `⌘,`（编辑态先取消编辑，有改动会确认；再按一次才执行） |

面板维护自己的 Tab 循环（AppKit 控件与列表混排没有可用的系统 key view loop）：完整键盘访问开启时走「搜索框 → 筛选 → 更多操作 → 列表」，关闭时只走「搜索框 ↔ 列表」，与系统默认一致。主菜单不显示，只作为快捷键命令表；菜单不可用时由窗口级 fallback 按 key equivalent 找到同一菜单项、重跑校验后再发送 action。

## 快速开始

```bash
# 构建（无签名，不需要开发证书）
xcodebuild build -project SixOne.xcodeproj -scheme SixOne \
  -destination 'platform=macOS,arch=arm64' -derivedDataPath build \
  CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO CODE_SIGN_IDENTITY=""

# 单元测试
xcodebuild test -project SixOne.xcodeproj -scheme SixOne \
  -destination 'platform=macOS,arch=arm64' -derivedDataPath build \
  CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO CODE_SIGN_IDENTITY=""

# 运行 —— 必须在构建之后：build/ 被 gitignore，新克隆里并不存在
open build/Build/Products/Debug/SixOne.app
```

工程处于 Swift 6 语言模式（`SWIFT_DEFAULT_ACTOR_ISOLATION = MainActor`），使用了 `NSGlassEffectView` 等较新的 API。测试会真正拉起 XCTest 宿主（`TEST_HOST` 为 `SixOne.app`），需要正常的窗口会话与 pty；在容器或受限沙盒里执行 `test` 会在进程启动阶段失败，构建不受影响。

## 首次运行

**`open …` 之后看起来什么都没发生 —— 这是正常的。** SixOne 是菜单栏应用（运行时切到 accessory 激活策略），没有 Dock 图标也没有窗口。请看菜单栏里的剪贴板图标，或直接按 `⌃⌘V`。

第一次按 `Return`（或双击）往别的应用粘贴时，需要授权：

- **macOS 27.3 及以上：** 系统设置 → 隐私与安全性 → **系统与App保护覆盖** → 点 `+` 添加 SixOne → 选择“覆盖系统保护”（不是“选取App”）并确认系统警告与密码。仅“选取App”时无法模拟 `⌘V`；已受限时可在条目中开启“控制整台 Mac 和所有 App”，或移除后重新添加。
- **更早系统：** 系统设置 → 隐私与安全性 → 辅助功能 → 勾选 SixOne。

未授权或仅受限时面板会明确提示，不会静默失败。

上面的命令行构建产物无签名、**也不带沙盒**：`CODE_SIGNING_ALLOWED=NO` 会一并丢掉 entitlements（包括 App Sandbox），库文件落在用户级 Application Support 目录而不是容器内。需要沙盒配置请用 Xcode 构建并运行（⌘R）。

## 架构

代码按「谁依赖谁」单向分层：入口层（`SixOneApp` / `AppDelegate` / `AppComposition` / `PanelAssembly`）接起 UI（`UI/`、`Views/`），UI 之下是 Managers（`Managers/`），再往下是剪贴板与持久化层，通用件收在 `Support/`。`AppComposition` 是组合根，建出数据层、面板与全局快捷键并接线，因此可脱离 `NSApplication` 测试。

数据单向流动，只走 `ClipboardHistoryEventBus`：粘贴板变化在后台解析、去重、入库后广播，`HistoryListStore` 按发布顺序增量刷新。新增条目按 id 取单行插入窗口头部；读历史走后台 actor 上的 `ClipboardHistoryRepository`，只回传轻量 `HistoryRow`，大字段不进列表内存；写走主 context。界面动作（拷贝、粘贴、保存编辑、删除、清空）都经同一条总线回灌。

原先的巨型类型已按职责拆分：`ClipboardManager` 是捕获、历史写入、粘贴板回写、文件访问与缩略图的统一门面；`ClipboardPanelController` 把窗口生命周期、条目动作、编辑会话与按键执行分别交给 `PanelWindowLifecycle`、`PanelItemActions`、`PanelEditingSession`、`PanelKeyActionExecutor`。两个列表共用 `ListTableCoordinator` / `ListTableScaffold`，列表会话规则集中在 `HistoryListCoordinator`，视图只负责渲染与转发回调；`Preferences` 是唯一的设置 / 存储门面。

**注释刻意写得短**：只记录仍然成立的约束，不写历史。测试是可执行的契约 —— 改非显然的规则前，先读对应类型和它的测试。

## 改代码时先看这里

| 要改什么 | 落点 |
| --- | --- |
| 加 / 改一个按键分支 | `PanelKeyRouter`（窗口 pre-dispatch）+ `PanelKeyActionExecutor`；条目动作在 `PanelItemActions`，编辑与 Esc 在 `PanelEditingSession`。测试：`PanelKeyRouterTests` / `PanelWindowKeyHandlingTests` / `MenuKeyEquivalentIndexTests` |
| 加 / 改一个带菜单或快捷键的面板命令 | `PanelMenuCommand`（可用性）+ `PanelMenuCommandTable`（selector / 标题 / 键位）+ `MainMenuBuilder.makeMainMenu` 的单份常驻菜单树；模式切换只改菜单项可见性，入口是 `AppMainMenuController`。测试：`PanelMenuCommandTableTests` / `MainMenuBuilderTests` / `MenuKeyEquivalentIndexTests` |
| 加一条「该不该收起面板」的规则 | `PanelFocusPolicy` + `PanelFocusPolicyTests` |
| 动面板激活 / 预览捏合手势 / 状态栏点击 | 手势只投递给激活的应用：唤出时设为 key 与 main，收起时把设置窗口摘出 key/main 候选；见 `PanelWindowLifecycle` 与 `SettingsWindowController` |
| 改设置窗口的激活 / Dock 图标 | `AppActivationPolicy`（常规身份按窗口登记，最后一个离场才回 `.accessory`；窗口先前移成为 key，再激活）+ `SettingsWindowController.showSettings` / `windowWillClose` + `AppDelegate.openSettings`（收起面板并把激活交还唤出前的应用，等应用退出激活后再显示设置窗口）；Dock / Finder 重开走 `applicationShouldHandleReopen`。做法参考 Shottr |
| 改搜索词管道（防抖 / 清空 / 对齐） | `PanelSearchSession` + `PanelSearchSessionTests`；顶栏只交入「输入变了」 |
| 改筛选（类型 / 来源 / 分组 / 日期） | `HistoryQuery` + `HistoryFilter`、`HistoryListStore`、`ClipboardHistoryPredicate`（每维单独谓词再合取；可空来源列不能走 IN，逐来源等值取并集；仓库取窗与「在历史记录中显示」的名次统计共用同一口径）+ `HistoryFilterPopover` / `ClipboardTopBar`（来源折叠在 `FilterSourceListLayout`，候选由 `FilterSourceCatalog` 在面板唤出时预热）。来源候选走 `sourceApplications(limit:)`，只覆盖最近一窗。弹层挂在筛选按钮上，用系统 popover；内容为三列固定宽网格，超过 480pt 高度上限后在弹层内滚动。系统 popover 会短暂成为 key：`PanelFocusPolicy.isFilterPopoverPresented` 阻止面板误收，关闭时 `ClipboardPanelController.panelDidDismissFilterPopover` 按鼠标是否在面板内决定收回 key 或收起。测试：`HistoryFilterTests` / `HistoryListFilterTests` / `HistoryFilterPopoverTests` / `ActiveFilterBarTests` / `PanelFocusPolicyTests` / `ClipboardHistoryRepositoryTests` / `PanelKeyRouterTests` |
| 改用户分组的筛选 / 新建 / 归属 / 管理 | `HistoryQuery` + `CollectionFilter`、`HistoryListStore`、`CollectionListStore` + `ActiveFilterBar` / `HistoryFilterPopover` / `ClipboardTopBar` / `RowMenuBuilder` / `CollectionEditor`；分组的新建 / 重命名 / 删除入口在顶栏「更多操作 → 分组」。行副标题的分组标记在 `RowCollectionMarker`；收起期间有新复制且设置开启时由 `HistoryListStore.onNewContentWhileHidden` + `PanelSearchSession.resetToHistoryList` 在隐藏期即时复位并预取，唤出时 `PanelWindowLifecycle` 等数据落定再上屏。测试：`HistoryListCollectionFilterTests` / `CollectionListStoreTests` / `ActiveFilterBarTests` / `HistoryFilterPopoverTests` / `RowMenuBuilderTests` / `ClipboardCollectionTests` |
| 改活跃筛选条的横向滚动 | `HorizontalScrollBridge`（纵向滚轮转横向，经 SwiftUI `ScrollPosition`）+ `ActiveFilterBar`；测试：`ActiveFilterBarTests` |
| 加一个右键菜单项 | `ItemCommand`（标题、快捷键、布局）+ `ItemCommandTests`，动作落在 `RowMenuBuilder` / `FileGroupMenuBuilder` |
| 加一个视图侧动作（复制、保存编辑、复制文字） | 经 `PanelContext.copyItem` / `copyText` / `saveEditedText` 发意图，落到 `PanelActionHandler`；不要在视图里调 `ClipboardManager` 的写方法 |
| 加一个设置项 | 在 `Preferences` 加类型化访问器，再改 `SettingsStore` 与对应面板（`Views/Settings/*SettingsView.swift`） |
| 改全局快捷键（注册 / 按键事件） | `HotKeyManager` + `HotKeyRegistering`（注册，会失败）/ `HotKeyEventMonitoring`（按键分发）+ `HotKeyManagerTests` |
| 加 / 改一个模型字段 | 从当前版本的 `Persistence/Schema/SixOneSchemaV8.swift` 复制出新的 `SixOneSchemaV<N>`（不改已冻结版本），在 `SixOneMigrationPlan` 加 `MigrationStage`，再把 `ClipboardItem` 类型别名指向新版本。测试：`SchemaMigrationTests` / `SchemaIndexTests` |
| 改置顶 / 列表顶部区段 | `ClipboardItem.pinnedAt` / `pinOrder` + `ClipboardHistoryPredicate`（`PinnedScope`）、`ClipboardHistoryRepository.window`（置顶段 + 未置顶窗口）、`HistoryListStore.pinnedRowCount`（插入 / 触达 / 删除补位的边界）、`HistoryMaintenance`（置顶与已分组豁免裁剪与清空）、`ClipboardHistoryWriter.swapPinnedOrder` / `movePinned`、`ItemCommand.pin` / `.movePinUp` / `.movePinDown` + `RowMenuBuilder` / `ClipboardRowView` / `PanelKeyRouter` / `PanelItemActions`、`HistoryDropPolicy` / `HistoryDragPreview` / `HistoryDragSession` / `HistoryDragPasteboardBuilder` / `HistoryDragSourceMatcher` / `HistoryDropTargetView` / `ClipboardPasteContentBuilder` / `PanelDragEndEffects` / `PanelFocusPolicy.isDragging`。测试：`ClipboardHistoryRepositoryTests` / `HistoryListRefreshTests` / `HistoryRetentionTests` / `StorageBudgetTests` / `RowMenuBuilderTests` / `ItemCommandTests` / `PanelKeyRouterTests` / `SchemaMigrationTests` / `HistoryDropPolicyTests` / `HistoryDragPreviewTests` / `HistoryDragTests` / `HistoryListPreviewMoveTests` / `ClipboardPasteContentTests` |
| 动取数路径 | 先分清「要整条」还是「只要身份 / 路径」：`ClipboardManager.fetchFullItem` / `fetchLightItem`；列表取窗走后台 actor 上的 `ClipboardHistoryRepository.latest` |
| 改库文件位置或「打不开就改名备份、再建新库」的兜底 | `AppModelContainer` + `历史库位置与兜底` 用例。库必须保留自己的文件名，兜底只允许动 `SixOne.store` 及其外部存储目录 `.SixOne_SUPPORT` |
| 改「事后怎么找回文件」（移动 / 改名 / 重启后） | `SecurityScopedFileAccess`：bookmark 优先、原始路径兜底，一次复制最多固化 100 个 bookmark；解析到过期 bookmark 时重取并回写。用例：`ItemOpenabilityTests` / `PreviewLauncherTests` / `FileGroupPreviewModelTests` / `BookmarkRefreshTests` |
| 改预览顶栏 / 打开方式菜单 | `PreviewHeaderModel`、`PreviewHeaderView` / `PreviewGroupHeaderView`、`PreviewOpenWithMenu`、`PreviewDetailView` |
| 改预览元数据 / 副标题 | `PreviewMetadataModel`（解码、stat、文本统计）、`PreviewSubtitle`（纯格式化） |
| 改「什么算不要记录」 | `PasteboardSnapshot.doNotRecordTypes` + `ClipboardCaptureTests`；判定必须留在读内容**之前**，并与快照共用同一次 `pasteboardItems` 读取 |
| 动「粘贴进别的应用」 | `PanelPasteFlow` + `PanelPasteEnvironment`；`⌘V` 事件必须在碰剪贴板**之前**确认建得出来。测试：`PanelPasteFlowTests` |
| 动排序键 / 触碰 `recencyID` | `OrderedUUID` + `OrderedUUIDTests`；生成顺序必须与比较顺序一致 |
| 改文本文件编码判定 | `TextFileReader`（BOM → UTF-8 → GB18030 → Latin-1）+ `TextFileReaderTests` |
| 改列表选中移动 / 预览跟随 | `PanelSelectionCursor`（切预览失败要回滚）+ `PanelSelectionCursorTests` |
| 改列表会话协调（选中 / 预览关闭 / 揭示 / 复制反馈） | `HistoryListCoordinator` + `HistoryListCoordinatorTests` |
| 动列表容器 / 滚动 / 可见区 | `ListTableCoordinator` / `ListTableScaffold`；共用积木在 `ListRowPrimitives` / `HistoryListScrollGeometry` / `ListRowShell`；拖拽落点层与边缘自动滚动在 `HistoryDropTargetView`。测试：`ClipboardVisibleRangeTests` / `HistoryListScrollTests` 等 |
| 改文件组预览（条目 / 行 / 菜单 / 拖出） | `FileGroupEntry`、`FileGroupRowView`、`FileGroupMenuBuilder`、`GroupFileListView`、`GroupListTableView`（拖拽源）。测试：`FileGroupMenuBuilderTests` / `GroupPreviewNavigationTests` / `GroupFileDragTests` |
| 动分享 | `PanelSharing`；面板侧只交入锚点与「收起面板」 |
| 改装配（谁接谁） | `AppComposition` / `PanelAssembly` + `AppCompositionTests` |
| 加一条本地化文案 | 代码里用 `Localizer.string(...)` / `LocalizedStringKey`，词条进 `Localizable.xcstrings`（英文为源语言，补 `zh-Hans`） |
| 改 tooltip / 悬停名称 | `.appTooltip`（`TooltipAnchor`）+ `TooltipPresenter`，测试 `TooltipPresenterTests` |
| 改行级无障碍文案 | `RowAccessibility.label` + `ListRowShell`；纯图标控件补 label / `accessibilityHidden`。测试：`RowAccessibilityTests` |
| 改短暂反馈的时长 / 取消 | `TransientFeedback`（新调度取消旧调度）+ `PanelTiming`。测试：`TransientFeedbackTests` |

## 测试

单测目标 `SixOneTests`，用 [swift-testing](https://github.com/apple/swift-testing) 编写；命令见 **快速开始**。约 949 项用例、142 个 suite，14 秒左右跑完。测试宿主与真实应用同进程（`TEST_HOST` = `SixOne.app`），`AppDelegate.isRunningUnitTests` 会切到内存库并跳过监控、快捷键与状态栏；`TestHostTests` 是哨兵。

系统资源一律用 `SixOneTests/Support/` 下的替身：`FakePasteboard`、`InMemorySettingsStorage`、`FakeHotKeyEventMonitor`、`FakeHistoryRepository`、`OffscreenHost` / `TestPanel`、`TemporaryFiles`、`Wait`。性能基准（`HistoryBenchmarkTests` / `MigrationBenchmarkTests`）只有在仓库根存在 `.benchmark-history` 或 `/tmp/sixone-benchmark` 时才跑，跑完请删掉开关文件。

## 参与贡献

欢迎贡献。构建与测试命令见 **快速开始**，「改代码时先看这里」是找文件最快的入口。

### 隐私不变量 —— 不要破坏

每条都源自一次具体故障。削弱其中任何一条，都必须写明理由并论证它依然成立。

1. **「不要记录」标记必须在读取剪贴板内容之前判定**（`PasteboardSnapshot.doNotRecordTypes`；`readRecordableSnapshot` 用同一次 `pasteboardItems` 读取完成判定与快照）。来源应用忽略列表替代不了这一道 —— 前台应用并不总是写剪贴板的那个应用。
2. **库文件保留专属文件名。** `AppModelContainer` 绝不回落到 SwiftData 默认的 `default.store`；「打不开 → 改名备份再新建」只允许动 `SixOne.store` 及 `.SixOne_SUPPORT`。
3. **HTML 预览保持围栏。** 不执行内容脚本、不允许离开本地文件，外传通道保持阻断；远程图片 / 样式 / 字体有意放行 —— 改这条规则前先看 [PRIVACY.md](PRIVACY.md) §3。
4. **粘贴链路必须在改变任何东西之前失败。** 先确认 `⌘V` 事件建得出来，之后才写剪贴板、才收起面板。
5. **日志保持默认隐私级别。** 绝不把剪贴板正文或文件路径以 `privacy: .public` 插进 `os.Logger`。

### 约定

- **语言。** `README` / `PRIVACY` 以简体中文为默认（`README.md` / `PRIVACY.md`），英文版同步在 `README.en.md` / `PRIVACY.en.md`。代码注释、`@Suite` / `@Test` 显示名与提交信息用中文。
- **键盘判定保持纯函数。** `PanelKeyRouter.route(_:context:)` 与 `PanelFocusPolicy.shouldHide(_:)` 只接收快照、返回一个值，从不碰窗口。
- **新增用户可见文案**走 `Localizer.string(...)` 或 `LocalizedStringKey`，并补进 `Localizable.xcstrings` 的 `zh-Hans`。`LocalizationCoverageTests` 能抓出缺失条目。
- **测试绝不碰真实系统**，等待用 `Wait.until` 轮询而不是 `sleep`。

安全或隐私问题请走 GitHub 私下上报（**Security** → *Report a vulnerability*），不要开公开 issue。详见 [PRIVACY.md](PRIVACY.md) §7。

## 致谢

测试用 [swift-testing](https://github.com/apple/swift-testing)（Apache-2.0 with Swift Runtime Library Exception）。其余全部是 Apple 自带框架：AppKit、SwiftUI、SwiftData、WebKit、Quick Look、ServiceManagement。

设置窗口「打开时临时成为常规应用、关闭恢复菜单栏应用」的做法参考了 [Shottr](https://shottr.cc/)。

## License

[MIT](LICENSE).
