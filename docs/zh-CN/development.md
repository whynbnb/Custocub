# 开发说明

## 环境要求

- macOS 15 或更高版本
- 带 Swift 6 和 macOS 15 SDK 的 Xcode
- 修改 `project.yml` 时需要 [XcodeGen](https://github.com/yonaskolb/XcodeGen)
- 只有测试 Homebrew 功能时才需要 Homebrew 7.0+

## 构建

打开已生成的项目：

```bash
open Custocub.xcodeproj
```

选择 `Custocub` scheme 运行。

命令行构建：

```bash
xcodebuild -project Custocub.xcodeproj \
  -scheme Custocub \
  -configuration Debug \
  -derivedDataPath build/DerivedData \
  CODE_SIGNING_ALLOWED=NO build
```

修改 `project.yml` 后重新生成工程：

```bash
xcodegen generate
```

## 回归检查

在装有 Xcode 的 macOS 上运行 `bash Tests/run.sh`。检查使用临时快照和本地子进程样例，无需 Homebrew。GitHub Actions 还会构建 arm64 和 x86_64 两种架构。

## 版本号

版本号在 `project.yml` 中维护：

```yaml
MARKETING_VERSION: "1.8"
CURRENT_PROJECT_VERSION: "9"
```

- `MARKETING_VERSION` 是用户看到的版本号。
- `CURRENT_PROJECT_VERSION` 是构建号。
- Bundle ID：`me.whynbnb.Custocub`
- 应用目标为 macOS 15，Swift 6 严格并发。

## 应用图标

图标完全由代码绘制。重新生成全部 macOS 尺寸：

```bash
swift Tools/GenerateAppIcon.swift
```

脚本会把完整的 AppIcon 图片写入 `Custocub/Resources/Assets.xcassets/AppIcon.appiconset`。图形放在标准 macOS 圆角方形内，带透明边距和柔和阴影，因此在 Dock、访达和应用内显示一致。

## 工程结构

```text
Custocub/
├─ App/
│  ├─ CustocubApp.swift           # 入口、菜单命令、退出处理
│  ├─ CustocubStore.swift         # 扫描、快照、展示框、选择、搜索
│  ├─ BrewStore.swift             # Homebrew 清单、快照、目录、命令
│  ├─ AppPreferences.swift        # 常量、语言、外观、名称显示
│  ├─ BrewProxySettings.swift     # Homebrew 代理配置
│  ├─ Localization.swift          # 运行时中英文切换
│  ├─ TerminationCoordinator.swift# 保存等待协调
│  └─ WorkspaceLayout.swift       # 侧边栏/窗口/详情宽度记忆
├─ Models/
│  ├─ AppSource.swift             # 来源和平台枚举
│  ├─ AppRecord.swift             # 应用记录、本地化名称、排序键
│  ├─ AppSnapshot.swift           # 应用快照和 Cask 列表
│  ├─ AppChange.swift             # 快照对比和 Markdown 报告
│  ├─ GalleryItem.swift           # 展示框条目
│  ├─ AppCollection.swift         # 收藏和合集
│  ├─ AppIconHistory.swift        # 快照派生的图标历史条目
│  ├─ AppStory.swift              # 应用档案
│  ├─ BrewPackage.swift           # Formula/Cask 记录、标签、Cask 快照条目
│  ├─ BrewVersion.swift           # Homebrew 版本解析和最低版本检查
│  ├─ BrewCatalog.swift           # 探索条目、下载量、查询
│  ├─ BrewSnapshot.swift          # Homebrew 快照和 Brewfile 构建
│  └─ BrewUpgradePolicy.swift     # 标准 / 非贪婪 / 贪婪
├─ Services/
│  ├─ AppScanner.swift            # 目录发现、Info.plist、来源识别
│  ├─ AppNameLocalizer.swift      # InfoPlist.loctable / InfoPlist.strings
│  ├─ HomebrewIndex.swift         # Caskroom 索引
│  ├─ SteamDetector.swift         # Steam 快捷方式和库
│  ├─ JetBrainsToolboxIndex.swift # Toolbox 安装位置
│  ├─ MachOReader.swift           # Mach-O 架构解析
│  ├─ DirectorySize.swift         # 应用体积测量
│  ├─ SizeCache.swift             # 持久化体积缓存
│  ├─ IconProvider.swift          # 图标加载、预取、192px PNG
│  ├─ SnapshotRepository.swift    # 快照持久化和派生缓存
│  ├─ SnapshotIconStore.swift     # 快照图标侧车和指纹
│  ├─ InventoryReport.swift       # HTML、PDF、CSV 报告
│  ├─ ChildProcessRegistry.swift  # 退出时结束子进程
│  ├─ SwiftLensIntegration.swift  # SwiftLens 检测和打开文件
│  ├─ BrewService.swift           # brew 发现、流式执行、JSON 清单
│  ├─ BrewSnapshotRepository.swift# Homebrew 快照持久化
│  ├─ BrewCleanupService.swift    # 清理分析
│  ├─ BrewHealthService.swift     # brew config / doctor 解析
│  ├─ BrewServicesService.swift   # brew services 解析
│  ├─ BrewCatalogService.swift    # 探索下载、缓存、解码
│  └─ GitProxyService.swift       # 只读 Git 代理检查
├─ Views/
│  ├─ ContentView.swift
│  ├─ SidebarView.swift
│  ├─ AppListView.swift
│  ├─ GalleryView.swift
│  ├─ AppDetailView.swift
│  ├─ ComparisonView.swift
│  ├─ SettingsView.swift
│  ├─ AppStoryView.swift          # 应用档案
│  ├─ AppShareCard.swift          # 1200×760 PNG 分享卡片
│  ├─ IconHistoryView.swift       # 图标历史窗口和列表
│  ├─ InsightsView.swift          # 只读洞察
│  ├─ CommandPaletteView.swift    # ⌘K 命令面板
│  ├─ GalleryPresentationView.swift # 展示模式窗口
│  ├─ HomebrewView.swift          # Homebrew 外壳和包列表
│  ├─ BrewSnapshotListView.swift  # Homebrew 快照和 Brewfile 导出
│  ├─ BrewComparisonView.swift    # Homebrew 快照对比
│  ├─ BrewPackageDetailView.swift # Formula/Cask 详情和命令
│  ├─ BrewConsoleView.swift       # 实时命令日志
│  ├─ BrewCleanupView.swift       # 清理分析和操作
│  ├─ BrewHealthView.swift        # 配置与诊断
│  ├─ BrewServicesView.swift      # 后台服务
│  ├─ BrewExploreView.swift       # 完整目录浏览和搜索
│  ├─ BrewUpgradeView.swift       # 可更新列表和升级
│  ├─ BrewCatalogDetailView.swift # 探索条目详情
│  ├─ Components.swift
│  └─ FileActions.swift
└─ Resources/
   ├─ Assets.xcassets
   ├─ en.lproj/Localizable.strings
   └─ zh-Hans.lproj/Localizable.strings
```

## 本地化

- 所有用户可见文字都要通过 `L.t(...)` 或 `LocalizedStringKey`。
- 每个键都要同时加入 `Resources/en.lproj/Localizable.strings` 和 `Resources/zh-Hans.lproj/Localizable.strings`，两个文件的键集合应保持一致。
- 语言切换是即时的：`LocalizationBundle` 切换当前语言后界面会立即重绘，无需重启。
- 应用名称与界面文案分开处理。`AppNameLocalizer` 读取 `InfoPlist.loctable` 和 `<语言>.lproj/InfoPlist.strings`，显示方式保存在 `appNameStyle`。

## 快照数据

- `Snapshots/<UUID>.json` 是不可变的源数据，不要原地重写或迁移。
- `SnapshotCache` 是可丢弃的派生缓存。格式变化时提升 `SnapshotRepository.cacheVersion`，让旧缓存重建。
- 快照图标以侧车 PNG 写入 `SnapshotCache/Icons`。
- 保持 192px 的快照图标尺寸；降低会损害展示框和分享卡片效果。
- 所有写入都使用原子写入。

## 设计约定

- 应用列表保持原生 SwiftUI `Table`，不要换成自定义网格。
- 快照保持不可变；只有派生数据可以丢弃。
- 设置使用独立的标准窗口，用 **⌘,** 打开。
- 进入列表页时不自动选中第一项，侧边栏保持高亮。
- 侧边栏顺序为 **应用**、**Homebrew**、**来源**、**合集**。
- 详情面板默认收起，并记住宽度。
- 所有子进程都要通过 `ChildProcessRegistry` 登记，确保退出后没有后台命令残留。
- 优先使用系统外观和全局强调色，不要硬编码颜色。
