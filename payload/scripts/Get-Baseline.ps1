#Requires -Version 5.1
<#
.SYNOPSIS
    只读体检：按 docs/配置清单.md 的 40 项采集当前值，输出状态表。

.DESCRIPTION
    M2 产物。不需要管理员权限，不修改任何东西。
    能自动采集的项给出实测值与状态；依赖外部条件（路由器、手机、手柄）的项标为「需人工」。

.PARAMETER Json
    以 JSON 输出，便于其他脚本消费。

.PARAMETER Quiet
    只输出汇总行，不打印明细表。

.EXAMPLE
    powershell -ExecutionPolicy Bypass -File Get-Baseline.ps1
    powershell -ExecutionPolicy Bypass -File Get-Baseline.ps1 -Json
#>
[CmdletBinding()]
param(
    [switch]$Json,
    [switch]$Quiet,
    [string]$OutFile
)

$ErrorActionPreference = 'Continue'
# 共享层：设备 ID、指纹、配置覆盖（只读，不改系统）
. (Join-Path $PSScriptRoot '_Baseline.ps1')
$DeviceCfg = Get-DeviceConfig
$rows = New-Object System.Collections.ArrayList

function Add-Row {
    param([string]$Id, [string]$Item, [string]$Actual, [string]$Status, [string]$Note = '')
    [void]$rows.Add([pscustomobject]@{
        Id     = $Id
        Item   = $Item
        Actual = $Actual
        Status = $Status
        Note   = $Note
    })
}

$Conf = Join-Path $env:ProgramFiles 'Sunshine\config\sunshine.conf'
$ConfData = @{}
if (Test-Path $Conf) {
    foreach ($line in Get-Content $Conf -Encoding UTF8 -ErrorAction SilentlyContinue) {
        if ($line -match '^\s*([A-Za-z0-9_]+)\s*=\s*(.*?)\s*$') {
            $ConfData[$Matches[1]] = $Matches[2]
        }
    }
}

# ---------- A 版本与来源 ----------
$inst = Get-ItemProperty 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\*',
                         'HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall\*' -ErrorAction SilentlyContinue |
        Where-Object { $_.DisplayName -like '*Sunshine*' } | Select-Object -First 1
if ($inst) {
    Add-Row 'A-01' '宿主版本' "$($inst.DisplayVersion)" '✅' ''
} else {
    Add-Row 'A-01' '宿主版本' '未安装' '❓' ''
}

# A-02 只在安装包仍在时可校验。zip 装完后包可能已清理，属正常，不算失败。
$msiCandidates = @(
    (Join-Path $PSScriptRoot '..\..\dist\cache\Sunshine-Windows-AMD64-installer.msi'),
    (Join-Path $PSScriptRoot 'Sunshine-Windows-AMD64-installer.msi')
)
$msi = $msiCandidates | Where-Object { Test-Path $_ } | Select-Object -First 1
if ($msi) {
    $h = (Get-FileHash $msi -Algorithm SHA256).Hash.ToLower()
    Add-Row 'A-02' '安装包完整性' $h.Substring(0, 12) '✅' '仅显示前 12 位'
} else {
    Add-Row 'A-02' '安装包完整性' '安装包未保留' '⏸' '需要时按 manifest 重新下载'
}

$vdd = @(Get-PnpDevice -Class Display -ErrorAction SilentlyContinue |
         Where-Object { $_.FriendlyName -notmatch 'NVIDIA|Intel|AMD|Radeon' })
if ($vdd.Count -eq 0) {
    Add-Row 'A-03' '虚拟显示适配器' '0 个' '✅' ''
} else {
    Add-Row 'A-03' '虚拟显示适配器' "$($vdd.Count) 个" '⚠️' (($vdd.FriendlyName) -join ' / ')
}

$vigemSvc = Get-Service -Name 'ViGEmBus' -ErrorAction SilentlyContinue
$vigemUninst = Get-ItemProperty 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\*',
                                'HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall\*' -ErrorAction SilentlyContinue |
               Where-Object { $_.DisplayName -match 'ViGEm' } | Select-Object -First 1
# ViGEmBus 1.21 实测没有卸载登记项，只认卸载表会误判"未安装"，所以以服务为主。
if ($vigemSvc) {
    $vigemVer = if ($vigemUninst -and $vigemUninst.DisplayVersion) { [string]$vigemUninst.DisplayVersion } else { 'service' }
    Add-Row 'A-04' '虚拟手柄驱动' "$vigemVer（$($vigemSvc.Status)）" '✅' ''
} elseif ($vigemUninst) {
    Add-Row 'A-04' '虚拟手柄驱动' "$($vigemUninst.DisplayVersion)" '✅' ''
} else {
    Add-Row 'A-04' '虚拟手柄驱动' '未安装' '⏸' '无手柄需求则不必装'
}

# GPU 白名单来自设备配置；默认排除第三方虚拟适配器，避免把它当成宿主显卡
$gpuPattern = [string](Get-DeviceConfigValue -Name 'gpu_vendor_pattern' -Default '(?i)NVIDIA|AMD|Radeon|Intel' -Config $DeviceCfg)
$gpu = Get-CimInstance Win32_VideoController |
       Where-Object { $_.Name -match $gpuPattern -and $_.Name -notmatch '(?i)OrayIddDriver|RayLink|Virtual Display|MttVDD' } |
       Select-Object -First 1
if ($gpu) { Add-Row 'A-05' '显卡驱动' "$($gpu.DriverVersion)" '✅' $gpu.Name }

# ---------- B 服务 ----------
$svc = Get-Service SunshineService -ErrorAction SilentlyContinue
if ($svc) {
    Add-Row 'B-01' '服务在跑' "$($svc.Status)" $(if ($svc.Status -eq 'Running') { '✅' } else { '⚠️' })
    Add-Row 'B-02' '开机自启' "$($svc.StartType)" $(if ($svc.StartType -eq 'Automatic') { '✅' } else { '⚠️' })
    $wmi = Get-CimInstance Win32_Service -Filter "Name='SunshineService'" -ErrorAction SilentlyContinue
    if ($wmi) {
        Add-Row 'B-03' '运行账户' "$($wmi.StartName)" $(if ($wmi.StartName -eq 'LocalSystem') { '✅' } else { '⚠️' })
    }
} else {
    Add-Row 'B-01' '服务在跑' '服务不存在' '❓'
    Add-Row 'B-02' '开机自启' '服务不存在' '❓'
    Add-Row 'B-03' '运行账户' '服务不存在' '❓'
}

# ---------- C 端口与防火墙 ----------
$listen = @(Get-NetTCPConnection -State Listen -ErrorAction SilentlyContinue |
            Where-Object { $_.LocalPort -in 47984..47990 })
$ports = @($listen.LocalPort | Sort-Object -Unique)
$need = @(47984, 47989, 47990)
$missing = @($need | Where-Object { $_ -notin $ports })
if ($missing.Count -eq 0) {
    Add-Row 'C-01' '常驻端口' "$($ports -join ', ')" '✅' ''
} elseif ($ports.Count -gt 0) {
    Add-Row 'C-01' '常驻端口' "$($ports -join ', ')" '⚠️' "缺 $($missing -join ', ')"
} else {
    Add-Row 'C-01' '常驻端口' '无监听' '❓' ''
}

$fw = @(Get-NetFirewallRule -ErrorAction SilentlyContinue |
        Where-Object { $_.DisplayName -match 'Sunshine' -and $_.Enabled -eq 'True' })
if ($fw.Count -gt 0) { Add-Row 'C-02' '防火墙规则' "$($fw.Count) 条启用" '✅' '' }
else { Add-Row 'C-02' '防火墙规则' '无启用规则' '⚠️' '' }

Add-Row 'C-03' '路由器端口转发' '需人工核对' '❓' '登录路由器确认无 47984-47990 映射'

# ---------- D 网络 ----------
$ips = @(Get-NetIPAddress -AddressFamily IPv4 -ErrorAction SilentlyContinue |
         Where-Object { $_.IPAddress -notlike '127.*' -and $_.IPAddress -notlike '169.254.*' })
$nicDeny = [string](Get-DeviceConfigValue -Name 'nic_deny_pattern' -Default 'ZeroTier|VMware|Loopback|vgate|本地连接' -Config $DeviceCfg)
$biz = $ips | Where-Object { $_.InterfaceAlias -notmatch $nicDeny } | Select-Object -First 1
if ($biz) {
    # 只能证明宿主侧地址已识别；"与客户端同一广播域"必须由客户端侧验证，不能在这里判绿
    Add-Row 'D-01' '业务网段' "$($biz.IPAddress)/$($biz.PrefixLength)" '❓' "$($biz.InterfaceAlias)；需客户端侧确认同网段"
} else {
    Add-Row 'D-01' '业务网段' '未识别' '❓' ''
}

if ($ConfData.ContainsKey('origin_web_ui_allowed')) {
    Add-Row 'D-02' 'Web UI 来源' $ConfData['origin_web_ui_allowed'] $(if ($ConfData['origin_web_ui_allowed'] -eq 'lan') { '✅' } else { '⚠️' })
} else { Add-Row 'D-02' 'Web UI 来源' '未设置（默认 wan）' '⚠️' '' }

if ($ConfData.ContainsKey('upnp')) {
    Add-Row 'D-03' 'UPnP' $ConfData['upnp'] $(if ($ConfData['upnp'] -eq 'disabled') { '✅' } else { '⚠️' })
} else { Add-Row 'D-03' 'UPnP' '未设置（默认开启）' '⚠️' '' }

if ($ips.Count -le 1) {
    Add-Row 'D-04' '干扰网卡' '仅 1 个接口' '✅' ''
} else {
    Add-Row 'D-04' '干扰网卡' "$($ips.Count) 个接口" '⚠️' (($ips.InterfaceAlias) -join ', ')
}

# ---------- E 显示 ----------
# 判据是「活动显示输出数」，不是「显卡数」：一块屏可能同时被核显与独显枚举，
# 也可能真的接了两个输出。数错会直接影响 output_name 的选择，所以宁可标出来让人确认。
$activeMon = @(Get-CimInstance -Namespace root\wmi -ClassName WmiMonitorID -ErrorAction SilentlyContinue |
               Where-Object { $_.Active -eq $true })
$monNames = @($activeMon | ForEach-Object {
    ($_.UserFriendlyName | Where-Object { $_ -gt 0 } | ForEach-Object { [char]$_ }) -join ''
} | Sort-Object -Unique)
$pos = @(Get-CimInstance Win32_VideoController | Where-Object { $_.CurrentHorizontalResolution })
$res = ($pos | ForEach-Object { "$($_.CurrentHorizontalResolution)x$($_.CurrentVerticalResolution)@$($_.CurrentRefreshRate)" } | Sort-Object -Unique) -join ' + '

if ($activeMon.Count -eq 0) {
    Add-Row 'E-01' '活动显示输出' '无活动输出' '⚠️' '无头状态，需外部手段确认'
} elseif ($activeMon.Count -eq 1) {
    Add-Row 'E-01' '活动显示输出' "1 个（$($monNames -join ', ')）" '✅' $res
} else {
    Add-Row 'E-01' '活动显示输出' "$($activeMon.Count) 个" '⚠️' "同名屏多实例: $($monNames -join ', '); $res"
}

# E-02：vdd 方案下必须绑 device_id（GUID）。\\.\DISPLAYn 在设备重新启用后会变，
# Sunshine 找不到就静默回退物理屏——连接成功但分辨率不变，极难察觉。
if ($ConfData.ContainsKey('output_name')) {
    $on = [string]$ConfData['output_name']
    if (-not $on) {
        Add-Row 'E-02' '输出屏绑定' '空（自动）' '✅' ''
    } elseif ($on -match '^\{[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}\}$') {
        Add-Row 'E-02' '输出屏绑定' $on '✅' 'device_id，跨重启稳定'
    } elseif ($on -match '^\\\\.\\DISPLAY\d+$') {
        Add-Row 'E-02' '输出屏绑定' $on '⚠️' 'GDI 编号会变，重启后可能静默回退物理屏；改用 device_id'
    } else {
        Add-Row 'E-02' '输出屏绑定' $on '✅' ''
    }
} else { Add-Row 'E-02' '输出屏绑定' '空（自动）' '✅' '' }

# E-03：两种方案各有正确值——物理屏方案 disabled（不接管），
# 虚拟屏方案 ensure_only_display（连接时只留虚拟屏、断开回滚）。
# 只有 ensure_active / ensure_primary / verify_only 才是偏离。
if ($ConfData.ContainsKey('dd_configuration_option')) {
    $dd = [string]$ConfData['dd_configuration_option']
    if ($dd -eq 'disabled') {
        Add-Row 'E-03' '内置切屏' $dd '✅' '不接管拓扑'
    } elseif ($dd -eq 'ensure_only_display') {
        Add-Row 'E-03' '内置切屏' $dd '✅' '虚拟屏方案；回滚风险见 显示拓扑卡死'
    } else {
        Add-Row 'E-03' '内置切屏' $dd '⚠️' '非预期取值'
    }
} else { Add-Row 'E-03' '内置切屏' '未设置（默认 disabled）' '✅' '' }

$hdr = Get-ItemProperty 'HKLM:\SYSTEM\CurrentControlSet\Control\GraphicsDrivers' -Name EnableHDR -ErrorAction SilentlyContinue
if ($hdr) { Add-Row 'E-04' 'HDR' "$($hdr.EnableHDR)" '❓' '需在显示设置中确认实际状态' }
else { Add-Row 'E-04' 'HDR' '未显式设置' '❓' '需在显示设置中确认' }

# 最近一次串流会话的日志证据。E-05 与 F 组都能从这里判定，不必依赖 Web UI。
# 日志按固定宽度折行，先整段读入再去掉换行，避免正则被折断。
$LogPath  = Join-Path $env:ProgramFiles 'Sunshine\config\sunshine.log'
$LogRaw   = ''
if (Test-Path $LogPath) {
    $LogRaw = Get-Content $LogPath -Raw -Encoding UTF8 -ErrorAction SilentlyContinue
}
$SessionFlat = ''
if ($LogRaw) {
    $idx = $LogRaw.LastIndexOf('New streaming session started')
    if ($idx -ge 0) { $SessionFlat = ($LogRaw.Substring($idx) -replace "`r?`n", '') }
}

function Get-LogMatch {
    param([string]$Text, [string]$Pattern)
    if ([string]::IsNullOrEmpty($Text)) { return $null }
    $ms = [regex]::Matches($Text, $Pattern)
    if ($ms.Count -eq 0) { return $null }
    return $ms[$ms.Count - 1].Groups[1].Value
}

$hags = Get-ItemProperty 'HKLM:\SYSTEM\CurrentControlSet\Control\GraphicsDrivers' -Name HwSchMode -ErrorAction SilentlyContinue
$hagsOn = $LogRaw -match 'Active GPU has HAGS enabled'
if ($hags) {
    $hs = $hags.HwSchMode
    Add-Row 'E-05' 'HAGS' $(if ($hs -eq 1) { '1（关闭）' } else { "$hs（开启）" }) $(if ($hs -eq 1) { '✅' } else { '⚠️' }) '注册表 HwSchMode'
} elseif ($hagsOn) {
    Add-Row 'E-05' 'HAGS' '开启（注册表未设，日志确认）' '⚠️' 'Win11 缺省即开启；与串流编码冲突'
} else {
    Add-Row 'E-05' 'HAGS' '注册表未设且无串流记录' '❓' '完成一次串流后可自动判定'
}

# ---------- F 编码 ----------
$enc = Get-LogMatch -Text $SessionFlat -Pattern 'Creating encoder \[([a-z0-9_]+)\]'
if ($enc) {
    $note = if ($enc -match 'nvenc|amf|qsv|vaapi') { '硬件编码，取自最近一次串流日志' } else { '软件编码，延迟会明显偏高' }
    Add-Row 'F-01' '编码器' $enc $(if ($enc -match 'nvenc|amf|qsv|vaapi') { '✅' } else { '⚠️' }) $note
} else {
    Add-Row 'F-01' '编码器' '无串流记录' '❓' '完成一次串流后自动判定'
}

Add-Row 'F-02' '码率' '日志不含' '❓' 'Moonlight 客户端侧设置，需在手机上确认'

$fps = Get-LogMatch -Text $SessionFlat -Pattern 'Requested frame rate \[([^\]]+)\]'
if ($fps) { Add-Row 'F-03' '帧率' $fps '✅' '客户端请求值' }
else { Add-Row 'F-03' '帧率' '无串流记录' '❓' '' }

$coding = Get-LogMatch -Text $SessionFlat -Pattern 'Color coding: (.+?)\['
$depth  = Get-LogMatch -Text $SessionFlat -Pattern 'Color depth: (\d+-bit)'
if ($coding) {
    $c = $coding.Trim()
    if ($depth) { $c = "$c / $depth" }
    Add-Row 'F-04' '色彩' $c '✅' 'SDR 即未在链路上启用 HDR'
} else {
    Add-Row 'F-04' '色彩' '无串流记录' '❓' ''
}

# ---------- G 冲突软件 ----------
$map = @{ 'G-01' = @('AweSunService', '向日葵'); 'G-02' = @('RayLinkService', 'RayLink'); 'G-03' = @('ToDesk_Service', 'ToDesk') }
# 设备可追加/覆盖抢捕获服务名，不再让这台机器的三件套成为全局真相
$extraConflicts = Get-DeviceConfigValue -Name 'conflict_services' -Default @() -Config $DeviceCfg
foreach ($e in @($extraConflicts)) {
    if ($e.id -and $e.service) { $map[[string]$e.id] = @([string]$e.service, [string]$e.label) }
}
foreach ($k in @($map.Keys | Sort-Object)) {
    $name = $map[$k][0]; $label = $map[$k][1]
    $s = Get-Service $name -ErrorAction SilentlyContinue
    if (-not $s) { Add-Row $k $label '未安装' '✅' '' }
    elseif ($s.Status -eq 'Running') { Add-Row $k $label 'Running' '⚠️' '串流前应停用' }
    else { Add-Row $k $label "$($s.Status)" '✅' '' }
}

# ---------- H 电源与系统 ----------
$pcfg = (powercfg /a) -join "`n"
if ($pcfg -match '待机 \(S3\)' -or $pcfg -match '休眠') {
    Add-Row 'H-01' '睡眠/休眠' '可用' '⚠️' '串流宿主应禁用'
} else { Add-Row 'H-01' '睡眠/休眠' '已禁用' '✅' '' }
if ($pcfg -match '快速启动') {
    Add-Row 'H-02' '快速启动' '可用（即开启）' '⚠️' ''
} else { Add-Row 'H-02' '快速启动' '已关闭' '✅' '' }

$sac = Get-ItemProperty 'HKLM:\SYSTEM\CurrentControlSet\Control\CI\Policy' -Name VerifiedAndReputablePolicyState -ErrorAction SilentlyContinue
if ($sac) {
    Add-Row 'H-03' '智能应用控制' "$($sac.VerifiedAndReputablePolicyState)" $(if ($sac.VerifiedAndReputablePolicyState -eq 0) { '✅' } else { '⚠️' })
} else { Add-Row 'H-03' '智能应用控制' '未设置' '✅' '' }

# ---------- I / J 需人工 ----------
Add-Row 'I-01' '客户端版本' '需手机确认' '❓' 'Moonlight 需 ≥ 6.2.0'
Add-Row 'I-02' '客户端分辨率' '需手机确认' '❓' ''
Add-Row 'I-03' '客户端网络' '需手机确认' '❓' ''
Add-Row 'J-01' '配置快照' '需人工' '❓' 'config 目录备份'
Add-Row 'J-02' '显示快照' '需人工' '❓' '两份 cfg'
Add-Row 'J-03' '恢复演练' '需人工' '❓' ''

# ---------- K 音频 ----------
# K-02 与 K-03 必须成对：只有 virtual_sink 是本机与客户端一起出声，
# 只有 prep 命令是客户端没声音。两者都到齐才算过。
$audioDev = Get-PnpDevice -Class MEDIA -ErrorAction SilentlyContinue |
            Where-Object { $_.FriendlyName -match 'Steam Streaming Speakers' } |
            Select-Object -First 1
if ($audioDev -and $audioDev.Status -eq 'OK') {
    Add-Row 'K-01' '虚拟声卡设备' "$($audioDev.FriendlyName) / $($audioDev.Status)" '✅' ''
} elseif ($audioDev) {
    Add-Row 'K-01' '虚拟声卡设备' "$($audioDev.FriendlyName) / $($audioDev.Status)" '⚠️' '设备在但状态异常，重装驱动'
} else {
    Add-Row 'K-01' '虚拟声卡设备' '未找到' '⚠️' '解压 vendor 驱动包，右键 inf 安装'
}

$vs = $ConfData['virtual_sink']
if ($vs -eq 'Steam Streaming Speakers') {
    Add-Row 'K-02' '采集口绑定' $vs '✅' ''
} elseif ($vs) {
    Add-Row 'K-02' '采集口绑定' $vs '⚠️' '应为 Steam Streaming Speakers'
} else {
    Add-Row 'K-02' '采集口绑定' '(未配置)' '⚠️' '跑 Restore-Baseline.ps1'
}

$prepCmd  = $ConfData['global_prep_cmd']
$audioBin = Join-Path $env:ProgramData 'sunshine-lan-streaming\bin'
$hasSteamBat = Test-Path -LiteralPath (Join-Path $audioBin 'to_steam.bat')
$hasLocalBat = Test-Path -LiteralPath (Join-Path $audioBin 'to_speaker.bat')
$hasSwitcher = Test-Path -LiteralPath (Join-Path $audioBin 'Switch-AudioDevice.ps1')
if ($prepCmd -and $hasSteamBat -and $hasLocalBat -and $hasSwitcher) {
    Add-Row 'K-03' '静音挂钩' 'prep 已配，bat 与脚本均在位' '✅' ''
} elseif ($prepCmd) {
    Add-Row 'K-03' '静音挂钩' "prep 已配但缺文件（steam=$hasSteamBat speaker=$hasLocalBat ps1=$hasSwitcher）" '⚠️' '重跑 Install.ps1'
} else {
    Add-Row 'K-03' '静音挂钩' '(未配置)' '⚠️' '重跑 Install.ps1'
}

Add-Row 'K-04' '默认输出切换' '需串流中实测' '❓' '串流中跑 Switch-AudioDevice.ps1 -Action List'

# ---------- 输出 ----------
$ok = @($rows | Where-Object { $_.Status -eq '✅' }).Count
$warn = @($rows | Where-Object { $_.Status -eq '⚠️' }).Count
$unk = @($rows | Where-Object { $_.Status -in @('❓', '⏸') }).Count

$result = [pscustomobject]@{
    timestamp   = (Get-Date -Format 'yyyy-MM-dd HH:mm:ss')
    device_id   = Get-DeviceId
    host        = $env:COMPUTERNAME
    fingerprint = Get-DeviceFingerprint
    summary     = [pscustomobject]@{ ok = $ok; warn = $warn; unknown = $unk; total = $rows.Count }
    checks      = $rows
}
$jsonText = $result | ConvertTo-Json -Depth 8
if ($OutFile) {
    $dir = Split-Path -Parent $OutFile
    if ($dir -and -not (Test-Path -LiteralPath $dir)) { New-Item -ItemType Directory -Path $dir -Force | Out-Null }
    [System.IO.File]::WriteAllText($OutFile, $jsonText, (New-Object System.Text.UTF8Encoding($false)))
    Write-Host "体检快照已写入: $OutFile"
}
if ($Json) {
    $jsonText
    exit 0
}

if (-not $Quiet) {
    Write-Host ""
    Write-Host "==== 配置体检 · $env:COMPUTERNAME · $(Get-Date -Format 'yyyy-MM-dd HH:mm') ====" -ForegroundColor White
    Write-Host ""
    # 逐行输出而非 Format-Table：中文与符号混排时 Format-Table 的列宽计算会错位
    foreach ($r in $rows) {
        $color = switch ($r.Status) {
            '✅'    { 'Green' }
            '⚠️'    { 'Yellow' }
            '⏸'    { 'DarkGray' }
            default { 'Gray' }
        }
        $line = "{0}  {1}  |  {2}  |  {3}" -f $r.Id, $r.Item, $r.Actual, $r.Status
        if ($r.Note) { $line = "$line  |  $($r.Note)" }
        Write-Host $line -ForegroundColor $color
    }
    Write-Host ""
}

Write-Host ("合格 {0} · 偏离 {1} · 待测 {2} · 共 {3}" -f $ok, $warn, $unk, $rows.Count) -ForegroundColor $(if ($warn -gt 0) { 'Yellow' } else { 'Green' })
exit 0
