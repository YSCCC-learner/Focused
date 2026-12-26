# Focused

一款极轻量的原生 **macOS / iOS / iPadOS** 个人效率工具，基于 SwiftUI Multiplatform 构建，集成了 **悬浮球待办清单、Apple 提醒事项双向同步、时段周期倒计时、支出统计与自动周期报告** 四大核心模块，并支持**免付费开发者账号的 iCloud 云盘共享文件夹三端同步**。

---

## 核心功能

### 1. 待办清单（Todo Lists）
- 多清单管理、添加/行内编辑、去重防重复归档。
- 完成即归档并记录完成时间，支持一键回档恢复与删除归档。
- **macOS 悬浮球交互**：支持自定义悬停展开时间（0.1s – 3.0s），悬停即可半圆弹出待办气泡，直接点击完成或新建任务；支持无操作自动收起与「桌面层 / 在所有 App 之上」层级自选。

### 2. 提醒事项（Apple Reminders 风格）
- 原生提醒事项视觉与交互，支持日期时间与重复规则（永不 / 每天 / 每周 / 每月）。
- **EventKit 系统提醒事项双向同步**，Mac / iPhone / iPad 自动同步。
- 完成即留档 + 底部 **5 秒撤销浮条** + 归档一键回档 + 行内编辑。

### 3. 周期倒计时（Routine Countdown）
- 支持设置执行时段（如 `09:00 – 21:00`，支持跨夜），仅在生效时段内自动循环提醒（如每 45 分钟喝水）。
- 原生 `UNUserNotificationCenter` 通知并内置防睡眠唤醒连续补发冷却机制。

### 4. 支出统计（Expense Tracking）
- 今日/本月支出汇总、6 大分类占比条、明细行内修改（项目/金额/分类）、删除 **5 秒撤回浮条**。
- 实时日反馈 / 月反馈，并自动定时归档 **日报（22:00）/ 月报（月末）/ 年报（1月1日）**。
- 支持表格预览与一键导出 CSV（macOS 使用 `NSSavePanel`，iOS/iPadOS 使用 `ShareLink`）。

---

## 免费三端同步方案（无需 \$99 开发者账号）

- **提醒事项**：通过系统 `EventKit` 自动经由 Apple 提醒事项同步。
- **待办 / 支出 / 周期倒计时 / 归档**：通过 `ICloudJSONStore`（Security-Scoped Bookmark + `NSFileCoordinator`），在 Mac、iPhone、iPad 上分别选择「iCloud 云盘」中的同一个文件夹（例如 `iCloud 云盘 / Focused`）即可免费实现三端双向同步，所有页面均内置一键刷新按钮。

---

## 目录结构

```text
Focused/
├── Focused.xcodeproj/
├── Info.plist
├── Focused.entitlements
├── Shared/
│   ├── FocusedApp.swift
│   ├── Assets.xcassets/
│   ├── Models/
│   │   ├── TodoModels.swift
│   │   ├── ReminderModels.swift
│   │   ├── ExpenseModels.swift
│   │   └── RoutineCountdownModels.swift
│   ├── Services/
│   │   ├── ICloudJSONStore.swift
│   │   └── SystemRemindersSync.swift
│   └── Views/
│       ├── ContentView.swift
│       ├── TodoListView.swift
│       ├── AppleRemindersView.swift
│       ├── RoutineCountdownView.swift
│       └── ExpenseView.swift
├── macOS/
│   └── MacWindowHelper.swift
└── iOS/
    └── IOSRootView.swift
```

---

## 编译与运行

1. 使用 **Xcode 15+** 打开 `Focused.xcodeproj`。
2. 在 **Signing & Capabilities** 中选择你的 Apple ID（免费个人 Team 即可）并修改 `Bundle Identifier`。
3. 选择目标设备（`My Mac` / `iPhone` / `iPad`）按 `⌘ + R` 运行。
