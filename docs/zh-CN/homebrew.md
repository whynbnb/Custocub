# Homebrew 使用说明

Custocub 在侧边栏提供独立的 **Homebrew** 界面，与应用清单分开。它是可选的：没有安装 Homebrew 或关闭该功能时，不会启动任何 `brew` 进程，Homebrew 侧边栏入口也会隐藏。

存储路径和性能说明请见 [data.md](data.md)。

## 版本要求与可用性

- Homebrew 功能需要 **Homebrew 7.0 或更高版本**。
- 启动时通过 `brew --version` 读取一次版本。
- Homebrew 版本过低时，界面会显示当前版本、要求版本、可复制的 `brew update && brew upgrade` 命令，以及 **重新检测版本** 按钮。
- 与 Homebrew 无关的功能不受影响。
- 升级 Homebrew 后执行 `brew update` 会自动重新检测版本，无需重启应用。

### 总开关

- Homebrew 支持默认开启，只有在检测到 `brew` 可执行文件时才会启用。
- 没有安装 Homebrew 时，不显示入口，也不运行任何命令。
- 该开关只控制 Homebrew 管理界面。Homebrew 应用在应用清单中仍归类为 **Homebrew** 来源；来源统计、平台识别、展示框、体积缓存和快照行为保持不变。
- 关闭后，Homebrew 侧边栏入口消失，不读取包列表，也不运行 `brew`。已保存的快照文件仍留在磁盘上。
- 重新开启后会自动加载包列表。

## Homebrew 分区

Homebrew 界面分为八个分区：**包**、**探索**、**最新上架**、**升级**、**Tap**、**服务**、**清理** 和 **配置与诊断**。

### 包

- 通过一次 `brew info --json=v2 --installed` 读取已安装清单。
- **Formula**（命令行包）和 **Cask**（图形应用）混排在同一个列表里，按显示名称排序，不再先按类型分组。
- 使用 Homebrew 自带的元数据：Cask 的 `artifacts` 和下载格式会显示为胶囊标签，包括 **字体**、**CLI**、**安装器**、**插件**、**DMG**、**PKG**、**ZIP**、**TAR** 和 **Git**。Formula 标签包括 **服务** 和 **仅 Keg**。普通应用 Cask 不会额外显示“App”标签，因为这是默认情况。
- 显示已安装版本、最新版本、tap、安装时间、依赖、`outdated`、`pinned` 和 `auto_updates` 状态。
- 可以按类型、可更新、已固定筛选；按名称、描述或版本搜索。
- 详情面板中，每一行命令都是“操作按钮 → 命令文本 → 复制按钮”。卸载使用红色显示。
- 直接依赖和反向依赖会显示为可点击的小标签。点击后会跳到对应包的详情，同时滚动并高亮包列表中的行。

### 探索

**探索** 列出 Homebrew 仓库中的所有 Formula 和 Cask，无论是否已安装。

- 目录来源：`formulae.brew.sh` 官方的 `formula.json` 和 `cask.json`。
- 下载量：`analytics/install/{30,90,365}d.json` 和 `analytics/cask-install/{30,90,365}d.json`，与 `brew formula-analytics` 使用的匿名统计相同。
- 默认显示最近 30 天下载量最高的包。可以切换 30 / 90 / 365 天，以及显示数量 50 / 100 / 200 / 500 / 全部。
- 搜索覆盖名称、显示名称、别名、描述、tap 和版本。搜索时会显示所有匹配项，不受数量限制。
- 可以按下载量或名称排序；按 Formula/Cask 筛选；显示或隐藏已安装的包；隐藏已弃用或已停用的包。默认显示已安装的包。
- **全部** 视图里 Formula 与 Cask 共用一个列表，`#rank` 列是连续的合并排名，占比按两类合计计算。选择单一类型后，排名与占比改用该类型自己的统计。
- 已安装的包会带有标记，详情面板会显示已安装版本。
- 详情面板的 **链接** 卡片可以打开项目主页、Homebrew tap 中 GitHub 上的包定义（`.rb`），以及上游源码或安装包地址。第三方 tap 还会显示 Tap 仓库链接。每个链接都可以复制；已安装包的详情中也有同样的卡片。
- 每行都有安装按钮，详情面板也可以安装。没有匹配项时，空状态会提供用输入名称执行 `brew install` 的入口。
- 标题栏的可更新数量可以点击，直接跳到 **升级** 分区。
- 目录会缓存在本地：目录 1 天过期，下载量 1 小时过期。缓存有效时，打开探索不会产生网络请求。

### Tap

**Tap** 管理第三方 Homebrew 仓库，并列出其中的包。

- 输入 `user/repo` 或 GitHub 仓库地址（例如 `https://github.com/user/homebrew-repo`）添加 Tap。Custocub 会执行 `brew tap`，把仓库克隆到 Homebrew 的 `Library/Taps` 目录。
- 已安装的 Tap 通过 `brew tap-info --json --installed` 读取。Formula 与 Cask 的名称来自 `formula_names`、`cask_tokens`、`formula_files` 和 `cask_files`。
- Tap 目录直接解析本地 `.rb` 文件。描述、版本、主页、内容标签和下载格式都能显示，不需要额外联网，也不需要先信任 Tap。
- Homebrew 7 默认拒绝加载未信任的 Tap。详情面板会显示信任状态；**信任** 和 **取消信任** 会在确认后执行 `brew trust --tap` / `brew untrust --tap`。信任只写入 Homebrew 的信任记录，不会执行 Tap 中的脚本。
- **发现 Tap** 会把 Homebrew 官方的匿名安装统计按 Tap 汇总。第三方包名形如 `user/tap/name`，因此可以按最近 30 天的真实安装量排序，并显示 Formula / Cask 数量和下载量最高的包。列表支持按 Tap 名或包名搜索，并可直接添加。
- 发现列表只包含最近有安装记录的 Tap，并不是完整注册表。底部提供 GitHub `homebrew-tap` 主题入口，方便继续浏览；也可以随时手动输入 Tap 名添加。
- **移除 Tap** 会执行 `brew untap`，但不会卸载已经安装的包。官方 Tap 不能在这里移除。
- 刷新会重新读取 Tap 列表和当前 Tap 的本地目录。Tap 目录不单独缓存，每次都直接读取克隆下来的仓库。发现列表会缓存一天，位置与探索目录缓存相同。

### 最新上架

- **默认关闭。** 在 **设置 → Homebrew → 最新上架** 中启用。需要本机存在 Git；没有检测到 Git 时开关保持禁用，无法开启。
- 关闭后不显示该分区，也不会维护本地新增记录或读取 Git。
- 列出上次读取 Homebrew 目录时还不存在的包。
- 重命名的包会显示 **重命名** 标签，信息来自 Homebrew 的 `formula_renames.json` / `cask_renames.json`。勾选 **只看重命名** 可以只查看这些包，勾选 **隐藏重命名** 可以排除这些包。
- Homebrew 不提供创建时间。Custocub 用本地索引对比每次目录更新，不查询 GitHub 搜索或其他服务，因此本地索引不会产生额外网络请求。
- 同时读取 Homebrew 本地缓存里的 `formula_names.before.txt` / `cask_names.before.txt` 差异。即使 Custocub 是在最近一次 `brew update` 之后才第一次运行，也能补上那次更新新增的包。这些文件直接读取，不会执行 `brew`。
- 选择 **最近 7 天**、**最近 30 天** 或 **最近 60 天** 时，Custocub 还可以读取本地 Homebrew tap 的 Git 历史。没有本地 tap 时，会在 `~/Library/Caches/Custocub/BrewHistory` 创建一个 blobless 浅克隆（首次约 130 MB），并用 `git log` 查询新增文件。首次读取会先征求确认，之后只做增量更新。
- 第一次读取目录只建立基线；之后每次目录更新都会记录新增包。Git 日期来自提交或合并时间；其他条目使用 Homebrew 更新时间或 Custocub 首次看到该包的时间。这些都不是官方上架日期。超过 60 天的记录会被丢弃。
- 可以按 **最近 7 天**、**最近 30 天**（默认）或 **最近 60 天** 筛选。只显示记录日期落在所选范围内的包；超过 60 天的记录会被丢弃。
- 目录缓存最多每天刷新一次。需要立即检查时可以点击 **刷新目录**。
- 索引与目录缓存放在一起，不会影响已安装的包或已保存的快照。

### 升级

**升级** 列出所有可更新的 Formula 和 Cask，并显示已安装版本和最新版本。支持单行升级、选中项升级和 **全部升级**。**检查更新** 会执行 `brew update`。

**升级策略**

Custocub 不会静默继承 shell 中导出的 `HOMEBREW_*` 变量。每次调用 brew 都会使用明确选择的策略，可以在升级分区或 **设置 → Homebrew → 升级** 中切换：

| 策略 | Cask 范围 |
| --- | --- |
| 标准 | Homebrew 默认行为：Formula，以及安装版本落后于 tap 版本的自动更新 Cask。`:latest` Cask 仍会跳过。 |
| 非贪婪 | 完全跳过自动更新和 `:latest` Cask，只升级普通 Formula 和带明确版本的 Cask。 |
| 贪婪 | 同时升级自动更新和 `:latest` Cask。 |

策略会统一应用到三个地方：

- `brew info --json=v2 --installed` 和 `brew outdated` 对“可更新”的判断一致，从而决定可更新数量和升级表格。
- 只有贪婪模式会给 `brew upgrade` 传递 `--greedy`。
- 复制的升级命令和包详情中显示的命令都包含相同参数。

切换策略后会立即重新加载清单，不需要重启，也不需要先执行 `brew update`。

### 服务

**服务** 管理带有 `service` 定义的 Formula（postgresql、redis、nginx 等）。它读取 `brew services info --all --json`，显示真实的守护进程状态：

| 字段 | 含义 |
| --- | --- |
| `status` | `started` / `stopped` / `scheduled` / `none` / `error` / `unknown` / `other` |
| `running` | 当前是否有 PID |
| `registered` | 是否注册为登录（或开机）启动 |
| `schedulable` | 是否为定时任务（`interval` / `cron`） |

操作与 Homebrew 子命令一一对应：

| 操作 | 命令 | 效果 |
| --- | --- | --- |
| 启动 | `brew services start <name>` | 立即启动并注册登录启动 |
| 全部启动 | `brew services start --all` | 启动所有已注册服务 |
| 停止 | `brew services stop <name>` | 停止并取消注册 |
| 全部停止 | `brew services stop --all` | 停止并取消注册所有服务 |
| 重启 | `brew services restart <name>` | 必要时先停止再启动 |
| 运行一次 | `brew services run <name>` | 只运行，不注册 |
| 立即结束 | `brew services kill <name>` | 结束进程但保留注册 |
| 停止但保留自启 | `brew services stop --keep <name>` | 停止但不取消注册 |
| 清理未使用项 | `brew services cleanup` | 删除失效的服务文件 |

运行中和已注册的服务会排在前面，定时任务会带有标记。详情面板显示启动命令、PID、退出码、运行用户、工作目录、服务文件和日志路径，并提供 **打开日志** 按钮。

### 清理

**清理** 先分析，再执行 Homebrew 的真实清理命令。分析只使用只读命令（`-n` 试运行和目录大小统计），点击运行前不会修改任何内容。

| 操作 | 命令 | 作用 |
| --- | --- | --- |
| 标准清理 | `brew cleanup` | 删除过期下载、旧版本 keg、失效锁文件和日志 |
| 删除不需要的依赖 | `brew autoremove` | 卸载仅作为依赖安装、且已不再需要的 Formula |
| 清理所有缓存 | `brew cleanup --prune=all` | 删除所有下载缓存（包括当前版本），已安装的包不受影响 |
| 彻底清理下载缓存 | `brew cleanup --prune=all --scrub` | 同时清理 Ruby 缓存和临时文件 |
| 修复前缀链接 | `brew cleanup --prune-prefix` | 只删除失效的符号链接和空目录 |

界面会显示标准清理和深度清理可回收的空间、按目录拆分的缓存（`downloads`、`api`、`bootsnap`）、旧版本 keg、不需要的依赖，以及 `brew missing` 健康检查。破坏性操作会先要求确认。

### 配置与诊断

**配置与诊断** 合并两个只读检查：

- `brew config`：解析为分组信息（版本、tap、路径、工具链、系统、环境），支持筛选、查看原始输出和复制。
- `brew doctor`：使用 `--json` 获取结构化问题（旧版本 Homebrew 回退为解析纯文本）。按严重程度（错误 / 警告 / 提示）分组，显示受影响的包、修复说明、可复制的修复命令和链接，也可以查看原始输出。

诊断只报告，不修改任何内容。

## Homebrew 快照

Custocub 有两类快照：

| 快照 | 记录内容 | 用途 |
| --- | --- | --- |
| 应用快照 | 图形应用 + 当时的 Homebrew Cask 列表 | 重建图形应用集合；Cask 标签页可以直接导出和安装 |
| Homebrew 快照 | Homebrew Formula + Cask 列表 | 完整的包管理器备份，与应用清单独立 |

应用快照带有 `casks` 数组，快照页面会增加 **Homebrew Cask** 标签页，可以复制安装命令、复制 Brewfile，或导出 Brewfile / 安装脚本。旧快照没有该字段时会以空列表加载。

Homebrew 快照在侧边栏的 **Homebrew 快照** 中，可以重命名、添加备注、对比和导出。

存储位置：

```text
~/Library/Application Support/Custocub/BrewSnapshots/<UUID>.json
```

## 代理

**设置 → Homebrew** 可以让 Homebrew 的 `curl` 流量和探索目录下载走 **SOCKS5** 或 **HTTP** 代理。填写主机和端口后，可以用 **测试连接** 验证到 `formulae.brew.sh` 的连通性。

- Git 有自己的代理优先级：`git config` 中的 `http.proxy` 会覆盖 `http_proxy` / `all_proxy` 环境变量。因此 `brew update` 的 `git fetch` 通常使用 Git 配置，而不是应用代理。
- **接管 Git 代理配置（仅 brew 子进程）** 默认关闭。开启后，Custocub 会向 brew 子进程注入命令级的 `http.proxy` / `https.proxy`，包括带 URL 的 `http.<url>.proxy` 键。它不会写入全局 Git 配置。
- SOCKS5 使用远程 DNS（`socks5h`），主机名通过代理解析，而不是依赖本地解析器。
- 只影响 Custocub 启动的进程。系统、Git 和 Homebrew 的配置文件不会被修改。
- 同一标签页会只读显示 `git config --global` 中的代理设置，方便查看当前生效的 Git 配置。

## 命令日志

Custocub 执行的每条命令都会进入实时日志：

- 命令行本身，以 `$` 开头。
- 实时 stdout/stderr 输出，按行合并。
- 成功或失败页脚，包含退出码和耗时。
- Homebrew 界面底部的可折叠面板，以及带最近命令历史的独立日志窗口。
- 运行中的命令可以取消：先发送 `SIGINT`，如果 Homebrew 没有退出，再发送 `SIGTERM` / `SIGKILL`。

## 导出

- 把当前清单导出为 `brew bundle` 使用的 `Brewfile`。
- 单独导出 Formula 或 Cask，方便分别备份。
- 把任意 Homebrew 快照导出为 `Brewfile`、仅 Formula / 仅 Cask 的 `Brewfile`，或可直接运行的安装脚本。
- 复制单个包的 `brew install …` 命令。

Custocub 始终使用真实的 `brew` 可执行文件，因此会遵循已安装的前缀、tap 和 Homebrew 配置。
