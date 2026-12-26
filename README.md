# Focused

**A Lightweight Native macOS / iOS / iPadOS Personal Productivity Suite** — combining a floating radial Todo orb, Apple Reminders (EventKit) two-way sync, active-hours routine countdowns, and an expense tracker with automatic daily/monthly/yearly reports.

[English](#english) | [中文说明](#中文说明)

[![Platforms](https://img.shields.io/badge/platforms-macOS%2014%2B%20%7C%20iOS%2017%2B%20%7C%20iPadOS%2017%2B-orange?logo=apple)](https://github.com/YSCCC-learner/Focused/releases)
[![SwiftUI](https://img.shields.io/badge/SwiftUI-Multiplatform-blue?logo=swift)](https://github.com/YSCCC-learner/Focused)
[![License](https://img.shields.io/badge/license-MIT-green)](LICENSE)

> **Download & Live Web App**:
> - **macOS Native App**: Grab `Focused-macOS.dmg` from [GitHub Releases](https://github.com/YSCCC-learner/Focused/releases/latest)
> - **iPhone / iPad / Windows / Android (Permanent, No Xcode / No 7-Day Resign)**: Open [**Focused Web (PWA)**](https://ysccc-learner.github.io/FocusedWeb/) and tap **Add to Home Screen / Install App** ([Source](https://github.com/YSCCC-learner/FocusedWeb))
> - **Native iOS / iPadOS (with WidgetKit)**: Open `Focused.xcodeproj` in Xcode to run on Mac, iPhone, and iPad.

---

## English

### Features
1. **Todo Lists + macOS Floating Radial Orb**
   - Multi-list management, deduplication, inline editing, completion archive with timestamps, and one-click restore.
   - macOS floating orb collapses automatically when idle, expands todos in a radial arc on hover (customizable `0.1s – 3.0s`) with per-item hover magnification, and supports switching between **Desktop Layer** and **Always Above Apps**.
2. **iOS / iPadOS Home Screen Widget (`WidgetKit`)**
   - Supports **Small** and **Medium** widgets displaying live EventKit reminders + 4 quick-launch deep links (`focused://todo`, `focused://reminders`, `focused://countdown`, `focused://expense`) — works with a free Personal Team!
3. **Apple Reminders Style + EventKit Two-Way Sync**
   - Clean native reminders UI with due dates, repeat rules (`Never / Daily / Weekly / Monthly`), inline editing, completion archive, and a **5-second undo toast**.
   - Syncs two-way with Apple's built-in **Reminders** app via `EventKit` across Mac, iPhone, and iPad.
3. **Active-Hours Routine Countdown**
   - Recurring reminders (e.g., drink water every 45 min) active only during configured hours (`09:00 – 21:00`, supports overnight ranges), using native `UNUserNotificationCenter` with sleep-wake spam protection.
4. **Expense Tracker & Auto Reports**
   - Today & monthly summaries, category breakdown bars, inline editing (title, amount, category), **5-second delete undo toast**, table view, and CSV export (`NSSavePanel` on macOS / `ShareLink` on iOS).
   - Automatic scheduled reports: Daily (22:00), Monthly (month-end), and Yearly (Jan 1).
5. **Free Cross-Device Sync (No \$99 Developer Account Needed)**
   - Uses a shared **iCloud Drive folder** via Security-Scoped Bookmarks (`ICloudJSONStore`) + `EventKit`, allowing free personal Apple IDs to sync Mac, iPhone, and iPad seamlessly.

### Build & Run
1. Open `Focused.xcodeproj` in **Xcode 15+**.
2. Select your Apple ID Team in **Signing & Capabilities** (a free Personal Team works out of the box) and set a unique `Bundle Identifier`.
3. Select `My Mac`, `iPhone`, or `iPad` and press `⌘ + R`.

---

## 中文说明

一款极轻量的原生 **macOS / iOS / iPadOS** 个人效率工具，基于 SwiftUI Multiplatform 构建，集成 **悬浮球待办清单、Apple 提醒事项双向同步、时段周期倒计时、支出统计与自动周期报告** 四大模块，并支持**免 688 元开发者账号的 iCloud 云盘共享文件夹三端同步**。

### 四大核心模块
- **待办清单**：多清单管理、去重防重、行内编辑、完成归档与一键回档；macOS 端支持悬浮球自定义悬停时间（`0.1s – 3.0s`）半圆展开待办、逐项悬停放大、无操作自动收起与「桌面层 / 在所有 App 之上」层级自选。
- **iOS / iPadOS 桌面小组件（WidgetKit）**：支持小号/中号桌面小组件，实时展示待办提醒并提供「待办 / 记账 / 提醒 / 倒计时」4 宫格一键直达（免费 Apple ID 可直接安装使用）。
- **提醒事项**：Apple 提醒事项风格、日期与重复规则（永不/每天/每周/每月）、`EventKit` 系统提醒双向同步、完成即留档 + **5 秒撤销浮条** + 归档回档 + 行内编辑。
- **周期倒计时**：支持自定义生效时段（如 `09:00 – 21:00`），仅在时段内循环提醒，内置防合盖唤醒重复通知机制。
- **支出统计**：今日/本月汇总、分类占比条、项目/金额/分类行内修改、删除 **5 秒撤回浮条**、自动归档日报（22:00）/ 月报 / 年报、表格预览与 CSV 导出。

### 免费三端同步方法
- **提醒事项**：通过系统 `EventKit` 自动同步。
- **待办 / 支出 / 周期倒计时**：在 Mac（⚙️ 设置）和 iPhone/iPad（左上角 ☁️ 图标）分别选定 **iCloud 云盘里的同一个文件夹**（例如 `iCloud 云盘 / Focused`）即可免费实现三端双向同步，所有页面均带一键刷新按钮。

### 下载与全平台使用
- **Mac 原生悬浮球版**：直接前往 [Releases 页面](https://github.com/YSCCC-learner/Focused/releases/latest) 下载 `Focused-macOS.dmg` 拖入应用程序永久使用。
- **iPhone / iPad / Windows / 安卓（永久免续签 PWA 版）**：直接打开 [**https://ysccc-learner.github.io/FocusedWeb/**](https://ysccc-learner.github.io/FocusedWeb/) → Safari 点「添加到主屏幕」或 Chrome/Edge 点「安装应用」，无需 Xcode、无需开发者模式，支持免费 Supabase 同步码跨端实时同步（源码：[FocusedWeb](https://github.com/YSCCC-learner/FocusedWeb)）。
- **iOS / iPadOS 原生版（含桌面小组件）**：用 Xcode 打开 `Focused.xcodeproj`，在 `Signing & Capabilities` 选择你的免费 Apple ID 后按 `⌘ + R` 安装。
