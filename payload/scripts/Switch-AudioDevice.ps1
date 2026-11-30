#Requires -Version 5.1
<#
.SYNOPSIS
    列出或切换 Windows 默认音频输出设备（不依赖任何第三方工具）。

.DESCRIPTION
    Sunshine 的 virtual_sink 只负责「从哪块设备采集」，并不会把系统默认输出
    切过去；Windows 11 26100 上实测连切都没切（详见 docs/音频双份输出.md）。
    所以「串流时本机静音」必须由外部把默认播放设备切到虚拟声卡，本脚本就是
    那个外部动作。

    实现走 CoreAudio 的 IPolicyConfig::SetDefaultEndpoint，一次切三个角色
    （Console / Multimedia / Communications）—— 只切 Console 的话，部分游戏
    走 eMultimedia 仍会从物理声卡出声。

.为什么不用现成工具
    nircmd / SoundVolumeView / AudioDeviceCmdlets 都能做这件事，但都要额外
    下载。nirsoft.net 在本机网络环境下 curl 直接失败（HTTP 000），
    PSGallery 也不稳定。CoreAudio 是系统自带，零依赖、零体积。

.PARAMETER Action
    List    —— 打印当前默认设备与所有活动播放设备。
    Set     —— 把默认设备切换到 -Name 匹配的设备。
    Record  —— 把当前默认设备名记入 physical-device.txt，供 Restore 使用。
    Restore —— 切回 Record 记下的设备（物理扬声器）。没记录时直接失败，
               不做猜测。

.PARAMETER Name
    Set 时的设备名关键字，按包含匹配。例如 'Steam Streaming Speakers'。

.EXAMPLE
    powershell -ExecutionPolicy Bypass -File Switch-AudioDevice.ps1 -Action List

.EXAMPLE
    powershell -ExecutionPolicy Bypass -File Switch-AudioDevice.ps1 -Action Set -Name "Steam Streaming Speakers"

.NOTES
    为什么不把物理设备名写死在 bat 里：设备名随机器而异（本机是
    「Senary Audio (扬声器)」，4070S 那台是 Realtek），插拔耳机还会变。
    所以安装时记一次，串流结束按记录切回。
#>
[CmdletBinding()]
param(
    [ValidateSet('List', 'Set', 'Record', 'Restore')]
    [string]$Action = 'List',
    [string]$Name = ''
)

$ErrorActionPreference = 'Stop'

# ---------- CoreAudio 互操作 ----------
# 注意 IMMDeviceEnumerator 的方法顺序必须与 vtable 完全一致：
#   EnumAudioEndpoints, GetDefaultAudioEndpoint, GetDevice,
#   RegisterEndpointNotificationCallback, UnregisterEndpointNotificationCallback
# 曾经把 EnumAudioEndpoints 写在最后，结果所有方法整体错位一格，
# 报错是「QI 到 IMMDeviceCollection 失败 E_NOINTERFACE」，看起来像 IID 写错了。
Add-Type -TypeDefinition @'
using System;
using System.Collections.Generic;
using System.Runtime.InteropServices;

namespace SunshineAudio {
  [ComImport, Guid("BCDE0395-E52F-467C-8E3D-C4579291692E")]
  public class MMDeviceEnumeratorComObject { }

  [ComImport, Guid("A95664D2-9614-4F35-A746-DE8DB63617E6"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
  public interface IMMDeviceEnumerator {
    int EnumAudioEndpoints(int dataFlow, int stateMask, out IMMDeviceCollection ppDevices);
    int GetDefaultAudioEndpoint(int dataFlow, int role, out IMMDevice ppDevice);
    int GetDevice([MarshalAs(UnmanagedType.LPWStr)] string id, out IMMDevice ppDevice);
    int RegisterEndpointNotificationCallback(IntPtr p);
    int UnregisterEndpointNotificationCallback(IntPtr p);
  }

  [ComImport, Guid("0BD7A1BE-7A1A-44DB-8397-CC5392387B5E"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
  public interface IMMDeviceCollection {
    int GetCount(out int pcDevices);
    int Item(int nDevice, out IMMDevice ppDevice);
  }

  [ComImport, Guid("D666063F-1587-4E43-81F1-B948E807363F"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
  public interface IMMDevice {
    int Activate(ref Guid iid, int dwClsCtx, IntPtr pActivationParams, [MarshalAs(UnmanagedType.IUnknown)] out object ppInterface);
    int OpenPropertyStore(int stgmAccess, out IntPtr ppProperties);
    int GetId([MarshalAs(UnmanagedType.LPWStr)] out string ppstrId);
    int GetState(out int pdwState);
  }

  [StructLayout(LayoutKind.Sequential, Pack = 4)]
  public struct PROPERTYKEY {
    public Guid fmtid;
    public int pid;
  }

  // vtable 顺序同样不能改；SetDefaultEndpoint 之后还有 SetEndpointVisibility，
  // 少写一个不会崩，但签名错位会。
  [ComImport, Guid("f8679f50-850a-41cf-9c72-430f290290c8"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
  public interface IPolicyConfig {
    int GetMixFormat([MarshalAs(UnmanagedType.LPWStr)] string pszDeviceName, out IntPtr ppFormat);
    int GetDeviceFormat([MarshalAs(UnmanagedType.LPWStr)] string pszDeviceName, int bDefault, out IntPtr ppFormat);
    int ResetDeviceFormat([MarshalAs(UnmanagedType.LPWStr)] string pszDeviceName);
    int SetDeviceFormat([MarshalAs(UnmanagedType.LPWStr)] string pszDeviceName, IntPtr pEndpointFormat, IntPtr pMixFormat);
    int GetProcessingPeriod([MarshalAs(UnmanagedType.LPWStr)] string pszDeviceName, int bDefault, out long pmftDefaultPeriod, out long pmftMinimumPeriod);
    int SetProcessingPeriod([MarshalAs(UnmanagedType.LPWStr)] string pszDeviceName, ref long pmftPeriod);
    int GetShareMode([MarshalAs(UnmanagedType.LPWStr)] string pszDeviceName, out IntPtr pMode);
    int SetShareMode([MarshalAs(UnmanagedType.LPWStr)] string pszDeviceName, IntPtr pMode);
    int GetPropertyValue([MarshalAs(UnmanagedType.LPWStr)] string pszDeviceName, ref PROPERTYKEY key, out IntPtr pv);
    int SetPropertyValue([MarshalAs(UnmanagedType.LPWStr)] string pszDeviceName, ref PROPERTYKEY key, IntPtr pv);
    int SetDefaultEndpoint([MarshalAs(UnmanagedType.LPWStr)] string pszDeviceName, int role);
    int SetEndpointVisibility([MarshalAs(UnmanagedType.LPWStr)] string pszDeviceName, int bVisible);
  }

  public static class Bridge {
    public static IMMDeviceEnumerator Enumerator() {
      return (IMMDeviceEnumerator)(new MMDeviceEnumeratorComObject());
    }

    public static string IdOf(IMMDevice dev) {
      string id;
      dev.GetId(out id);
      return id;
    }

    public static string DefaultId(int role) {
      IMMDevice dev;
      Enumerator().GetDefaultAudioEndpoint(0, role, out dev);
      return dev == null ? "" : IdOf(dev);
    }

    public static List<string> ActiveIds() {
      var list = new List<string>();
      IMMDeviceCollection coll;
      int hr = Enumerator().EnumAudioEndpoints(0, 1, out coll);
      if (hr != 0 || coll == null) return list;
      int cnt;
      coll.GetCount(out cnt);
      for (int i = 0; i < cnt; i++) {
        IMMDevice d;
        coll.Item(i, out d);
        if (d != null) list.Add(IdOf(d));
      }
      return list;
    }

    public static int SetDefault(string deviceId, int role) {
      object obj = Activator.CreateInstance(Type.GetTypeFromCLSID(new Guid("870af99c-171d-4f9e-af0d-e63df40c2bc9"), true));
      int hr = ((IPolicyConfig)obj).SetDefaultEndpoint(deviceId, role);
      Marshal.ReleaseComObject(obj);
      return hr;
    }
  }
}
'@ -ErrorAction Stop

<#
    端点 ID 形如 {0.0.0.00000000}.{guid}，友好名要去 MMDevices 注册表里取。
    不走 IPropertyStore：PROPVARIANT 的封送在 PS 5.1 下要手写结构体，
    为读两个字符串不值当。
#>
function Get-EndpointName {
    param([string]$Id)
    if (-not $Id) { return '' }
    if ($Id -match '\{([0-9a-fA-F\-]{36})\}') {
        $guid = $Matches[1].ToLower()
        $path = "HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\MMDevices\Audio\Render\{$guid}\Properties"
        if (Test-Path -LiteralPath $path) {
            $props  = Get-ItemProperty -LiteralPath $path -ErrorAction SilentlyContinue
            $device = $props.'{b3f8fa53-0004-438e-9003-51a46e139bfc},6'   # 适配器名
            $friendly = $props.'{a45c254e-df1c-4efd-8020-67d146a850e0},2' # 端点名
            if ($friendly) { return "$device ($friendly)" }
        }
    }
    return $Id
}

$recordFile = Join-Path $PSScriptRoot 'physical-device.txt'
$ids        = [SunshineAudio.Bridge]::ActiveIds()
$defConsole = [SunshineAudio.Bridge]::DefaultId(0)
$defMulti   = [SunshineAudio.Bridge]::DefaultId(1)

# 记录文件含中文设备名（如「Senary Audio (扬声器)」），必须无 BOM UTF8。
# Set-Content -Encoding ASCII 会把它写成问号，-Encoding UTF8 又会带 BOM，
# 读回来首个字符变成 \uFEFF，匹配必然失败。
function Write-Record([string]$Text) {
    $utf8 = New-Object System.Text.UTF8Encoding($false)
    [System.IO.File]::WriteAllText($recordFile, $Text, $utf8)
}
function Read-Record {
    if (-not (Test-Path -LiteralPath $recordFile)) { return $null }
    return ([System.IO.File]::ReadAllText($recordFile)).Trim()
}

function Resolve-DeviceId {
    param([string]$Keyword)
    foreach ($id in $ids) {
        $nm = Get-EndpointName $id
        if ($nm -like "*$Keyword*") { return @{ Id = $id; Name = $nm } }
    }
    return $null
}

function Apply-Default {
    param([string]$DeviceId)
    $script:applyFailed = 0
    foreach ($role in 0, 1, 2) {
        $hr = [SunshineAudio.Bridge]::SetDefault($DeviceId, $role)
        if ($hr -ne 0) { $script:applyFailed++ }
        Write-Output ("SetDefault role={0} hr={1}" -f $role, $hr)
    }
    Write-Output ("NEW Default: " + (Get-EndpointName ([SunshineAudio.Bridge]::DefaultId(0))))
}

function Show-Devices {
    Write-Output '现有设备：'
    foreach ($id in $ids) { Write-Output ('  ' + (Get-EndpointName $id)) }
}

switch ($Action) {
    'List' {
        Write-Output "Default(Console)   : $(Get-EndpointName $defConsole)"
        Write-Output "Default(Multimedia): $(Get-EndpointName $defMulti)"
        Write-Output '--- Active playback devices ---'
        foreach ($id in $ids) {
            $mark = ''
            if ($id -eq $defConsole) { $mark += '[DEFAULT-CONSOLE] ' }
            if ($id -eq $defMulti)   { $mark += '[DEFAULT-MULTI] ' }
            Write-Output ("{0}{1}" -f $mark, (Get-EndpointName $id))
        }
    }

    'Record' {
        $cur = Get-EndpointName $defConsole
        if ($cur -match 'Steam Streaming|VB-Audio|CABLE') {
            # 已经是虚拟声卡时不要覆盖：重装场景下 Install.ps1 会再调一次
            # Record，若此时默认已是虚拟设备，写进去的"物理设备"就是假的，
            # 之后 Restore 会切到虚拟声卡，表现为"断开串流后笔记本依然没声音"。
            Write-Output "SKIP: 当前默认已是虚拟声卡（$cur），保留原有记录"
            $old = Read-Record
            if ($old) { Write-Output "existing: $old" }
            else { Write-Output 'WARN: 没有可用记录，Restore 将失败' }
        } else {
            Write-Record $cur
            Write-Output "RECORDED: $cur"
        }
    }

    'Restore' {
        $saved = Read-Record
        if (-not $saved) {
            Write-Output "NO RECORD: $recordFile 不存在或为空"
            exit 1
        }
        $hit = Resolve-DeviceId -Keyword $saved
        if (-not $hit) {
            Write-Output "NO MATCH: 记录里的「$saved」已不在设备列表"
            Show-Devices
            exit 1
        }
        Write-Output "MATCH: $($hit.Name)"
        Apply-Default -DeviceId $hit.Id
        if ($script:applyFailed -gt 0) { exit 1 }
    }

    'Set' {
        $hit = Resolve-DeviceId -Keyword $Name
        if (-not $hit) {
            Write-Output "NO MATCH: $Name"
            Show-Devices
            exit 1
        }
        Write-Output "MATCH: $($hit.Name)"
        Apply-Default -DeviceId $hit.Id
        if ($script:applyFailed -gt 0) { exit 1 }
    }
}
