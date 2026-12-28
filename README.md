# Focused

**A 100% Standalone Native macOS / iOS / iPadOS Personal Productivity Suite** — combining a floating radial Todo orb, pinned Focus Sticky Bar, standalone reminders with local notifications, active-hours routine countdowns, and an expense tracker with automatic daily/monthly/yearly reports.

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
1. **100% Standalone Storage (Zero Apple Notes / Reminders Dependency)**
   - Completely independent from Apple Notes and Apple Reminders (`EventKit`) — **zero privacy permission prompts** for Notes, Calendars, or Reminders.
   - Todo lists, Focus Sticky pins, standalone reminders, and expense records are stored cleanly as JSON (`ICloudJSONStore` + local `UserDefaults` backup).
2. **Todo Lists + macOS Floating Radial Orb + Ceremonial Completion**
   - Multi-list management, deduplication, inline editing, completion archive with timestamps, and one-click restore.
   - Checking off a todo triggers a **sparkle burst animation**, haptic feedback, and a daily completion toast banner.
   - macOS floating orb collapses automatically when idle, expands todos in a radial arc on hover (customizable `0.1s – 3.0s`) with per-item hover magnification, refined inline radial new-todo capsule, and **Desktop Layer / Always Above Apps** window level switching.
   - Smooth native AppKit window dragging (`window.performDrag(with:)`) across all macOS pages (Todos, Reminders, Countdown, Expenses) — works on first click even when unfocused.
3. **Focus Sticky Bar / Mini Note (Pin 1–3 Todos)**
   - Pin up to **3 priority todos** to keep them persistently visible without auto-collapsing.
   - On **macOS**, pinned todos float in a sleek translucent glass sticky bar across all Spaces — draggable with remembered position, direct one-click completion with sparkle animation, and unpin/clear controls.
   - On **iOS / iPadOS**, pinned todos appear in a compact warm-orange **Focus Sticky** card right at the top of the Todo tab.
4. **Standalone Reminders + Local Notifications**
   - Clean Apple Reminders-style UI with due dates, repeat rules (`Never / Daily / Weekly / Monthly`), inline editing, completion archive, and a **5-second undo toast**.
   - Schedules native `UNCalendarNotificationTrigger` alerts locally so reminders fire reliably in the background, on the lock screen, or when the app is closed.
5. **Independent Active-Hours Routine Countdown**
   - Recurring reminders (e.g., drink water every 45 min) active only during configured hours (`09:00 – 21:00`, supports overnight ranges).
   - **Device-local timing** (Mac and iPhone run independently without iCloud conflicts), driven by wall-clock `nextFireDate` so countdowns never reset after restart, with up to 16 pre-scheduled `UNTimeIntervalNotificationTrigger` local alerts per item and foreground banner support.
6. **iOS / iPadOS Home Screen Widget (`WidgetKit`) & Keyboard UX**
   - Zero-permission **Small** and **Medium** standalone widgets showing today's date/weekday + 4 quick-launch deep links (`focused://todo`, `focused://reminders`, `focused://countdown`, `focused://expense`); automatically displays live todos if a paid App Group (`group.com.ysccccc.FocusedApp`) is configured.
   - Every iOS text, number, and decimal input includes a dedicated **"收起键盘" (Dismiss Keyboard)** toolbar button plus interactive scroll-to-dismiss.
7. **Expense Tracker & Auto Reports**
   - Today & monthly summaries, category breakdown bars, inline editing (title, amount, category), **5-second delete undo toast**, table view, and CSV export (`NSSavePanel` on macOS / `ShareLink` on iOS).
   - Automatic scheduled reports: Daily (22:00), Monthly (month-end), and Yearly (Jan 1).
8. **Free Cross-Device Sync (No \$99 Developer Account Needed)**
   - Uses a shared **iCloud Drive folder** via Security-Scoped Bookmarks (`ICloudJSONStore`), allowing free personal Apple IDs to sync Todo lists, pinned items, reminders, and expenses across Mac, iPhone, and iPad seamlessly.

### Build & Run
1. Open `Focused.xcodeproj` in **Xcode 15+**.
2. Select your Apple ID Team in **Signing & Capabilities** (a free Personal Team works out of the box) and set a unique `Bundle Identifier`.
3. Select `My Mac`, `iPhone`, or `iPad` and press `⌘ + R`.

### Companion Apps
- [**OrbitDock**](https://github.com/YSCCC-learner/OrbitDock) — A minimalist dual-orbit floating dock for macOS with hover-expand pinned ring, timed/∞ task ring, direct mouse drag reordering, and live unread message badges.
- [**Focused Web (PWA)**](https://github.com/YSCCC-learner/FocusedWeb) — Permanent, no-resign web/PWA companion for iPhone, iPad, Windows, Mac, and Android ([Open Live App](https://ysccc-learner.github.io/FocusedWeb/)).

---

## 中文说明

一款 **100% 独立** 的极轻量原生 **macOS / iOS / iPadOS** 个人效率工具，基于 SwiftUI Multiplatform 构建，集成 **悬浮球待办清单、专注常驻迷你便签、独立提醒事项、本机时段周期倒计时、支出统计与自动周期报告**，彻底告别 Apple 备忘录与系统提醒事项权限弹窗，并支持**免 688 元开发者账号的 iCloud 云盘共享文件夹三端同步**。

### 核心功能与近期更新
- **100% 独立存储（零系统权限弹窗）**：已彻底移除 Apple 备忘录与系统提醒事项（`EventKit`）依赖，所有待办、专注常驻项、提醒与支出均以独立 JSON 文件保存（支持本地默认存储或 iCloud 云盘共享文件夹）。
- **待办清单 + macOS 悬浮球 + 仪式感完成动画**：
  - 多清单管理、去重防重、行内编辑、完成归档与一键回档；
  - 勾选完成时触发 **星尘礼花绽放动画** + 触觉反馈 + 今日完成数成就横幅；
  - macOS 悬浮球支持自定义悬停展开时间（`0.1s – 3.0s`）、半圆弧展开、逐项悬停放大、优化版行内新建胶囊、无操作自动收起与「桌面层 / 在所有 App 之上」层级自选。
- **专注常驻条 / 迷你便签（最多钉住 1～3 条核心待办）**：
  - 在待办列表或悬浮球右键菜单点击图钉即可将最多 3 条核心待办钉住，不再随主窗口自动收起；
  - **macOS 端**以半透明磨砂玻璃胶囊挂件常显于所有桌面（可拖动并记住位置，直接打勾触发星尘完成动画）；
  - **iOS / iPadOS 端**在待办页面顶部同步显示暖橙色「专注常驻」卡片。
- **独立提醒事项（本地定时通知）**：日期与重复规则（永不/每天/每周/每月）、完成即留档 + **5 秒撤销浮条** + 归档回档 + 行内编辑；通过 `UNCalendarNotificationTrigger` 直接调度本地定时通知，后台/锁屏/退出 App 也能准时弹窗。
- **周期倒计时（本机独立计时 + 真实墙钟防归零）**：仅在自定义时段内（如 `09:00 – 21:00`）循环提醒；电脑与手机独立计时不走 iCloud，基于绝对到期时间 `nextFireDate` 重启不归零，并提前预调度本地通知（含前台横幅展示）。
- **独立桌面小组件（WidgetKit）& 手机键盘体验优化**：
  - 零隐私权限小号/中号桌面小组件，展示今日日期/星期与「待办 / 记账 / 提醒 / 倒计时」4 宫格一键直达（若开启付费 App Group 可自动展示实时待办）；
  - iOS 全模块输入框（含数字/小数键盘）顶部统一新增 **「收起键盘」** 按钮，并支持滑动列表收起键盘。
- **支出统计 & 原生丝滑窗口拖拽**：今日/本月汇总、分类占比条、行内修改、删除 **5 秒撤回浮条**、日报/月报/年报与 CSV 导出；macOS 全主页面（待办/提醒/倒计时/支出）顶部与标题栏采用原生 AppKit `performDrag(with:)`，非激活窗口首次点击即可稳定拖动。

### 免费三端同步方法
- 在 Mac（⚙️ 设置）和 iPhone/iPad（左上角 ☁️ 图标）分别选定 **iCloud 云盘里的同一个文件夹**（例如 `iCloud 云盘 / Focused`）即可免费同步 **待办清单、专注常驻项、提醒事项与支出统计**（所有页面均带一键刷新按钮）。
- **周期倒计时**按设备独立运行（手机和电脑互不干扰）。

### 下载与全平台使用
- **Mac 原生悬浮球版**：直接前往 [Releases 页面](https://github.com/YSCCC-learner/Focused/releases/latest) 下载 `Focused-macOS.dmg` 拖入应用程序永久使用。
- **iPhone / iPad / Windows / 安卓（永久免续签 PWA 版）**：直接打开 [**https://ysccc-learner.github.io/FocusedWeb/**](https://ysccc-learner.github.io/FocusedWeb/) → Safari 点「添加到主屏幕」或 Chrome/Edge 点「安装应用」，无需 Xcode、无需开发者模式，支持免费 Supabase 同步码跨端实时同步（源码：[FocusedWeb](https://github.com/YSCCC-learner/FocusedWeb)）。
- **iOS / iPadOS 原生版（含桌面小组件）**：用 Xcode 打开 `Focused.xcodeproj`，在 `Signing & Capabilities` 选择你的免费 Apple ID 后按 `⌘ + R` 安装。

### 姊妹工具推荐
- [**OrbitDock**](https://github.com/YSCCC-learner/OrbitDock) — macOS 双层轨道悬浮球程序坞：内圈悬停展开常用软件、外圈限时/无限（`∞`）任务软件、**内外圈鼠标直接拖拽调序**、微信/Telegram/邮件未读红点同步，一键彻底隐藏系统程序坞！
- [**Focused Web (PWA)**](https://github.com/YSCCC-learner/FocusedWeb) — 永久免续签全平台网页版（[立即打开](https://ysccc-learner.github.io/FocusedWeb/)），内置免费云同步，填同一个同步码即可在手机/Windows/Mac 间同步。
