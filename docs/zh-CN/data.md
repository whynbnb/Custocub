# 数据、性能与隐私

Custocub 把自己的数据放在 `~/Library/Application Support/Custocub`。应用没有开启沙盒，但只会读取应用目录，并写入自己的 Application Support 文件。

## 数据位置

| 路径 | 内容 |
| --- | --- |
| `Snapshots/<UUID>.json` | 应用快照，不可变的源数据 |
| `Snapshots/Metadata/<UUID>.json` | 保存后修改的快照名称和备注 |
| `BrewSnapshots/<UUID>.json` | Homebrew Formula + Cask 快照 |
| `BrewSnapshots/Metadata/<UUID>.json` | 保存后修改的 Homebrew 快照名称和备注 |
| `collections.json` | 收藏和自定义合集 |
| `size-cache.json` | 应用体积缓存 |
| `SnapshotCache/` | 派生快照缓存（可重建） |
| `SnapshotCache/Icons/` | 快照图标的侧车 PNG |
| `BrewCatalog/` | 探索目录、下载量缓存、本地首次收录索引和 Tap 发现缓存 |

所有 JSON 都使用原子写入。崩溃或强制退出不会留下写了一半的快照。

## 快照与派生缓存

- 重命名或修改备注只写入小型元数据文件。导出 JSON 仍包含当前名称、备注以及原始应用清单和图标。
- 原始快照 JSON 保留完整图标数据，因此可以单独携带和迁移。
- 启动时 Custocub 会读取 `SnapshotCache` 中的轻量副本。副本去掉 PNG 数据，只保留图标指纹和侧车位置；卡片、对比、应用档案或分享卡片真正显示图标时才读取像素。
- 缓存可以随时删除。删除 `SnapshotCache` 只会在下次启动时触发重建。
- 缓存格式带版本号。升级 Custocub 后可能重建一次，之后继续复用。
- 快照页面会提示无法读取的文件，其他快照仍可加载。缓存写入失败时会回退为本次会话使用完整快照数据。

快照图标保持 192px 分辨率是刻意设计，不应降低。

## 缓存

**体积缓存**（`size-cache.json`）

- 应用的更新或安装日期变化时，对应条目会失效。
- 条目在 7 天后过期。
- 没有变化的应用不会在每次扫描时重新遍历。
- **设置 → 数据 → 清除体积缓存并重算** 会强制重新测量。
- 体积在后台限量并行测量。已完成的结果合并后更新列表，单个应用测得慢时不会拖住整批进度。
- `.app` 或其 `Contents` 目录是符号链接时，按真实位置测量。包内其他链接会跳过，避免循环、重复计数或将无关文件算入体积。
- 无法完整测量的应用体积显示为「未知」，不计入已测量占用；体积趋势不纳入含未知体积或记录了扫描失败的扫描结果与快照。
- 旧版体积缓存会自动重建；已有快照仍保留当时记录的体积。

**图标缓存**

- 图标按需异步加载，随着行出现而加载。
- 内存中保留 256px 缩略图，总成本上限 48 MB，而不是完整分辨率图片。
- 快照和磁盘图标按 192px 渲染。
- **设置 → 数据 → 清除图标缓存** 会清除内存缓存和快照图标缓存。

**探索目录缓存**（`BrewCatalog/`）

- 目录信息 1 天后过期。
- 下载量 1 小时后过期。
- Tap 发现列表由 30 天下载量汇总而来，1 天后过期。
- 有缓存时，浏览探索不会产生网络请求。

**Homebrew Git 历史**（`~/Library/Caches/Custocub/BrewHistory`）

- 在读取 7 天或 30 天最新上架范围时按需创建。
- 有本地 Homebrew tap 时直接使用；否则维护 blobless 浅克隆。
- 首次读取约 80 MB；之后只做增量更新。
- 可以随时删除。删除后下次读取 Git 历史时会重新下载。

## 性能说明

- **原生表格**：应用列表使用 SwiftUI `Table` / `NSTableView` 虚拟化、系统滚动条、可拖动列宽和系统选择行为。
- **快照懒加载**：快照 JSON 留在磁盘上，内存中只保留轻量元数据。
- **图标侧车**：只有真正显示快照图标时才解码 PNG。
- **后台体积补齐**：列表先出现，体积随后补齐；更新按批进行。
- **搜索防抖**：输入后等待 160ms 再应用搜索条件。
- **大结果集重建表格**：搜索或筛选变化会插入/删除大量行时，直接重建表格并关闭动画，而不是逐行做 diff，避免清空搜索时卡顿。
- **重复扫描保护**：距离上次扫描很近时会跳过重复扫描。**按住 ⌥ 点击重新扫描** 可以强制全量刷新，按钮会变成橙色，并重新测量所有图标和体积。
- **共享窗口记忆**：主窗口宽度和左侧边栏宽度全局共享，在应用清单和 Homebrew 之间切换不会改变窗口尺寸。右侧详情面板宽度仍按应用和 Homebrew 分开记忆。

## 退出行为

macOS 不会因为父进程退出就自动结束子进程。Custocub 会登记自己启动的每个 `Process`（`brew`、`git`、`pkgutil` 及辅助进程），并在退出时结束它们：

1. 先发送 `SIGINT`，让 Homebrew 有机会清理临时文件和锁。
2. 如果进程仍然存在，发送 `SIGTERM`。
3. 最后使用 `SIGKILL`。

保存快照时最多等待 5 秒再退出。由于写入是原子的，即使超时也不会破坏已有快照。

## 网络与隐私

- Custocub 不会上传你的应用清单。
- 网络访问只用于下载 Homebrew 探索目录、匿名下载量、Tap 发现列表，以及你主动执行的 Homebrew 命令。
- 不会修改 Git 和 Homebrew 配置文件。代理覆盖只传递给 brew 子进程。
- 应用只读取应用包、`Info.plist` 和 Mach-O 头，不读取个人文档或用户数据。

## 备份

要迁移或备份历史数据，复制：

```text
~/Library/Application Support/Custocub/Snapshots
~/Library/Application Support/Custocub/BrewSnapshots
~/Library/Application Support/Custocub/collections.json
```

`SnapshotCache`、`size-cache.json` 和 `BrewCatalog` 是派生数据，可以不复制。
