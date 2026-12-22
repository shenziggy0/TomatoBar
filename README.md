<p align="center">
<img src="https://raw.githubusercontent.com/ivoronin/TomatoBar/main/TomatoBar/Assets.xcassets/AppIcon.appiconset/icon_128x128%402x.png" width="128" height="128"/>
<p>
 
<h1 align="center">TomatoBar</h1>
<p align="center">
<img src="https://img.shields.io/github/actions/workflow/status/shenziggy0/TomatoBar/main.yml?branch=main"/> <img src="https://img.shields.io/github/v/release/shenziggy0/TomatoBar?display_name=tag"/> <img src="https://img.shields.io/github/v/release/ivoronin/TomatoBar?display_name=tag&label=upstream"/>
</p>

<img
  src="https://github.com/ivoronin/TomatoBar/raw/main/screenshot.png?raw=true"
  alt="Screenshot"
  width="50%"
  align="right"
/>

## Overview
Have you ever heard of Pomodoro? It’s a great technique to help you keep track of time and stay on task during your studies or work. Read more about it on <a href="https://en.wikipedia.org/wiki/Pomodoro_Technique">Wikipedia</a>.

TomatoBar is world's neatest Pomodoro timer for the macOS menu bar. All the essential features are here - configurable
work and rest intervals, optional sounds, discreet actionable notifications, global hotkey.

TomatoBar is fully sandboxed with no entitlements.

## This fork
Modified fork of [ivoronin/TomatoBar](https://github.com/ivoronin/TomatoBar) (MIT, © Ilya Voronin). This fork adds:

- **Count up.** The segmented control at the top of the popover switches between Pomodoro and a stopwatch. In count-up mode, Start runs from 0:00 until you stop it. Switching modes asks for confirmation before resetting active progress. Both modes support pause and resume. Sleep pauses the timer by default. Resume manually after wake, or enable Keep timing during sleep. Explicit count-up sleep choices from 3.8 migrate to both modes.
- **Today's study.** Work intervals (including ones you stop early) and count-up sessions are added to a local-day total. Short and long breaks are not. The total is stored in UserDefaults under `dailyStudySeconds`, keyed by `yyyy-MM-dd`, so quitting the app does not clear it, and it resets when the local day changes. A session that crosses midnight is split across the two days. The popover always shows the total. Settings → Menu bar chooses whether the menu bar shows the current timer, today's total, or nothing. Stats → Clear today’s study time asks for confirmation. The app keeps today and the previous 89 local days.
- **Progress.** Short breaks preserve completed rounds even with Stop after break enabled. The Stats tab shows the last seven local days and an optional daily goal.

Download the DMG or ZIP from [GitHub Releases](https://github.com/shenziggy0/TomatoBar/releases/latest/). Quit TomatoBar, open the DMG or extract the ZIP and drag TomatoBar.app to Applications. The app is locally signed and not notarized by Apple.

## 安装和使用

从[发布页](https://github.com/shenziggy0/TomatoBar/releases/latest/)下载 DMG 或 ZIP。退出旧版，打开磁盘映像或解压，把 TomatoBar.app 拖入「应用程序」。安装包未经 Apple 公证，请先核实来源。

- 点击菜单栏图标，选择「番茄钟」或「正计时」，再点「开始」。两种模式与休息阶段都能暂停和继续。短休息正常结束后保留轮次，主动结束时重置本组进度。切换模式前会提示确认重置。
- 在「统计」查看近七天时长、设置每日目标，或二次确认后清零今天。清零不打断正在进行的计时。记录保存在本机，保留今天及之前 89 天，跨午夜分日累计。暂停和休息不计入学习。
- 在「设置」选择菜单栏显示内容，分别录制开始与暂停快捷键。默认休眠时暂停，唤醒后手动继续。3.8 中明确设置过的正计时休眠偏好会转换成「休眠期间继续计时」，现在同时作用于两种模式。
- 在「声音」试听发条声、铃声和滴答声，也可以全部静音。

`brew install --cask tomatobar` installs the upstream app, not this fork.

## 本地复测

在仓库根目录执行 `bash Tests/run-offline.sh`，使用锁定版本的本地 SwiftState 源码、隔离的测试账本和临时编译目录。无需启动应用。详见[功能复测与界面验收清单](Tests/ACCEPTANCE.md)。

## Integration with other tools
### Event log
TomatoBar logs state transitions (including `pause` and `resume`) in JSON format to `~/Library/Containers/com.github.ivoronin.TomatoBar/Data/Library/Caches/TomatoBar.log`. Use this data to analyze your productivity and enrich other data sources.
### Starting and stopping the timer
TomatoBar can be controlled using `tomatobar://` URLs. To start or stop the timer from the command line, use `open tomatobar://startStop`.

## Older versions
Touch bar integration and older macOS versions (earlier than Big Sur) are supported by TomatoBar versions prior to 3.0

## Licenses
- 从 v3.9.0-zh 起，仅本分支有权独立授权的新增部分采用[非商业使用许可](LICENSE)。原版、此前发布的 MIT 内容及旧版本保留原许可。
- The upstream MIT license remains in [LICENSE](LICENSE). New, independently licensable fork contributions from v3.9.0-zh are for noncommercial use only without prior written permission.
- Timer sounds are licensed from buddhabeats. See [third-party notices](THIRD_PARTY_NOTICES.txt).
