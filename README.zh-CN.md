<p align="center">
  <img src="docs/icon.png" width="120" alt="Custocub 应用图标">
</p>

<h1 align="center">Custocub</h1>

<p align="center">
  原生 macOS 应用清单与快照管理器。
</p>

<p align="center">
  <a href="README.md">English</a> · <a href="README.zh-CN.md">简体中文</a>
</p>

<p align="center">
  <img alt="Platform" src="https://img.shields.io/badge/Platform-macOS%2015%2B-blue?style=flat-square">
  <img alt="Swift" src="https://img.shields.io/badge/Swift-6-orange?style=flat-square">
  <img alt="Homebrew" src="https://img.shields.io/badge/Homebrew-7.0%2B-yellow?style=flat-square">
  <img alt="License" src="https://img.shields.io/badge/License-MIT-lightgrey?style=flat-square">
</p>

> Vibe Coding 而成（DeepSeek V4.1 Flash / OpenCode）

**Custocub = custos（拉丁语：守护、看守）+ cubby（收纳格）。**

Custocub 把 Mac 上的应用收进一个清晰的清单里，说明每个应用从哪里来、运行在什么架构上、体积多大，以及随时间发生了什么变化。它把原生应用清单、历史快照、展示框和可选的 Homebrew 管理放在一起。

- **版本：** 1.7（Build 8）
- **Bundle ID：** `me.whynbnb.Custocub`
- **平台：** macOS 15+
- **界面语言：** 英文 / 简体中文（即时切换，默认跟随系统）
- **许可证：** MIT

## 软件截图

<table>
  <tr>
    <td width="50%" align="center">
      <img src="docs/screenshots/app-list-zh.png" width="100%" alt="已安装应用"><br>
      <sub>已安装应用</sub>
    </td>
    <td width="50%" align="center">
      <img src="docs/screenshots/gallery-zh.png" width="100%" alt="展示框"><br>
      <sub>展示框</sub>
    </td>
  </tr>
  <tr>
    <td width="50%" align="center">
      <img src="docs/screenshots/insights-zh.png" width="100%" alt="洞察"><br>
      <sub>洞察</sub>
    </td>
    <td width="50%" align="center">
      <img src="docs/screenshots/homebrew-zh.png" width="100%" alt="Homebrew"><br>
      <sub>Homebrew 包</sub>
    </td>
  </tr>
</table>

## 核心亮点

- **快速、准确的应用清单**：原生表格、后台计算体积，自动识别系统、App Store、App Store · iOS、Homebrew、Steam、JetBrains Toolbox 和手动安装。
- **快照与对比**：不可变应用快照、可视化对比和字段级对比、JSON 导入导出、Markdown 报告。
- **清单报告**：把当前扫描或任意快照导出为独立 HTML、分页 PDF 或 CSV。
- **展示框**：浏览已安装和已卸载应用的图标墙，支持快照时间线、多选筛选和展示模式。
- **应用档案**：首次/最后出现、版本时间线、来源变化、图标历史和当前应用信息统一在一页。
- **收藏与合集**：收藏应用或创建自定义合集；同一 Bundle ID 的不同变体保持独立。
- **洞察、⌘K 命令面板、分享卡片**：只读图表、键盘导航，以及 1200 × 760 的 PNG 卡片。
- **可选的 Homebrew 管理**：包列表、仓库探索、Tap、升级、服务、清理、配置诊断、代理、命令日志和独立 Homebrew 快照。
- **原生 macOS 体验**：虚拟化表格、可拖动列宽、布局记忆、浅色/深色外观，以及即时中英文切换。
- **本地化应用名称**：可以显示应用在当前语言下的名称、原始包名称或文件名。

## 快速开始

环境要求：macOS 15+、带 Swift 6 的 Xcode；Homebrew 界面需要 Homebrew 7.0+（可选）。

打开工程并运行 `Custocub` scheme：

```bash
open Custocub.xcodeproj
```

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

## 详细文档

| 文档 | 内容 |
| --- | --- |
| [功能说明](docs/zh-CN/features.md) | 应用清单、来源识别、快照、报告、展示框、应用档案、图标历史、命令面板、展示模式、分享卡片 |
| [Homebrew 使用说明](docs/zh-CN/homebrew.md) | 包列表、探索、Tap、最新上架、升级、服务、清理、配置诊断、代理、命令日志、Homebrew 快照 |
| [数据、性能与隐私](docs/zh-CN/data.md) | 存储路径、快照缓存、体积/图标缓存、性能、退出行为、备份 |
| [开发说明](docs/zh-CN/development.md) | 构建、工程结构、本地化、快照格式、设计约定 |

## 快捷键

| 快捷键 | 操作 |
| --- | --- |
| `⌘R` | 重新扫描应用 |
| `⌘S` | 保存当前快照 |
| `⇧⌘O` | 导入快照 |
| `⇧⌘E` | 导出选中的快照 |
| `⇧⌘B` | 打开 Homebrew 界面 |
| `⇧⌘S` | 保存 Homebrew 快照 |
| `⌘K` | 打开命令面板 |
| `⇧⌘P` | 进入展示模式（展示框、收藏或合集） |
| `⌘,` | 打开设置 |

## 许可证

Custocub 使用 [MIT License](LICENSE) 发布。

Copyright © 2026 0x574859.

## 鸣谢

感谢各大模型公司、DeepSeek，以及各种社区 API 中转站。没有 token，我无法完成这个应用需要的许多测试（虽然还是花了几个月）。

最后，感谢 Homebrew，macOS 上最好的包管理器。
