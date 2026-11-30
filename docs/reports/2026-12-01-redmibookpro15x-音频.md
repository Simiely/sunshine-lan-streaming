---
id: streaming.audio-dual-fix-redmibookpro15x-20261201
title: 串流时本机自动静音跑通了：prep 命令确实落在交互会话，但 pnputil 安装路径还没验
summary: 2026-12-01 在 redmibookpro15x 上把「客户端有声、宿主同时外放」修成串流即静音、断开即恢复；确认 global_prep_cmd 能改到当前用户默认输出，同时留下 pnputil 建 ROOT 设备节点未在干净机复测的缺口。
type: reference
kind: report
status: active
owner: "@simiely"
tier: normal
topics: [streaming, hardware]
source_type: doc
source: docs/音频双份输出.md
last_reviewed: 2026-12-01
related:
  - streaming.audio-dual-output:see-also
  - streaming.config-inventory:see-also
---
# 串流时本机自动静音跑通了：prep 命令确实落在交互会话，但 pnputil 安装路径还没验

**TL;DR**：iPad 串流时宿主笔记本同时外放，根因是 `virtual_sink` 只改采集口、不改系统默认输出。补一块 Steam Streaming Speakers 虚拟声卡 + `global_prep_cmd` 切默认设备后，**串流开始自动静音、结束自动恢复**，两个方向都实测成立。**关键结论：`global_prep_cmd` 由 `LocalSystem` 服务拉起，但确实作用到了当前登录用户的音频策略**——这条之前只是默示假设。

## 一、环境

| 项 | 值 |
|---|---|
| 宿主 | Redmi Book Pro 15，COMPUTERNAME `REDMIBOOKPRO15X`，device_id `redmibookpro15x` |
| 系统 | Windows 11 IoT 企业版 LTSC 10.0.26100 |
| 显卡 / 物理屏 | AMD Radeon 780M，单屏 3200×2000（另有 MTT VDD 作为串流捕获面） |
| 宿主版本 | Sunshine `2026.516.143833` |
| 音频硬件 | Senary Audio（内置扬声器，默认端点） |
| 客户端 | Moonlight / iPad |

## 二、现象与判据

**现象**：客户端有声音，宿主笔记本扬声器**同时**在放，内容一致、略有前后差。

**判据一 —— 采集是回环，不是截走**。`sunshine.log` 每次会话都有：

```
Audio mixer format is 32-bit, 48000 Hz, no resampling needed
Audio capture format is [F32 48000 2.0]
```

WASAPI 回环抓的是默认播放设备混音后的输出，属于旁路监听，所以本机必然照常发声。

**判据二 —— `virtual_sink` 被读取，但默认输出没被切走**。配置写上之后日志明确认了键：

```
[2026-12-01 00:04:20.767]: Info: config: 'virtual_sink' = Steam Streaming Speakers
```

同一时刻用 CoreAudio 查默认端点：

```
Default(Console)   : Senary Audio (扬声器)
Default(Multimedia): Senary Audio (扬声器)
```

**这两条同时成立，就是双份声音**。"配置被读到"和"配置生效"在 Sunshine 的音频路径上不是一回事——这是本节最该记住的一句。

## 三、修复

| 步骤 | 做法 | 结果 |
|---|---|---|
| 1. 装虚拟声卡 | `SteamStreamingSpeakers.inf` 右键 → 安装（驱动 17.56.13.764，不需要 Steam 客户端） | 设备 `ROOT\STEAMSTREAMINGSPEAKERS\0000`，状态 `OK` |
| 2. 采集口 | `virtual_sink = Steam Streaming Speakers` | 日志确认被读取 |
| 3. 静音动作 | `global_prep_cmd` 的 do/undo 各调一个 bat，内部走 `IPolicyConfig::SetDefaultEndpoint` | `SetDefault role=0/1/2 hr=0`，三个 role 全切 |
| 4. 记录物理设备 | 安装时 `-Action Record` 写入 `physical-device.txt`（无 BOM UTF8） | 断开时按记录切回，不写死设备名 |

一个细节：切换必须**三个 role 全切**（Console / Multimedia / Communications）。只切 Console 时，走 `eMultimedia` 的程序仍会从物理声卡出声，症状是"有时候静音有时候不静音"。

## 四、实测结果

| 动作 | 观测 | 结论 |
|---|---|---|
| iPad 开始串流 | 笔记本扬声器立刻静音，iPad 有声音 | do 方向成立 |
| 结束串流 | 笔记本恢复外放 | undo 方向成立 |

这是 `K-04` 的判据来源。**本轮验证用的 `global_prep_cmd` 指向 `%LOCALAPPDATA%\SunshineAudio\to_*.bat`（手工临时部署）**；随后落进仓库的 `ProgramData\sunshine-lan-streaming\bin\` 版本是同一份脚本换目录，单独测过 `to_steam.bat` / `to_speaker.bat` 双向 `hr=0`，但**没有以 ProgramData 路径完整跑过一轮串流**。

## 五、缺口与边界

**pnputil 建 ROOT 设备节点这条路没验。** 本轮装驱动用的是右键 inf（走 `InstallHinfSection`），而 `Install.ps1` 的 5c 步用的是 `pnputil /add-driver <inf> /install`。该 inf 带 `[DeviceInstall32] AddDevice=ROOT\SteamStreamingSpeakers\0000`，按文档应该能建出节点，但**首次干净机部署时必须以 5c 步的真实输出为准**。若 pnputil 只入库不建节点，5c 会报"60 秒内设备节点未出现"，那时按提示回落到右键安装。

**`virtual_sink` 失效是否与系统版本相关，没做对照。** 本机是 Win11 26100 + Sunshine 2026.516。别的版本组合上它可能正常工作，所以不要把"必须配 prep 命令"当成跨版本结论——先按本报告的判据二验一遍。

**只在这一台机器上复现过。** `global_prep_cmd` 能落到交互会话这个结论来自本机单点实测；不同机器若启用了多用户会话或服务运行账户被改动，需要重新验。

## 六、复核命令

```powershell
# 串流进行中执行：Default(Console) 应显示 Steam Streaming Speakers
powershell -ExecutionPolicy Bypass -File "%ProgramData%\sunshine-lan-streaming\bin\Switch-AudioDevice.ps1" -Action List

# 结束会话后再执行：应回到物理扬声器
```

静态侧用 `Get-Baseline.ps1` 的 `K-01`~`K-04` 对账。
