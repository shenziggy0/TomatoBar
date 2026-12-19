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
Modified fork of [ivoronin/TomatoBar](https://github.com/ivoronin/TomatoBar) (MIT, © Ilya Voronin). Pomodoro mode is unchanged. This fork adds:

- **Count up.** The segmented control at the top of the popover switches between Pomodoro and a stopwatch. In count-up mode, Start runs from 0:00. Pause freezes the elapsed time, Resume continues from that value, and Stop ends the session. Switching modes stops the session that is running and keeps the study time already recorded. Pomodoro start and stop are unchanged.
- **Today's study.** Work intervals (including ones you stop early) and count-up sessions are added to a local-day total. Short and long breaks are not. The total is stored in UserDefaults under `dailyStudySeconds`, keyed by `yyyy-MM-dd`, so quitting the app does not clear it, and it resets when the local day changes. A session that crosses midnight is split across the two days. The popover always shows the total. **Clear today's study time** asks for confirmation, then zeros only today. Days older than 90 local days are removed automatically. Settings → Menu bar chooses whether the menu bar shows the current timer, today's total, or nothing. Settings → Exclude sleep from count-up leaves lid-close and system sleep out of the count-up clock and today's total. Pomodoro still uses its scheduled work end.

Download this fork's latest release <a href="https://github.com/shenziggy0/TomatoBar/releases/latest/">here</a>. Pushing a tag that matches `v*.*` (for example `v3.7.0-zh`) builds a GitHub Release and attaches `TomatoBar-<tag>.zip` and `TomatoBar-<tag>.dmg`. The app is signed ad-hoc, without a paid Apple Developer account. If macOS blocks it after download:

```
xattr -dr com.apple.quarantine /path/to/TomatoBar.app
```

本仓库是 [ivoronin/TomatoBar](https://github.com/ivoronin/TomatoBar) 的修改版。弹窗顶部可在「番茄钟」和「正计时」之间切换。正计时从 0:00 向上计时，可以暂停后继续，直到手动停止。菜单栏可以显示当前计时或「今日」学习时长（只计入番茄钟的工作时段和正计时，休息不计入）。时长按本地日期保存在 UserDefaults，退出重开不会丢失，过了零点自动从零开始；跨过午夜的计时会按两天拆开。可以确认后清零今日学习时长，超过 90 天的旧日期会自动清理。设置里可选择睡眠期间不计入正计时。发布标签形如 `v3.7.0-zh`。若下载后系统提示已损坏，先去掉隔离属性再打开：`xattr -dr com.apple.quarantine /path/to/TomatoBar.app`。

`brew install --cask tomatobar` installs the upstream app, not this fork.

## Integration with other tools
### Event log
TomatoBar logs state transitions in JSON format to `~/Library/Containers/com.github.ivoronin.TomatoBar/Data/Library/Caches/TomatoBar.log`. Use this data to analyze your productivity and enrich other data sources.
### Starting and stopping the timer
TomatoBar can be controlled using `tomatobar://` URLs. To start or stop the timer from the command line, use `open tomatobar://startStop`.

## Older versions
Touch bar integration and older macOS versions (earlier than Big Sur) are supported by TomatoBar versions prior to 3.0

## Licenses
 - Timer sounds are licensed from buddhabeats
