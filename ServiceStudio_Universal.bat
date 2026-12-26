@echo off
setlocal EnableExtensions
chcp 65001 >nul
title ServiceStudio Universal - Windows Full-Privilege Service and App Control
REM Publisher: Zerdinand

set "BAT_SELF=%~f0"
set "BAT_UPDATED=0"
for %%A in (%*) do (
    if /i "%%~A"=="--updated" set "BAT_UPDATED=1"
)
REM --- Prefer modern PowerShell 7+ (pwsh.exe), fall back to Windows PowerShell 5.1 ---
set "POWERSHELL_EXE="
for /f "delims=" %%P in ('where pwsh.exe 2^>nul') do if not defined POWERSHELL_EXE set "POWERSHELL_EXE=%%P"
if not defined POWERSHELL_EXE if exist "%ProgramFiles%\PowerShell\7\pwsh.exe" set "POWERSHELL_EXE=%ProgramFiles%\PowerShell\7\pwsh.exe"
if not defined POWERSHELL_EXE if exist "%ProgramFiles%\PowerShell\7-preview\pwsh.exe" set "POWERSHELL_EXE=%ProgramFiles%\PowerShell\7-preview\pwsh.exe"
if not defined POWERSHELL_EXE if exist "%LOCALAPPDATA%\Microsoft\PowerShell\pwsh.exe" set "POWERSHELL_EXE=%LOCALAPPDATA%\Microsoft\PowerShell\pwsh.exe"
if not defined POWERSHELL_EXE if exist "%ProgramFiles(x86)%\PowerShell\7\pwsh.exe" set "POWERSHELL_EXE=%ProgramFiles(x86)%\PowerShell\7\pwsh.exe"
if not defined POWERSHELL_EXE set "POWERSHELL_EXE=%SystemRoot%\System32\WindowsPowerShell\v1.0\powershell.exe"
if not exist "%POWERSHELL_EXE%" set "POWERSHELL_EXE=powershell.exe"

REM --- Auto-elevate to Administrator without changing ExecutionPolicy ---
fltmc >nul 2>&1
if %errorlevel% neq 0 (
    echo [ServiceStudio] Requesting Administrator privileges...
    if "%BAT_UPDATED%"=="1" (
        "%POWERSHELL_EXE%" -NoProfile -ExecutionPolicy Bypass -Command "try { $d=[System.IO.Path]::GetDirectoryName($env:BAT_SELF); Start-Process -FilePath $env:BAT_SELF -ArgumentList '--updated' -Verb RunAs -WorkingDirectory $d } catch { Write-Host ('[ERROR] ' + $_.Exception.Message) -ForegroundColor Red; Read-Host 'Press Enter to exit' }"
    ) else (
        "%POWERSHELL_EXE%" -NoProfile -ExecutionPolicy Bypass -Command "try { $d=[System.IO.Path]::GetDirectoryName($env:BAT_SELF); Start-Process -FilePath $env:BAT_SELF -Verb RunAs -WorkingDirectory $d } catch { Write-Host ('[ERROR] ' + $_.Exception.Message) -ForegroundColor Red; Read-Host 'Press Enter to exit' }"
    )
    if %errorlevel% neq 0 (
        echo [ERROR] Administrator elevation was denied or failed.
        pause
    )
    exit /b
)

REM --- Safely load UTF-8 PowerShell payload after marker (zero CMD parse errors) ---
"%POWERSHELL_EXE%" -NoProfile -STA -ExecutionPolicy Bypass -Command "$ErrorActionPreference='Stop'; try { $self=$env:BAT_SELF; $raw=[System.IO.File]::ReadAllText($self,[System.Text.Encoding]::UTF8); $m='::#__PS_'+'PAYLOAD_START__'; $idx=$raw.IndexOf([string][char]10 + $m); if($idx -lt 0){ throw 'Embedded PowerShell payload marker not found.' }; $nl=$raw.IndexOf([string][char]10, $idx + 1); if($nl -lt 0){ throw 'Payload body missing after marker.' }; $code=$raw.Substring($nl + 1); [scriptblock]::Create($code).Invoke() } catch { Write-Host ''; Write-Host ('[FATAL ERROR] ' + $_.Exception.Message) -ForegroundColor Red; if($_.InvocationInfo -and $_.InvocationInfo.PositionMessage){ Write-Host $_.InvocationInfo.PositionMessage -ForegroundColor DarkYellow }; if($_.ScriptStackTrace){ Write-Host $_.ScriptStackTrace -ForegroundColor DarkRed }; Write-Host ''; Read-Host 'Press Enter to exit' }"
if %errorlevel% neq 0 (
    echo.
    echo [ERROR] ServiceStudio exited with error code %errorlevel%.
    pause
)
exit /b

::#__PS_PAYLOAD_START__
# ==============================================================================
# ServiceStudio Universal - Embedded PowerShell + WPF + C# Token Engine
# Compatible with Windows 7 / 10 / 11 and future Windows builds
# ==============================================================================
# ==============================================================================
# GitHub Releases API Auto-Update Config (auto-increment version on --updated)
# ==============================================================================
$Script:GithubApiUrl = "https://api.github.com/repos/Lerdinand/ServiceStudio/releases/latest"
$script:UpdateRegPath = 'HKCU:\Software\ServiceStudio'
$script:LaunchedUpdated = ($env:BAT_UPDATED -eq '1') -or ($args -contains '--updated') -or ([Environment]::GetCommandLineArgs() -contains '--updated')

Set-StrictMode -Off
$ErrorActionPreference = 'Continue'

try {
    Add-Type -AssemblyName PresentationFramework, PresentationCore, WindowsBase, System.Windows.Forms, System.Drawing -ErrorAction Stop
} catch {
    Write-Host "[ERROR] Failed to load WPF assemblies: $($_.Exception.Message)" -ForegroundColor Red
    Read-Host "Press Enter to exit"
    exit 1
}

try {
    if ($PSVersionTable.PSEdition -eq 'Core') {
        Add-Type -AssemblyName System.ServiceProcess.ServiceController -ErrorAction SilentlyContinue
    } else {
        Add-Type -AssemblyName System.ServiceProcess -ErrorAction SilentlyContinue
    }
} catch { }

# --- Mandatory safe hex-to-Brush helper with cache + Freeze (zero lag, no InvalidCastException) ---
$script:BrushConverter = New-Object Windows.Media.BrushConverter
$script:BrushCache = @{}
function New-HexBrush {
    param([Parameter(Mandatory=$true)][string]$Hex)
    if ($script:BrushCache.ContainsKey($Hex)) {
        return $script:BrushCache[$Hex]
    }
    $brush = [System.Windows.Media.Brush]$script:BrushConverter.ConvertFromString($Hex)
    if ($null -ne $brush -and $brush.CanFreeze) {
        $brush.Freeze()
    }
    $script:BrushCache[$Hex] = $brush
    return $brush
}

# --- Safe property reader (prevents missing-property errors on real HKLM keys) ---
function Get-PropVal {
    param($Obj, [string]$Name, $Default = $null)
    if ($null -eq $Obj) { return $Default }
    $p = $Obj.PSObject.Properties[$Name]
    if ($null -ne $p -and $null -ne $p.Value) { return $p.Value }
    return $Default
}

# --- Safe UTF-8 JSON State Paths ---
$script:UninstalledLogPath = Join-Path $env:ProgramData 'ServiceStudio_Uninstalled.json'
$script:SnapshotPath = Join-Path $env:ProgramData 'ServiceStudio_SettingsSnapshot.json'
$script:LockStatePath = Join-Path $env:ProgramData 'ServiceStudio_LockState.json'
$script:TriggerBackupDir = Join-Path $env:ProgramData 'ServiceStudio_TriggerBackups'

# --- Registry Auto-Increment Version & SHA256 Helpers ---
function Ensure-UpdateRegKey {
    if (-not (Test-Path $script:UpdateRegPath)) {
        try { New-Item -Path $script:UpdateRegPath -Force | Out-Null } catch { }
    }
}

function Get-NormalizedAppVersion {
    param([string]$Ver)
    if ([string]::IsNullOrWhiteSpace($Ver)) { return '' }
    $clean = $Ver.Trim()
    if ($clean -match '^[vV](.+)$') { $clean = $matches[1].Trim() }
    if ($clean -match '^(\d+(?:\.\d+){0,3})') {
        $parts = $matches[1].Split('.')
        if ($parts.Length -eq 1) { return "$($parts[0]).0.0" }
        if ($parts.Length -eq 2) { return "$($parts[0]).$($parts[1]).0" }
        if ($parts.Length -eq 3) { return "$($parts[0]).$($parts[1]).$($parts[2])" }
        return "$($parts[0]).$($parts[1]).$($parts[2]).$($parts[3])"
    }
    return ''
}

function Compare-AppVersions {
    param([string]$LocalVer, [string]$RemoteVer)
    $lNorm = Get-NormalizedAppVersion $LocalVer
    $rNorm = Get-NormalizedAppVersion $RemoteVer
    if ([string]::IsNullOrWhiteSpace($lNorm) -or [string]::IsNullOrWhiteSpace($rNorm)) { return 0 }
    try {
        $lp = $lNorm.Split('.')
        $rp = $rNorm.Split('.')
        $lMaj = [int]$lp[0]; $lMin = [int]$lp[1]; $lBld = if ($lp.Length -ge 3) { [int]$lp[2] } else { 0 }; $lRev = if ($lp.Length -ge 4) { [int]$lp[3] } else { 0 }
        $rMaj = [int]$rp[0]; $rMin = [int]$rp[1]; $rBld = if ($rp.Length -ge 3) { [int]$rp[2] } else { 0 }; $rRev = if ($rp.Length -ge 4) { [int]$rp[3] } else { 0 }
        $vLocal = New-Object System.Version($lMaj, $lMin, $lBld, $lRev)
        $vRemote = New-Object System.Version($rMaj, $rMin, $rBld, $rRev)
        return $vRemote.CompareTo($vLocal)
    } catch {
        return 0
    }
}

function Get-AppCurrentVersion {
    Ensure-UpdateRegKey
    try {
        $prop = Get-ItemProperty -Path $script:UpdateRegPath -Name 'CurrentVersion' -ErrorAction SilentlyContinue
        if ($null -ne $prop -and $prop.CurrentVersion) {
            $norm = Get-NormalizedAppVersion ([string]$prop.CurrentVersion)
            if (-not [string]::IsNullOrWhiteSpace($norm)) { return $norm }
        }
    } catch { }
    try { Set-ItemProperty -Path $script:UpdateRegPath -Name 'CurrentVersion' -Value '1.0.0' -ErrorAction SilentlyContinue } catch { }
    return '1.0.0'
}

function Set-AppCurrentVersion {
    param([string]$Ver)
    Ensure-UpdateRegKey
    try { Set-ItemProperty -Path $script:UpdateRegPath -Name 'CurrentVersion' -Value $Ver -ErrorAction SilentlyContinue } catch { }
}

function Get-AppPendingVersion {
    Ensure-UpdateRegKey
    try {
        $prop = Get-ItemProperty -Path $script:UpdateRegPath -Name 'PendingVersion' -ErrorAction SilentlyContinue
        if ($null -ne $prop -and $prop.PendingVersion) {
            return [string]$prop.PendingVersion
        }
    } catch { }
    return ''
}

function Set-AppPendingVersion {
    param([string]$Ver)
    Ensure-UpdateRegKey
    try { Set-ItemProperty -Path $script:UpdateRegPath -Name 'PendingVersion' -Value $Ver -ErrorAction SilentlyContinue } catch { }
}

function Clear-AppPendingVersion {
    try { Remove-ItemProperty -Path $script:UpdateRegPath -Name 'PendingVersion' -ErrorAction SilentlyContinue } catch { }
}

function Get-AppNotifiedVersion {
    Ensure-UpdateRegKey
    try {
        $prop = Get-ItemProperty -Path $script:UpdateRegPath -Name 'NotifiedVersion' -ErrorAction SilentlyContinue
        if ($null -ne $prop -and $prop.NotifiedVersion) {
            return [string]$prop.NotifiedVersion
        }
    } catch { }
    return ''
}

function Set-AppNotifiedVersion {
    param([string]$Ver)
    Ensure-UpdateRegKey
    try { Set-ItemProperty -Path $script:UpdateRegPath -Name 'NotifiedVersion' -Value $Ver -ErrorAction SilentlyContinue } catch { }
}

function Step-AppPatchVersion {
    param([string]$Ver)
    if ($Ver -match '^(\d+)\.(\d+)\.(\d+)$') {
        $maj = [int]$matches[1]
        $min = [int]$matches[2]
        $pat = [int]$matches[3] + 1
        return "$maj.$min.$pat"
    }
    return '1.0.1'
}

function Get-FileSha256Hex {
    param([string]$Path)
    if (-not (Test-Path $Path)) { return '' }
    try {
        if (Get-Command Get-FileHash -ErrorAction SilentlyContinue) {
            return (Get-FileHash -Path $Path -Algorithm SHA256 -ErrorAction Stop).Hash.ToUpperInvariant()
        }
    } catch { }
    $sha = [System.Security.Cryptography.SHA256]::Create()
    $fs = [System.IO.File]::OpenRead($Path)
    try {
        $hash = $sha.ComputeHash($fs)
        return ([System.BitConverter]::ToString($hash) -replace '-', '').ToUpperInvariant()
    } finally {
        $fs.Dispose()
        $sha.Dispose()
    }
}

$script:CurrentVersion = Get-AppCurrentVersion

# --- Embedded C# Windows API Privilege & TrustedInstaller/SYSTEM Engine ---
$csharpSource = @'
using System;
using System.Diagnostics;
using System.Runtime.InteropServices;
using System.Security.Principal;
using System.ServiceProcess;
using Microsoft.Win32;
using System.Security.AccessControl;

namespace ServiceStudio.Security {
    public static class TokenEngine {
        [DllImport("advapi32.dll", SetLastError = true)]
        static extern bool OpenProcessToken(IntPtr ProcessHandle, uint DesiredAccess, out IntPtr TokenHandle);

        [DllImport("advapi32.dll", SetLastError = true, CharSet = CharSet.Auto)]
        static extern bool LookupPrivilegeValue(string lpSystemName, string lpName, out LUID lpLuid);

        [DllImport("advapi32.dll", SetLastError = true)]
        static extern bool AdjustTokenPrivileges(IntPtr TokenHandle, bool DisableAllPrivileges,
            ref TOKEN_PRIVILEGES NewState, int BufferLength, IntPtr PreviousState, IntPtr ReturnLength);

        [DllImport("advapi32.dll", SetLastError = true)]
        static extern bool DuplicateTokenEx(IntPtr hExistingToken, uint dwDesiredAccess,
            IntPtr lpTokenAttributes, int ImpersonationLevel, int TokenType, out IntPtr phNewToken);

        [DllImport("advapi32.dll", SetLastError = true)]
        static extern bool ImpersonateLoggedOnUser(IntPtr hToken);

        [DllImport("advapi32.dll", SetLastError = true)]
        public static extern bool RevertToSelf();

        [DllImport("kernel32.dll", SetLastError = true)]
        static extern IntPtr OpenProcess(uint processAccess, bool bInheritHandle, int processId);

        [DllImport("kernel32.dll", SetLastError = true)]
        static extern bool TerminateProcess(IntPtr hProcess, uint uExitCode);

        [DllImport("kernel32.dll", SetLastError = true)]
        static extern bool CloseHandle(IntPtr hObject);

        [StructLayout(LayoutKind.Sequential)]
        struct LUID { public uint LowPart; public int HighPart; }

        [StructLayout(LayoutKind.Sequential)]
        struct LUID_AND_ATTRIBUTES { public LUID Luid; public uint Attributes; }

        [StructLayout(LayoutKind.Sequential)]
        struct TOKEN_PRIVILEGES { public uint PrivilegeCount; public LUID_AND_ATTRIBUTES Privileges; }

        const uint TOKEN_ADJUST_PRIVILEGES = 0x0020;
        const uint TOKEN_QUERY = 0x0008;
        const uint TOKEN_DUPLICATE = 0x0002;
        const uint TOKEN_IMPERSONATE = 0x0004;
        const uint TOKEN_ALL_ACCESS = 0xF01FF;
        const uint SE_PRIVILEGE_ENABLED = 0x0002;
        const uint PROCESS_QUERY_INFORMATION = 0x0400;
        const uint PROCESS_TERMINATE = 0x0001;
        const int SecurityImpersonation = 2;
        const int TokenImpersonation = 2;
        static readonly string TrustedInstallerSidStr = "S-1-5-80-956008885-3418522649-1831038044-1853292631-2271478464";

        static readonly string[] AllPrivileges = new[] {
            "SeDebugPrivilege",
            "SeTakeOwnershipPrivilege",
            "SeRestorePrivilege",
            "SeBackupPrivilege",
            "SeSecurityPrivilege",
            "SeLoadDriverPrivilege",
            "SeSystemEnvironmentPrivilege",
            "SeIncreaseQuotaPrivilege",
            "SeAssignPrimaryTokenPrivilege"
        };

        public static void EnableAllPrivileges() {
            IntPtr hToken;
            if (!OpenProcessToken(Process.GetCurrentProcess().Handle, TOKEN_ADJUST_PRIVILEGES | TOKEN_QUERY, out hToken))
                return;
            try {
                foreach (var priv in AllPrivileges) {
                    LUID luid;
                    if (LookupPrivilegeValue(null, priv, out luid)) {
                        var tp = new TOKEN_PRIVILEGES {
                            PrivilegeCount = 1,
                            Privileges = new LUID_AND_ATTRIBUTES { Luid = luid, Attributes = SE_PRIVILEGE_ENABLED }
                        };
                        AdjustTokenPrivileges(hToken, false, ref tp, 0, IntPtr.Zero, IntPtr.Zero);
                    }
                }
            } finally {
                CloseHandle(hToken);
            }
        }

        public static bool ImpersonateProcess(string processName) {
            try {
                var procs = Process.GetProcessesByName(processName);
                if (procs.Length == 0) return false;
                IntPtr hProc = OpenProcess(PROCESS_QUERY_INFORMATION, false, procs[0].Id);
                if (hProc == IntPtr.Zero) return false;
                IntPtr hToken = IntPtr.Zero;
                IntPtr hDup = IntPtr.Zero;
                try {
                    if (!OpenProcessToken(hProc, TOKEN_DUPLICATE | TOKEN_QUERY | TOKEN_IMPERSONATE, out hToken))
                        return false;
                    if (!DuplicateTokenEx(hToken, TOKEN_ALL_ACCESS, IntPtr.Zero, SecurityImpersonation, TokenImpersonation, out hDup))
                        return false;
                    return ImpersonateLoggedOnUser(hDup);
                } finally {
                    if (hDup != IntPtr.Zero) CloseHandle(hDup);
                    if (hToken != IntPtr.Zero) CloseHandle(hToken);
                    CloseHandle(hProc);
                }
            } catch {
                return false;
            }
        }

        public static string ElevateToTrustedInstaller() {
            EnableAllPrivileges();
            if (ImpersonateProcess("winlogon")) {
                EnableAllPrivileges();
            }
            try {
                using (var sc = new ServiceController("TrustedInstaller")) {
                    if (sc.Status != ServiceControllerStatus.Running) {
                        sc.Start();
                        sc.WaitForStatus(ServiceControllerStatus.Running, TimeSpan.FromSeconds(5));
                    }
                }
            } catch { }
            if (ImpersonateProcess("TrustedInstaller")) {
                EnableAllPrivileges();
                return "TrustedInstaller";
            }
            return ImpersonateProcess("winlogon") ? "SYSTEM" : "Administrator";
        }

        static void GrantAdminsFullControl(string subKeyPath) {
            var admins = new SecurityIdentifier(WellKnownSidType.BuiltinAdministratorsSid, null);
            using (var keyOwner = Registry.LocalMachine.OpenSubKey(subKeyPath, RegistryKeyPermissionCheck.ReadWriteSubTree, RegistryRights.TakeOwnership)) {
                if (keyOwner != null) {
                    var sec = keyOwner.GetAccessControl();
                    sec.SetOwner(admins);
                    keyOwner.SetAccessControl(sec);
                }
            }
            using (var keyAcl = Registry.LocalMachine.OpenSubKey(subKeyPath, RegistryKeyPermissionCheck.ReadWriteSubTree, RegistryRights.ChangePermissions | RegistryRights.ReadPermissions)) {
                if (keyAcl != null) {
                    var sec = keyAcl.GetAccessControl();
                    sec.AddAccessRule(new RegistryAccessRule(
                        admins,
                        RegistryRights.FullControl,
                        InheritanceFlags.ContainerInherit | InheritanceFlags.ObjectInherit,
                        PropagationFlags.None,
                        AccessControlType.Allow));
                    keyAcl.SetAccessControl(sec);
                }
            }
        }

        public static bool UnlockRegistryKey(string subKeyPath) {
            try {
                RevertToSelf();
                EnableAllPrivileges();
                using (var chk = Registry.LocalMachine.OpenSubKey(subKeyPath, false)) {
                    if (chk == null) return false;
                }
                GrantAdminsFullControl(subKeyPath);
                var sysSid = new SecurityIdentifier(WellKnownSidType.LocalSystemSid, null);
                var tiSid = new SecurityIdentifier(TrustedInstallerSidStr);
                using (var keyAcl = Registry.LocalMachine.OpenSubKey(subKeyPath, RegistryKeyPermissionCheck.ReadWriteSubTree, RegistryRights.ChangePermissions | RegistryRights.ReadPermissions)) {
                    if (keyAcl != null) {
                        var sec = keyAcl.GetAccessControl();
                        var rules = sec.GetAccessRules(true, false, typeof(SecurityIdentifier));
                        bool changed = false;
                        foreach (RegistryAccessRule r in rules) {
                            if (r.AccessControlType == AccessControlType.Deny &&
                                (r.IdentityReference.Equals(sysSid) || r.IdentityReference.Equals(tiSid))) {
                                sec.RemoveAccessRuleSpecific(r);
                                changed = true;
                            }
                        }
                        if (changed) {
                            keyAcl.SetAccessControl(sec);
                        }
                    }
                }
                return true;
            } catch {
                return false;
            }
        }

        public static bool LockServiceKeyReadOnly(string serviceName) {
            string subKeyPath = @"SYSTEM\CurrentControlSet\Services\" + serviceName;
            try {
                RevertToSelf();
                EnableAllPrivileges();
                GrantAdminsFullControl(subKeyPath);
                var sysSid = new SecurityIdentifier(WellKnownSidType.LocalSystemSid, null);
                var tiSid = new SecurityIdentifier(TrustedInstallerSidStr);
                var denyMask = RegistryRights.SetValue | RegistryRights.CreateSubKey | RegistryRights.Delete;
                using (var keyAcl = Registry.LocalMachine.OpenSubKey(subKeyPath, RegistryKeyPermissionCheck.ReadWriteSubTree, RegistryRights.ChangePermissions | RegistryRights.ReadPermissions)) {
                    if (keyAcl == null) return false;
                    var sec = keyAcl.GetAccessControl();
                    sec.AddAccessRule(new RegistryAccessRule(
                        sysSid, denyMask,
                        InheritanceFlags.ContainerInherit | InheritanceFlags.ObjectInherit,
                        PropagationFlags.None,
                        AccessControlType.Deny));
                    sec.AddAccessRule(new RegistryAccessRule(
                        tiSid, denyMask,
                        InheritanceFlags.ContainerInherit | InheritanceFlags.ObjectInherit,
                        PropagationFlags.None,
                        AccessControlType.Deny));
                    keyAcl.SetAccessControl(sec);
                }
                return true;
            } catch {
                return false;
            }
        }

        public static bool UnlockServiceKey(string serviceName) {
            return UnlockRegistryKey(@"SYSTEM\CurrentControlSet\Services\" + serviceName);
        }

        public static bool ForceSetRegistryDword(string subKeyPath, string valueName, int value) {
            try {
                UnlockRegistryKey(subKeyPath);
                using (var keyWrite = Registry.LocalMachine.CreateSubKey(subKeyPath, RegistryKeyPermissionCheck.ReadWriteSubTree)) {
                    if (keyWrite == null) return false;
                    keyWrite.SetValue(valueName, value, RegistryValueKind.DWord);
                    return true;
                }
            } catch {
                try {
                    ElevateToTrustedInstaller();
                    GrantAdminsFullControl(subKeyPath);
                    using (var keyWrite = Registry.LocalMachine.CreateSubKey(subKeyPath, RegistryKeyPermissionCheck.ReadWriteSubTree)) {
                        if (keyWrite == null) return false;
                        keyWrite.SetValue(valueName, value, RegistryValueKind.DWord);
                        return true;
                    }
                } catch {
                    return false;
                }
            }
        }

        public static bool ForceDeleteRegistryValue(string subKeyPath, string valueName) {
            try {
                UnlockRegistryKey(subKeyPath);
                using (var key = Registry.LocalMachine.OpenSubKey(subKeyPath, RegistryKeyPermissionCheck.ReadWriteSubTree, RegistryRights.SetValue | RegistryRights.QueryValues)) {
                    if (key == null) return false;
                    if (key.GetValue(valueName) != null) {
                        key.DeleteValue(valueName, false);
                    }
                    return true;
                }
            } catch {
                try {
                    ElevateToTrustedInstaller();
                    GrantAdminsFullControl(subKeyPath);
                    using (var key = Registry.LocalMachine.OpenSubKey(subKeyPath, RegistryKeyPermissionCheck.ReadWriteSubTree, RegistryRights.SetValue | RegistryRights.QueryValues)) {
                        if (key == null) return false;
                        if (key.GetValue(valueName) != null) {
                            key.DeleteValue(valueName, false);
                        }
                        return true;
                    }
                } catch {
                    return false;
                }
            }
        }

        public static bool ForceDeleteSubKeyTree(string subKeyPath) {
            try {
                UnlockRegistryKey(subKeyPath);
                using (var k = Registry.LocalMachine.OpenSubKey(subKeyPath, false)) {
                    if (k == null) return true;
                    foreach (var child in k.GetSubKeyNames()) {
                        ForceDeleteSubKeyTree(subKeyPath + @"\" + child);
                    }
                }
                int idx = subKeyPath.LastIndexOf('\\');
                if (idx <= 0) return false;
                string parentPath = subKeyPath.Substring(0, idx);
                string leaf = subKeyPath.Substring(idx + 1);
                UnlockRegistryKey(parentPath);
                using (var parent = Registry.LocalMachine.OpenSubKey(parentPath, true)) {
                    if (parent != null) {
                        parent.DeleteSubKeyTree(leaf);
                        return true;
                    }
                }
                return false;
            } catch {
                return false;
            }
        }

        public static bool ForceKillProcess(int pid) {
            try {
                EnableAllPrivileges();
                IntPtr hProc = OpenProcess(PROCESS_TERMINATE, false, pid);
                if (hProc == IntPtr.Zero) {
                    ElevateToTrustedInstaller();
                    hProc = OpenProcess(PROCESS_TERMINATE, false, pid);
                }
                if (hProc == IntPtr.Zero) return false;
                try {
                    return TerminateProcess(hProc, 1);
                } finally {
                    CloseHandle(hProc);
                }
            } catch {
                return false;
            }
        }

        public static void ForceSetServiceStart(string serviceName, int startValue) {
            string subKeyPath = @"SYSTEM\CurrentControlSet\Services\" + serviceName;
            UnlockRegistryKey(subKeyPath);
            using (var keyWrite = Registry.LocalMachine.OpenSubKey(subKeyPath, RegistryKeyPermissionCheck.ReadWriteSubTree, RegistryRights.SetValue)) {
                if (keyWrite == null) {
                    ElevateToTrustedInstaller();
                    GrantAdminsFullControl(subKeyPath);
                    using (var keyRetry = Registry.LocalMachine.OpenSubKey(subKeyPath, RegistryKeyPermissionCheck.ReadWriteSubTree, RegistryRights.SetValue)) {
                        if (keyRetry == null) {
                            throw new InvalidOperationException("Cannot open registry key: " + subKeyPath);
                        }
                        keyRetry.SetValue("Start", startValue, RegistryValueKind.DWord);
                    }
                } else {
                    keyWrite.SetValue("Start", startValue, RegistryValueKind.DWord);
                }
            }
        }
    }
}
'@

# --- Lazy TokenEngine Compiler (skips slow csc.exe compile at startup for instant launch!) ---
$script:TokenEngineReady = $false
$script:ActiveToken = 'Administrator'
function Ensure-TokenEngine {
    if ($script:TokenEngineReady) { return $true }
    try {
        if ($PSVersionTable.PSEdition -eq 'Core') {
            try { Add-Type -AssemblyName System.ServiceProcess.ServiceController -ErrorAction SilentlyContinue } catch { }
            $refs = @(
                [System.ServiceProcess.ServiceController].Assembly.Location,
                [Microsoft.Win32.Registry].Assembly.Location,
                [System.Security.AccessControl.RegistrySecurity].Assembly.Location,
                [System.Security.Principal.WindowsIdentity].Assembly.Location,
                [System.Diagnostics.Process].Assembly.Location,
                [System.Runtime.InteropServices.Marshal].Assembly.Location
            ) | Where-Object { -not [string]::IsNullOrWhiteSpace($_) } | Sort-Object -Unique
            Add-Type -TypeDefinition $csharpSource -ReferencedAssemblies $refs -ErrorAction Stop
        } else {
            Add-Type -TypeDefinition $csharpSource -ReferencedAssemblies 'System.ServiceProcess' -ErrorAction Stop
        }
        $script:ActiveToken = [ServiceStudio.Security.TokenEngine]::ElevateToTrustedInstaller()
        $script:TokenEngineReady = $true
        return $true
    } catch {
        $script:ActiveToken = 'Administrator'
        return $false
    }
}

# --- Load Embedded Multilingual Dictionary, Services KB, Apps KB ---
$script:I18nData = @'
{"languages":[{"code":"zh-TW","nativeName":"繁體中文（台灣）","englishName":"Traditional Chinese (Taiwan)","rtl":false},{"code":"zh-HK","nativeName":"繁體中文（香港）","englishName":"Traditional Chinese (Hong Kong)","rtl":false,"fallback":"zh-TW"},{"code":"zh-MO","nativeName":"繁體中文（澳門）","englishName":"Traditional Chinese (Macau)","rtl":false,"fallback":"zh-TW"},{"code":"zh-CN","nativeName":"简体中文（中国）","englishName":"Simplified Chinese (China)","rtl":false},{"code":"zh-SG","nativeName":"简体中文（新加坡）","englishName":"Simplified Chinese (Singapore)","rtl":false,"fallback":"zh-CN"},{"code":"en-US","nativeName":"English (United States)","englishName":"English (US)","rtl":false},{"code":"en-GB","nativeName":"English (United Kingdom)","englishName":"English (UK)","rtl":false,"fallback":"en-US"},{"code":"en-CA","nativeName":"English (Canada)","englishName":"English (Canada)","rtl":false,"fallback":"en-US"},{"code":"en-AU","nativeName":"English (Australia)","englishName":"English (Australia)","rtl":false,"fallback":"en-US"},{"code":"en-NZ","nativeName":"English (New Zealand)","englishName":"English (New Zealand)","rtl":false,"fallback":"en-US"},{"code":"en-IE","nativeName":"English (Ireland)","englishName":"English (Ireland)","rtl":false,"fallback":"en-US"},{"code":"en-IN","nativeName":"English (India)","englishName":"English (India)","rtl":false,"fallback":"en-US"},{"code":"en-SG","nativeName":"English (Singapore)","englishName":"English (Singapore)","rtl":false,"fallback":"en-US"},{"code":"en-PH","nativeName":"English (Philippines)","englishName":"English (Philippines)","rtl":false,"fallback":"en-US"},{"code":"en-ZA","nativeName":"English (South Africa)","englishName":"English (South Africa)","rtl":false,"fallback":"en-US"},{"code":"en-NG","nativeName":"English (Nigeria)","englishName":"English (Nigeria)","rtl":false,"fallback":"en-US"},{"code":"ja-JP","nativeName":"日本語","englishName":"Japanese (Japan)","rtl":false},{"code":"ko-KR","nativeName":"한국어","englishName":"Korean (South Korea)","rtl":false},{"code":"ko-KP","nativeName":"조선어","englishName":"Korean (North Korea)","rtl":false,"fallback":"ko-KR"},{"code":"vi-VN","nativeName":"Tiếng Việt","englishName":"Vietnamese (Vietnam)","rtl":false},{"code":"th-TH","nativeName":"ไทย","englishName":"Thai (Thailand)","rtl":false},{"code":"id-ID","nativeName":"Bahasa Indonesia","englishName":"Indonesian (Indonesia)","rtl":false},{"code":"ms-MY","nativeName":"Bahasa Melayu","englishName":"Malay (Malaysia)","rtl":false},{"code":"ms-BN","nativeName":"Bahasa Melayu (Brunei)","englishName":"Malay (Brunei)","rtl":false,"fallback":"ms-MY"},{"code":"ms-SG","nativeName":"Bahasa Melayu (Singapura)","englishName":"Malay (Singapore)","rtl":false,"fallback":"ms-MY"},{"code":"fil-PH","nativeName":"Filipino / Tagalog","englishName":"Filipino (Philippines)","rtl":false},{"code":"my-MM","nativeName":"မြန်မာဘာသာ","englishName":"Burmese (Myanmar)","rtl":false},{"code":"km-KH","nativeName":"ភាសាខ្មែរ","englishName":"Khmer (Cambodia)","rtl":false},{"code":"lo-LA","nativeName":"ພາສາລາວ","englishName":"Lao (Laos)","rtl":false},{"code":"mn-MN","nativeName":"Монгол","englishName":"Mongolian (Mongolia)","rtl":false},{"code":"bo-CN","nativeName":"བོད་ཡིག","englishName":"Tibetan","rtl":false},{"code":"ug-CN","nativeName":"ئۇيغۇرچە","englishName":"Uyghur","rtl":true},{"code":"dz-BT","nativeName":"རྫོང་ཁ","englishName":"Dzongkha (Bhutan)","rtl":false},{"code":"tet-TL","nativeName":"Tetun","englishName":"Tetum (Timor-Leste)","rtl":false},{"code":"hi-IN","nativeName":"हिन्दी","englishName":"Hindi (India)","rtl":false},{"code":"bn-BD","nativeName":"বাংলা (বাংলাদেশ)","englishName":"Bengali (Bangladesh)","rtl":false},{"code":"bn-IN","nativeName":"বাংলা (ভারত)","englishName":"Bengali (India)","rtl":false,"fallback":"bn-BD"},{"code":"ur-PK","nativeName":"اردو","englishName":"Urdu (Pakistan)","rtl":true},{"code":"ur-IN","nativeName":"اردو (بھارت)","englishName":"Urdu (India)","rtl":true,"fallback":"ur-PK"},{"code":"pa-IN","nativeName":"ਪੰਜਾਬੀ","englishName":"Punjabi (India)","rtl":false},{"code":"ta-IN","nativeName":"தமிழ்","englishName":"Tamil (India)","rtl":false},{"code":"ta-LK","nativeName":"தமிழ் (இலங்கை)","englishName":"Tamil (Sri Lanka)","rtl":false,"fallback":"ta-IN"},{"code":"te-IN","nativeName":"తెలుగు","englishName":"Telugu (India)","rtl":false},{"code":"mr-IN","nativeName":"मराठी","englishName":"Marathi (India)","rtl":false},{"code":"gu-IN","nativeName":"ગુજરાતી","englishName":"Gujarati (India)","rtl":false},{"code":"kn-IN","nativeName":"ಕನ್ನಡ","englishName":"Kannada (India)","rtl":false},{"code":"ml-IN","nativeName":"മലയാളം","englishName":"Malayalam (India)","rtl":false},{"code":"or-IN","nativeName":"ଓଡ଼ିଆ","englishName":"Odia (India)","rtl":false},{"code":"as-IN","nativeName":"অসমীয়া","englishName":"Assamese (India)","rtl":false},{"code":"ne-NP","nativeName":"नेपाली","englishName":"Nepali (Nepal)","rtl":false},{"code":"si-LK","nativeName":"සිංහල","englishName":"Sinhala (Sri Lanka)","rtl":false},{"code":"sd-PK","nativeName":"سنڌي","englishName":"Sindhi (Pakistan)","rtl":true},{"code":"dv-MV","nativeName":"ދިވެހި","englishName":"Dhivehi (Maldives)","rtl":true},{"code":"ps-AF","nativeName":"پښتو","englishName":"Pashto (Afghanistan)","rtl":true},{"code":"ar-SA","nativeName":"العربية (السعودية)","englishName":"Arabic (Saudi Arabia)","rtl":true},{"code":"ar-EG","nativeName":"العربية (مصر)","englishName":"Arabic (Egypt)","rtl":true,"fallback":"ar-SA"},{"code":"ar-AE","nativeName":"العربية (الإمارات)","englishName":"Arabic (UAE)","rtl":true,"fallback":"ar-SA"},{"code":"ar-MA","nativeName":"العربية (المغرب)","englishName":"Arabic (Morocco)","rtl":true,"fallback":"ar-SA"},{"code":"ar-DZ","nativeName":"العربية (الجزائر)","englishName":"Arabic (Algeria)","rtl":true,"fallback":"ar-SA"},{"code":"ar-IQ","nativeName":"العربية (العراق)","englishName":"Arabic (Iraq)","rtl":true,"fallback":"ar-SA"},{"code":"ar-JO","nativeName":"العربية (الأردن)","englishName":"Arabic (Jordan)","rtl":true,"fallback":"ar-SA"},{"code":"ar-KW","nativeName":"العربية (الكويت)","englishName":"Arabic (Kuwait)","rtl":true,"fallback":"ar-SA"},{"code":"ar-LB","nativeName":"العربية (لبنان)","englishName":"Arabic (Lebanon)","rtl":true,"fallback":"ar-SA"},{"code":"ar-QA","nativeName":"العربية (قطر)","englishName":"Arabic (Qatar)","rtl":true,"fallback":"ar-SA"},{"code":"ar-TN","nativeName":"العربية (تونس)","englishName":"Arabic (Tunisia)","rtl":true,"fallback":"ar-SA"},{"code":"ar-OM","nativeName":"العربية (عُمان)","englishName":"Arabic (Oman)","rtl":true,"fallback":"ar-SA"},{"code":"ar-BH","nativeName":"العربية (البحرين)","englishName":"Arabic (Bahrain)","rtl":true,"fallback":"ar-SA"},{"code":"ar-YE","nativeName":"العربية (اليمن)","englishName":"Arabic (Yemen)","rtl":true,"fallback":"ar-SA"},{"code":"ar-LY","nativeName":"العربية (ليبيا)","englishName":"Arabic (Libya)","rtl":true,"fallback":"ar-SA"},{"code":"ar-SY","nativeName":"العربية (سوريا)","englishName":"Arabic (Syria)","rtl":true,"fallback":"ar-SA"},{"code":"ar-SD","nativeName":"العربية (السودان)","englishName":"Arabic (Sudan)","rtl":true,"fallback":"ar-SA"},{"code":"ar-PS","nativeName":"العربية (فلسطين)","englishName":"Arabic (Palestine)","rtl":true,"fallback":"ar-SA"},{"code":"he-IL","nativeName":"עברית","englishName":"Hebrew (Israel)","rtl":true},{"code":"fa-IR","nativeName":"فارسی","englishName":"Persian (Iran)","rtl":true},{"code":"fa-AF","nativeName":"دری","englishName":"Dari (Afghanistan)","rtl":true,"fallback":"fa-IR"},{"code":"tr-TR","nativeName":"Türkçe","englishName":"Turkish (Turkey)","rtl":false},{"code":"ckb-IQ","nativeName":"کوردیی ناوەندی","englishName":"Central Kurdish (Sorani)","rtl":true},{"code":"ku-TR","nativeName":"Kurdî (Kurmancî)","englishName":"Kurdish (Kurmanji)","rtl":false},{"code":"yi-001","nativeName":"ייִדיש","englishName":"Yiddish","rtl":true},{"code":"kk-KZ","nativeName":"Қазақша","englishName":"Kazakh (Kazakhstan)","rtl":false},{"code":"uz-UZ","nativeName":"Oʻzbekcha","englishName":"Uzbek (Uzbekistan)","rtl":false},{"code":"ky-KG","nativeName":"Кыргызча","englishName":"Kyrgyz (Kyrgyzstan)","rtl":false},{"code":"tg-TJ","nativeName":"Тоҷикӣ","englishName":"Tajik (Tajikistan)","rtl":false},{"code":"tk-TM","nativeName":"Türkmençe","englishName":"Turkmen (Turkmenistan)","rtl":false},{"code":"az-AZ","nativeName":"Azərbaycanca","englishName":"Azerbaijani (Azerbaijan)","rtl":false},{"code":"hy-AM","nativeName":"Հայերեն","englishName":"Armenian (Armenia)","rtl":false},{"code":"ka-GE","nativeName":"ქართული","englishName":"Georgian (Georgia)","rtl":false},{"code":"es-ES","nativeName":"Español (España)","englishName":"Spanish (Spain)","rtl":false},{"code":"es-MX","nativeName":"Español (México)","englishName":"Spanish (Mexico)","rtl":false,"fallback":"es-ES"},{"code":"es-AR","nativeName":"Español (Argentina)","englishName":"Spanish (Argentina)","rtl":false,"fallback":"es-ES"},{"code":"es-CO","nativeName":"Español (Colombia)","englishName":"Spanish (Colombia)","rtl":false,"fallback":"es-ES"},{"code":"es-CL","nativeName":"Español (Chile)","englishName":"Spanish (Chile)","rtl":false,"fallback":"es-ES"},{"code":"es-PE","nativeName":"Español (Perú)","englishName":"Spanish (Peru)","rtl":false,"fallback":"es-ES"},{"code":"es-VE","nativeName":"Español (Venezuela)","englishName":"Spanish (Venezuela)","rtl":false,"fallback":"es-ES"},{"code":"es-US","nativeName":"Español (EE. UU.)","englishName":"Spanish (US)","rtl":false,"fallback":"es-ES"},{"code":"fr-FR","nativeName":"Français (France)","englishName":"French (France)","rtl":false},{"code":"fr-CA","nativeName":"Français (Canada)","englishName":"French (Canada)","rtl":false,"fallback":"fr-FR"},{"code":"fr-BE","nativeName":"Français (Belgique)","englishName":"French (Belgium)","rtl":false,"fallback":"fr-FR"},{"code":"fr-CH","nativeName":"Français (Suisse)","englishName":"French (Switzerland)","rtl":false,"fallback":"fr-FR"},{"code":"de-DE","nativeName":"Deutsch (Deutschland)","englishName":"German (Germany)","rtl":false},{"code":"de-AT","nativeName":"Deutsch (Österreich)","englishName":"German (Austria)","rtl":false,"fallback":"de-DE"},{"code":"de-CH","nativeName":"Deutsch (Schweiz)","englishName":"German (Switzerland)","rtl":false,"fallback":"de-DE"},{"code":"pt-BR","nativeName":"Português (Brasil)","englishName":"Portuguese (Brazil)","rtl":false},{"code":"pt-PT","nativeName":"Português (Portugal)","englishName":"Portuguese (Portugal)","rtl":false,"fallback":"pt-BR"},{"code":"pt-AO","nativeName":"Português (Angola)","englishName":"Portuguese (Angola)","rtl":false,"fallback":"pt-BR"},{"code":"pt-MZ","nativeName":"Português (Moçambique)","englishName":"Portuguese (Mozambique)","rtl":false,"fallback":"pt-BR"},{"code":"it-IT","nativeName":"Italiano (Italia)","englishName":"Italian (Italy)","rtl":false},{"code":"it-CH","nativeName":"Italiano (Svizzera)","englishName":"Italian (Switzerland)","rtl":false,"fallback":"it-IT"},{"code":"nl-NL","nativeName":"Nederlands (Nederland)","englishName":"Dutch (Netherlands)","rtl":false},{"code":"nl-BE","nativeName":"Nederlands (België)","englishName":"Dutch (Belgium)","rtl":false,"fallback":"nl-NL"},{"code":"ru-RU","nativeName":"Русский (Россия)","englishName":"Russian (Russia)","rtl":false},{"code":"uk-UA","nativeName":"Українська","englishName":"Ukrainian (Ukraine)","rtl":false},{"code":"be-BY","nativeName":"Беларуская","englishName":"Belarusian (Belarus)","rtl":false},{"code":"pl-PL","nativeName":"Polski","englishName":"Polish (Poland)","rtl":false},{"code":"cs-CZ","nativeName":"Čeština","englishName":"Czech (Czechia)","rtl":false},{"code":"sk-SK","nativeName":"Slovenčina","englishName":"Slovak (Slovakia)","rtl":false},{"code":"hu-HU","nativeName":"Magyar","englishName":"Hungarian (Hungary)","rtl":false},{"code":"ro-RO","nativeName":"Română","englishName":"Romanian (Romania)","rtl":false},{"code":"ro-MD","nativeName":"Română (Moldova)","englishName":"Romanian (Moldova)","rtl":false,"fallback":"ro-RO"},{"code":"bg-BG","nativeName":"Български","englishName":"Bulgarian (Bulgaria)","rtl":false},{"code":"el-GR","nativeName":"Ελληνικά","englishName":"Greek (Greece)","rtl":false},{"code":"sv-SE","nativeName":"Svenska","englishName":"Swedish (Sweden)","rtl":false},{"code":"nb-NO","nativeName":"Norsk Bokmål","englishName":"Norwegian Bokmål (Norway)","rtl":false},{"code":"nn-NO","nativeName":"Norsk Nynorsk","englishName":"Norwegian Nynorsk (Norway)","rtl":false,"fallback":"nb-NO"},{"code":"da-DK","nativeName":"Dansk","englishName":"Danish (Denmark)","rtl":false},{"code":"fi-FI","nativeName":"Suomi","englishName":"Finnish (Finland)","rtl":false},{"code":"is-IS","nativeName":"Íslenska","englishName":"Icelandic (Iceland)","rtl":false},{"code":"et-EE","nativeName":"Eesti","englishName":"Estonian (Estonia)","rtl":false},{"code":"lv-LV","nativeName":"Latviešu","englishName":"Latvian (Latvia)","rtl":false},{"code":"lt-LT","nativeName":"Lietuvių","englishName":"Lithuanian (Lithuania)","rtl":false},{"code":"hr-HR","nativeName":"Hrvatski","englishName":"Croatian (Croatia)","rtl":false},{"code":"sr-RS","nativeName":"Српски","englishName":"Serbian (Serbia)","rtl":false},{"code":"bs-BA","nativeName":"Bosanski","englishName":"Bosnian (Bosnia)","rtl":false},{"code":"sl-SI","nativeName":"Slovenščina","englishName":"Slovenian (Slovenia)","rtl":false},{"code":"mk-MK","nativeName":"Македонски","englishName":"Macedonian (North Macedonia)","rtl":false},{"code":"sq-AL","nativeName":"Shqip","englishName":"Albanian (Albania)","rtl":false},{"code":"ca-ES","nativeName":"Català","englishName":"Catalan (Andorra / Spain)","rtl":false},{"code":"eu-ES","nativeName":"Euskara","englishName":"Basque","rtl":false},{"code":"gl-ES","nativeName":"Galego","englishName":"Galician","rtl":false},{"code":"ga-IE","nativeName":"Gaeilge","englishName":"Irish (Ireland)","rtl":false},{"code":"cy-GB","nativeName":"Cymraeg","englishName":"Welsh (Wales)","rtl":false},{"code":"gd-GB","nativeName":"Gàidhlig","englishName":"Scottish Gaelic","rtl":false},{"code":"mt-MT","nativeName":"Malti","englishName":"Maltese (Malta)","rtl":false},{"code":"lb-LU","nativeName":"Lëtzebuergesch","englishName":"Luxembourgish (Luxembourg)","rtl":false},{"code":"fo-FO","nativeName":"Føroyskt","englishName":"Faroese (Faroe Islands)","rtl":false},{"code":"rm-CH","nativeName":"Rumantsch","englishName":"Romansh (Switzerland)","rtl":false},{"code":"sw-KE","nativeName":"Kiswahili (Kenya)","englishName":"Swahili (Kenya)","rtl":false},{"code":"sw-TZ","nativeName":"Kiswahili (Tanzania)","englishName":"Swahili (Tanzania)","rtl":false,"fallback":"sw-KE"},{"code":"am-ET","nativeName":"አማርኛ","englishName":"Amharic (Ethiopia)","rtl":false},{"code":"om-ET","nativeName":"Afaan Oromoo","englishName":"Oromo (Ethiopia)","rtl":false},{"code":"ti-ER","nativeName":"ትግርኛ","englishName":"Tigrinya (Eritrea / Ethiopia)","rtl":false},{"code":"so-SO","nativeName":"Soomaali","englishName":"Somali (Somalia)","rtl":false},{"code":"ha-NG","nativeName":"Hausa","englishName":"Hausa (Nigeria / Niger)","rtl":false},{"code":"yo-NG","nativeName":"Yorùbá","englishName":"Yoruba (Nigeria)","rtl":false},{"code":"ig-NG","nativeName":"Igbo","englishName":"Igbo (Nigeria)","rtl":false},{"code":"af-ZA","nativeName":"Afrikaans","englishName":"Afrikaans (South Africa / Namibia)","rtl":false},{"code":"zu-ZA","nativeName":"isiZulu","englishName":"Zulu (South Africa)","rtl":false},{"code":"xh-ZA","nativeName":"isiXhosa","englishName":"Xhosa (South Africa)","rtl":false},{"code":"st-LS","nativeName":"Sesotho","englishName":"Sotho (Lesotho / South Africa)","rtl":false},{"code":"tn-BW","nativeName":"Setswana","englishName":"Tswana (Botswana)","rtl":false},{"code":"ss-SZ","nativeName":"SiSwati","englishName":"Swati (Eswatini)","rtl":false},{"code":"sn-ZW","nativeName":"chiShona","englishName":"Shona (Zimbabwe)","rtl":false},{"code":"ny-MW","nativeName":"Chichewa","englishName":"Chichewa (Malawi)","rtl":false},{"code":"rw-RW","nativeName":"Kinyarwanda","englishName":"Kinyarwanda (Rwanda)","rtl":false},{"code":"rn-BI","nativeName":"Kirundi","englishName":"Kirundi (Burundi)","rtl":false},{"code":"lg-UG","nativeName":"Luganda","englishName":"Luganda (Uganda)","rtl":false},{"code":"mg-MG","nativeName":"Malagasy","englishName":"Malagasy (Madagascar)","rtl":false},{"code":"wo-SN","nativeName":"Wolof","englishName":"Wolof (Senegal)","rtl":false},{"code":"ff-SN","nativeName":"Fulfulde","englishName":"Fula (West Africa)","rtl":false},{"code":"ln-CD","nativeName":"Lingála","englishName":"Lingala (DR Congo)","rtl":false},{"code":"ak-GH","nativeName":"Akan / Twi","englishName":"Akan (Ghana)","rtl":false},{"code":"bm-ML","nativeName":"Bamanankan","englishName":"Bambara (Mali)","rtl":false},{"code":"ts-ZA","nativeName":"Xitsonga","englishName":"Tsonga","rtl":false},{"code":"ve-ZA","nativeName":"Tshivenḓa","englishName":"Venda","rtl":false},{"code":"ht-HT","nativeName":"Kreyòl Ayisyen","englishName":"Haitian Creole (Haiti)","rtl":false},{"code":"qu-PE","nativeName":"Runasimi (Quechua)","englishName":"Quechua (Peru / Bolivia / Ecuador)","rtl":false},{"code":"gn-PY","nativeName":"Avañeʼẽ (Guaraní)","englishName":"Guarani (Paraguay)","rtl":false},{"code":"ay-BO","nativeName":"Aymar aru","englishName":"Aymara (Bolivia / Peru)","rtl":false},{"code":"kl-GL","nativeName":"Kalaallisut","englishName":"Greenlandic (Greenland)","rtl":false},{"code":"mi-NZ","nativeName":"Te Reo Māori","englishName":"Māori (New Zealand)","rtl":false},{"code":"sm-WS","nativeName":"Gagana Samoa","englishName":"Samoan (Samoa)","rtl":false},{"code":"to-TO","nativeName":"Lea Faka-Tonga","englishName":"Tongan (Tonga)","rtl":false},{"code":"fj-FJ","nativeName":"Vosa Vakaviti","englishName":"Fijian (Fiji)","rtl":false},{"code":"tpi-PG","nativeName":"Tok Pisin","englishName":"Tok Pisin (Papua New Guinea)","rtl":false},{"code":"bi-VU","nativeName":"Bislama","englishName":"Bislama (Vanuatu)","rtl":false},{"code":"haw-US","nativeName":"ʻŌlelo Hawaiʻi","englishName":"Hawaiian","rtl":false},{"code":"eo-001","nativeName":"Esperanto","englishName":"Esperanto","rtl":false},{"code":"la-VA","nativeName":"Latina","englishName":"Latin (Vatican City)","rtl":false}],"strings":{"zh-TW":{"appTitle":"ServiceStudio","appSubtitle":"Windows 7 / 10 / 11 全權限控制工作台","navAll":"所有系統服務","navNormal":"一般正常服務","navRunning":"正在執行中服務","navDisabled":"已停用服務","navCore":"核心底層服務","navDriver":"核心驅動服務","navApps":"內建應用程式卸載專區","sectionProtection":"系統防護與還原","btnExportReg":"一鍵匯出備份 (.reg)","btnImportReg":"一鍵還原備份 (.reg)","btnRestoreSettings":"一鍵還原所有設定","btnRestoreCore":"一鍵還原核心服務","btnReboot":"一鍵重啟電腦","btnExportBat":"匯出單一 .bat 腳本","searchServicesPlaceholder":"搜尋服務代碼、顯示名稱或用途關鍵字...","searchAppsPlaceholder":"搜尋套件名稱、應用程式名稱或發行者...","btnRescan":"重新掃描","btnCheckUpdate":"檢查更新","updateDialogTitle":"檢查更新","updateChecking":"正在檢查更新...","updateDownloading":"正在下載...","updateUpToDate":"目前尚無新版本，請稍後再檢查更新。","updateUrlNotConfigured":"尚未設定雲端更新網址（$script:RemoteBatUrl），請先填入您的 .bat 直鏈網址。","updateFailed":"檢查更新失敗：{error}","updateInvalidFile":"下載的檔案不是有效的 ServiceStudio .bat 腳本，已取消更新。","updateApplying":"正在替換檔案...","updateDoneTitle":"檢查更新完成","btnOk":"好的","languageLabel":"語言","colServiceCode":"服務代碼","colDisplayName":"顯示名稱","colServiceType":"服務類型","colRunState":"執行狀態","colStartType":"啟動類型","colPackageName":"套件名稱","colLocalName":"應用程式名稱","colPublisher":"發行者","colRecommend":"卸載建議","stateRunning":"執行中","stateStopped":"已停止","stateRemoved":"已永久移除","stateInstalled":"已安裝","start0":"開機 (0)","start1":"系統 (1)","start2":"自動 (2)","start3":"手動 (3)","start4":"停用 (4)","catNormal":"一般服務","catCore":"核心底層","catDriver":"核心驅動","catProtected":"受保護服務","btnStart":"啟動","btnStop":"停止","btnKill":"強制終止進程","btnSetBoot":"設為開機 Boot","btnSetSystem":"設為系統 System","btnSetAuto":"設為自動","btnSetManual":"設為手動","btnSetDisable":"設為停用","coreRemoveHeading":"核心系統元件永久移除","coreRemoveSub":"執行移除後會自動寫入防重裝登錄原則與卸載紀錄檔，可隨時於下方選擇性還原。","btnRemoveIE":"永久移除 IE 舊版瀏覽器","btnRemoveEdge":"永久移除 Microsoft Edge","btnRemoveOneDrive":"永久移除 OneDrive","btnRemoveFirewall":"永久移除 Windows 內建防火牆","btnUninstallApp":"徹底卸載選取應用程式","btnSelectiveRestore":"還原所選元件與程式","btnUninstallBloat":"一鍵卸載強烈建議移除項目","btnRestoreAllApps":"一鍵還原所有已卸載項目","recSafe":"可安全關閉","recCaution":"謹慎評估","recKeepService":"不建議關閉","recStrongUninstall":"強烈建議卸載","recOptionalUninstall":"可依需求卸載","recKeepApp":"不建議卸載","inspectorTitle":"多國語言解析與建議","inspectorEmpty":"請在左側清單點選任何服務或內建應用程式，以檢視用途說明與系統影響評估。","inspectorPurpose":"用途說明","inspectorAdvice":"停用與卸載建議","inspectorImpact":"系統影響評估","inspectorResource":"背景記憶體估算","inspectorBinary":"登錄檔執行路徑","inspectorDefaultStart":"出廠預設啟動值","inspectorPackage":"完整套件識別碼","inspectorBlockKey":"防重裝封鎖機碼","inspectorUninstallCmd":"移除執行指令","inspectorRestoreCmd":"還原執行指令","modalCoreTitle":"是否修改核心服務？","modalCoreSubtitle":"注意：有可能造成電腦損壞","btnYes":"是","btnNo":"否","modalRestoreTitle":"選擇性還原元件與程式","modalRestoreDesc":"從 ServiceStudio_Uninstalled.json 讀取已移除項目。僅勾選項目會解除封鎖並重新安裝。","modalRestoreEmpty":"目前沒有已卸載的核心元件或 UWP 應用程式紀錄。","btnSelectAll":"全選","btnDeselectAll":"取消全選","btnConfirmRestoreSelected":"確認還原勾選項目","btnCancel":"取消","modalRebootTitle":"確定要立即重新啟動電腦？","modalRebootDesc":"桌面版 .bat 工具會直接執行 shutdown /r /t 0。此處僅模擬確認流程，不會重啟您的裝置。","modalRebootConfirm":"模擬立即重啟","modalRebootRequiredMessage":"目前你已修改了某些服務，有些服務需經過重啟電腦才可以生效，是否立即重啟電腦？","modalBatTitle":"ServiceStudio_Universal.bat 完整腳本","modalBatSubtitle":"單一 UTF-8 (無 BOM, CRLF) 批次檔，雙擊自動提權並啟動 PowerShell WPF 視窗。","btnCopyScript":"複製完整程式碼","btnDownloadBat":"下載 .bat 檔案","btnClose":"關閉","emptySearchTitle":"找不到符合條件的項目","emptySearchDesc":"請嘗試調整搜尋關鍵字或切換左側分類篩選。","btnClearSearch":"清除搜尋條件","kindCoreComponent":"核心元件","kindUwpApp":"UWP 應用程式","toastServiceUpdated":"已套用服務變更：{name}","toastCoreRestored":"已將所有核心底層與受保護服務恢復為出廠預設值。","toastSettingsRestored":"軌道 A 完成：已還原所有服務設定（未恢復已卸載的應用程式與元件）。","toastRegExported":"已匯出服務登錄檔備份 (.reg)。","toastRegImported":"已從備份檔還原服務啟動設定。","toastAppUninstalled":"已徹底卸載並封鎖佈建套件：{name}","toastCoreRemoved":"已永久移除並寫入防重裝原則：{name}","toastBloatRemoved":"已批次卸載 {count} 個強烈建議移除的應用程式。","toastSelectedRestored":"軌道 B 完成：已還原 {count} 個勾選項目。","toastAllAppsRestored":"軌道 B 完成：已還原所有 {count} 個已卸載元件與程式。","toastRescanned":"已完成系統服務與 Appx 套件重新掃描。","toastCopied":"已將完整 .bat 腳本複製到剪貼簿。","toastBatDownloaded":"已開始下載 ServiceStudio_Universal.bat。","toastRebootSimulated":"已執行重啟確認模擬 (shutdown /r /t 0)。","toastSelectItemFirst":"請先從清單選取一個項目。"},"zh-CN":{"appTitle":"ServiceStudio","appSubtitle":"Windows 7 / 10 / 11 全权限控制工作台","navAll":"所有系统服务","navNormal":"一般正常服务","navRunning":"正在运行中服务","navDisabled":"已禁用服务","navCore":"核心底层服务","navDriver":"核心驱动服务","navApps":"内置应用卸载专区","sectionProtection":"系统防护与还原","btnExportReg":"一键导出备份 (.reg)","btnImportReg":"一键还原备份 (.reg)","btnRestoreSettings":"一键还原所有设置","btnRestoreCore":"一键还原核心服务","btnReboot":"一键重启电脑","btnExportBat":"导出单一 .bat 脚本","searchServicesPlaceholder":"搜索服务代码、显示名称或用途关键词...","searchAppsPlaceholder":"搜索包名、应用名称或发布者...","btnRescan":"重新扫描","btnCheckUpdate":"检查更新","updateDialogTitle":"检查更新","updateChecking":"正在检查更新...","updateDownloading":"正在下载...","updateUpToDate":"目前尚无新版本，请稍后再检查更新。","updateUrlNotConfigured":"尚未设置云端更新网址（$script:RemoteBatUrl），请先填入您的 .bat 直链地址。","updateFailed":"检查更新失败：{error}","updateInvalidFile":"下载的文件不是有效的 ServiceStudio .bat 脚本，已取消更新。","updateApplying":"正在替换文件...","updateDoneTitle":"检查更新完成","btnOk":"好的","languageLabel":"语言","colServiceCode":"服务代码","colDisplayName":"显示名称","colServiceType":"服务类型","colRunState":"运行状态","colStartType":"启动类型","colPackageName":"包名称","colLocalName":"应用名称","colPublisher":"发布者","colRecommend":"卸载建议","stateRunning":"运行中","stateStopped":"已停止","stateRemoved":"已永久移除","stateInstalled":"已安装","start0":"引导 (0)","start1":"系统 (1)","start2":"自动 (2)","start3":"手动 (3)","start4":"禁用 (4)","catNormal":"一般服务","catCore":"核心底层","catDriver":"核心驱动","catProtected":"受保护服务","btnStart":"启动","btnStop":"停止","btnKill":"强制终止进程","btnSetBoot":"设为引导 Boot","btnSetSystem":"设为系统 System","btnSetAuto":"设为自动","btnSetManual":"设为手动","btnSetDisable":"设为禁用","coreRemoveHeading":"核心系统组件永久移除","coreRemoveSub":"移除后将自动写入防重装注册表策略与记录文件，可随时选择性还原。","btnRemoveIE":"永久移除 IE 旧版浏览器","btnRemoveEdge":"永久移除 Microsoft Edge","btnRemoveOneDrive":"永久移除 OneDrive","btnRemoveFirewall":"永久移除 Windows 内置防火墙","btnUninstallApp":"彻底卸载选中应用","btnSelectiveRestore":"还原所选组件与程序","btnUninstallBloat":"一键卸载强烈建议移除项","btnRestoreAllApps":"一键还原所有已卸载项","recSafe":"可安全关闭","recCaution":"谨慎评估","recKeepService":"不建议关闭","recStrongUninstall":"强烈建议卸载","recOptionalUninstall":"可按需卸载","recKeepApp":"不建议卸载","inspectorTitle":"多国语言解析与建议","inspectorEmpty":"请在左侧列表选择任何服务或内置应用，以查看用途说明与系统影响评估。","inspectorPurpose":"用途说明","inspectorAdvice":"停用与卸载建议","inspectorImpact":"系统影响评估","inspectorResource":"后台内存估算","inspectorBinary":"注册表执行路径","inspectorDefaultStart":"出厂默认启动值","inspectorPackage":"完整包标识符","inspectorBlockKey":"防重装封锁键","inspectorUninstallCmd":"移除执行命令","inspectorRestoreCmd":"还原执行命令","modalCoreTitle":"是否修改核心服务？","modalCoreSubtitle":"注意：有可能造成电脑损坏","btnYes":"是","btnNo":"否","modalRestoreTitle":"选择性还原组件与程序","modalRestoreDesc":"读取 ServiceStudio_Uninstalled.json 中的已移除记录。仅勾选项目会解除封锁并重新安装。","modalRestoreEmpty":"当前没有已卸载的核心组件或 UWP 应用记录。","btnSelectAll":"全选","btnDeselectAll":"取消全选","btnConfirmRestoreSelected":"确认还原勾选项","btnCancel":"取消","modalRebootTitle":"确定要立即重启电脑？","modalRebootDesc":"桌面版 .bat 工具会直接执行 shutdown /r /t 0。此处仅模拟确认流程。","modalRebootConfirm":"模拟立即重启","modalRebootRequiredMessage":"目前你已修改了某些服务，有些服务需经过重启电脑才可以生效，是否立即重启电脑？","modalBatTitle":"ServiceStudio_Universal.bat 完整脚本","modalBatSubtitle":"单一 UTF-8 (无 BOM, CRLF) 批处理文件，双击自动提权并启动 PowerShell WPF 窗口。","btnCopyScript":"复制完整代码","btnDownloadBat":"下载 .bat 文件","btnClose":"关闭","emptySearchTitle":"找不到符合条件的项目","emptySearchDesc":"请尝试调整搜索关键词或切换左侧分类筛选。","btnClearSearch":"清除搜索条件","kindCoreComponent":"核心组件","kindUwpApp":"UWP 应用","toastServiceUpdated":"已应用服务变更：{name}","toastCoreRestored":"已将所有核心底层与受保护服务恢复为出厂默认值。","toastSettingsRestored":"轨道 A 完成：已还原所有服务设置（未恢复已卸载的应用与组件）。","toastRegExported":"已导出服务注册表备份 (.reg)。","toastRegImported":"已从备份文件还原服务启动设置。","toastAppUninstalled":"已彻底卸载并封锁预置包：{name}","toastCoreRemoved":"已永久移除并写入防重装策略：{name}","toastBloatRemoved":"已批量卸载 {count} 个强烈建议移除的应用。","toastSelectedRestored":"轨道 B 完成：已还原 {count} 个勾选项。","toastAllAppsRestored":"轨道 B 完成：已还原所有 {count} 个已卸载组件与程序。","toastRescanned":"已完成系统服务与 Appx 包重新扫描。","toastCopied":"已将完整 .bat 脚本复制到剪贴板。","toastBatDownloaded":"已开始下载 ServiceStudio_Universal.bat。","toastRebootSimulated":"已执行重启确认模拟 (shutdown /r /t 0)。","toastSelectItemFirst":"请先从列表中选择一个项目。"},"en-US":{"appTitle":"ServiceStudio","appSubtitle":"Windows 7 / 10 / 11 Full-Privilege Workbench","navAll":"All System Services","navNormal":"Standard Services","navRunning":"Running Services","navDisabled":"Disabled Services","navCore":"Core System Services","navDriver":"Kernel Drivers","navApps":"Built-in App Uninstaller","sectionProtection":"Protection & Restore","btnExportReg":"Export Backup (.reg)","btnImportReg":"Restore Backup (.reg)","btnRestoreSettings":"Restore All Settings","btnRestoreCore":"Restore Core Services","btnReboot":"Restart Computer","btnExportBat":"Export Single .bat","searchServicesPlaceholder":"Search service ID, display name, or keyword...","searchAppsPlaceholder":"Search package name, app title, or publisher...","btnRescan":"Rescan","btnCheckUpdate":"Check Update","updateDialogTitle":"Check for Updates","updateChecking":"Checking for updates...","updateDownloading":"Downloading update...","updateUpToDate":"No new version is available right now. Please check for updates later.","updateUrlNotConfigured":"Remote update URL ($script:RemoteBatUrl) is not configured yet.","updateFailed":"Update check failed: {error}","updateInvalidFile":"Downloaded file is not a valid ServiceStudio .bat script. Update canceled.","updateApplying":"Replacing file...","updateDoneTitle":"Update check complete","btnOk":"OK","languageLabel":"Language","colServiceCode":"Service ID","colDisplayName":"Display Name","colServiceType":"Type","colRunState":"State","colStartType":"Startup","colPackageName":"Package Name","colLocalName":"App Name","colPublisher":"Publisher","colRecommend":"Recommendation","stateRunning":"Running","stateStopped":"Stopped","stateRemoved":"Removed","stateInstalled":"Installed","start0":"Boot (0)","start1":"System (1)","start2":"Auto (2)","start3":"Manual (3)","start4":"Disabled (4)","catNormal":"Standard","catCore":"Core","catDriver":"Driver","catProtected":"Protected","btnStart":"Start","btnStop":"Stop","btnKill":"Force Kill PID","btnSetBoot":"Set Boot (0)","btnSetSystem":"Set System (1)","btnSetAuto":"Set Auto (2)","btnSetManual":"Set Manual (3)","btnSetDisable":"Disable (4)","coreRemoveHeading":"Permanent Core Component Removal","coreRemoveSub":"Removal writes reinstall-block policies and records entries to %ProgramData% for selective recovery.","btnRemoveIE":"Remove Legacy IE","btnRemoveEdge":"Remove Microsoft Edge","btnRemoveOneDrive":"Remove OneDrive","btnRemoveFirewall":"Remove Windows Firewall","btnUninstallApp":"Uninstall Selected App","btnSelectiveRestore":"Restore Selected Items","btnUninstallBloat":"Remove Strongly Recommended","btnRestoreAllApps":"Restore All Removed","recSafe":"Safe to Disable","recCaution":"Review Carefully","recKeepService":"Keep Enabled","recStrongUninstall":"Strongly Recommend","recOptionalUninstall":"Optional Removal","recKeepApp":"Keep Installed","inspectorTitle":"Analysis & Recommendation","inspectorEmpty":"Select any service or built-in app from the list to inspect its purpose and impact.","inspectorPurpose":"Purpose","inspectorAdvice":"Recommendation","inspectorImpact":"System Impact","inspectorResource":"Background Memory","inspectorBinary":"Registry Image Path","inspectorDefaultStart":"Factory Default Start","inspectorPackage":"Full Package Name","inspectorBlockKey":"Block Registry Key","inspectorUninstallCmd":"Removal Command","inspectorRestoreCmd":"Restore Command","modalCoreTitle":"Modify Core Service?","modalCoreSubtitle":"Warning: This may damage your computer","btnYes":"Yes","btnNo":"No","modalRestoreTitle":"Selective Restore Components & Apps","modalRestoreDesc":"Loaded from ServiceStudio_Uninstalled.json. Only checked items will be unblocked and reinstalled.","modalRestoreEmpty":"No removed core components or UWP apps are currently recorded.","btnSelectAll":"Select All","btnDeselectAll":"Clear All","btnConfirmRestoreSelected":"Restore Checked Items","btnCancel":"Cancel","modalRebootTitle":"Restart Computer Now?","modalRebootDesc":"The desktop .bat runs shutdown /r /t 0. This browser workbench simulates confirmation safely.","modalRebootConfirm":"Simulate Restart","modalRebootRequiredMessage":"You have currently modified some services. Some services require a computer restart to take effect. Restart the computer now?","modalBatTitle":"ServiceStudio_Universal.bat Full Script","modalBatSubtitle":"Single no-BOM UTF-8 CRLF batch file with auto-elevation and embedded PowerShell WPF UI.","btnCopyScript":"Copy Full Script","btnDownloadBat":"Download .bat","btnClose":"Close","emptySearchTitle":"No matching items","emptySearchDesc":"Adjust your search keyword or switch the sidebar filter.","btnClearSearch":"Clear Search","kindCoreComponent":"Core Component","kindUwpApp":"UWP App","toastServiceUpdated":"Updated service: {name}","toastCoreRestored":"Core and protected services restored to factory defaults.","toastSettingsRestored":"Track A complete: service settings restored (removed apps kept removed).","toastRegExported":"Exported service registry backup (.reg).","toastRegImported":"Restored service startup settings from backup.","toastAppUninstalled":"Removed and deprovisioned: {name}","toastCoreRemoved":"Permanently removed with block policy: {name}","toastBloatRemoved":"Removed {count} strongly recommended apps.","toastSelectedRestored":"Track B complete: restored {count} selected items.","toastAllAppsRestored":"Track B complete: restored all {count} removed items.","toastRescanned":"System services and Appx inventory rescanned.","toastCopied":"Complete .bat script copied to clipboard.","toastBatDownloaded":"Started downloading ServiceStudio_Universal.bat.","toastRebootSimulated":"Restart command simulated (shutdown /r /t 0).","toastSelectItemFirst":"Select an item from the list first."},"ja-JP":{"appTitle":"ServiceStudio","appSubtitle":"Windows 7 / 10 / 11 フル権限管理","navAll":"すべてのサービス","navNormal":"標準サービス","navRunning":"実行中のサービス","navDisabled":"無効なサービス","navCore":"コアシステムサービス","navDriver":"カーネルドライバー","navApps":"標準アプリ完全削除","sectionProtection":"保護と復元","btnExportReg":"バックアップ出力 (.reg)","btnImportReg":"バックアップ復元 (.reg)","btnRestoreSettings":"全設定を元に戻す","btnRestoreCore":"コアサービス復元","btnReboot":"PCを今すぐ再起動","btnExportBat":".bat スクリプト出力","searchServicesPlaceholder":"サービスID、表示名で検索...","searchAppsPlaceholder":"パッケージ名、アプリ名で検索...","btnRescan":"再スキャン","btnCheckUpdate":"更新を確認","updateDialogTitle":"更新を確認","updateChecking":"更新を確認中...","updateDownloading":"ダウンロード中...","updateUpToDate":"現在新しいバージョンはありません。しばらくしてからもう一度確認してください。","updateUrlNotConfigured":"更新URL（$script:RemoteBatUrl）が未設定です。","updateFailed":"更新の確認に失敗しました: {error}","updateInvalidFile":"ダウンロードされたファイルは無効な .bat スクリプトです。","updateApplying":"ファイルを置き換えています...","updateDoneTitle":"更新の確認が完了しました","btnOk":"OK","languageLabel":"言語","colServiceCode":"サービス名","colDisplayName":"表示名","colServiceType":"種類","colRunState":"状態","colStartType":"スタートアップ","colPackageName":"パッケージ名","colLocalName":"アプリ名","colPublisher":"発行元","colRecommend":"削除推奨度","stateRunning":"実行中","stateStopped":"停止","stateRemoved":"削除済み","stateInstalled":"インストール済","start0":"ブート (0)","start1":"システム (1)","start2":"自動 (2)","start3":"手動 (3)","start4":"無効 (4)","catNormal":"標準","catCore":"コア","catDriver":"ドライバー","catProtected":"保護対象","btnStart":"開始","btnStop":"停止","btnKill":"強制終了","btnSetBoot":"ブート (0)","btnSetSystem":"システム (1)","btnSetAuto":"自動 (2)","btnSetManual":"手動 (3)","btnSetDisable":"無効 (4)","coreRemoveHeading":"コアコンポーネントの完全削除","coreRemoveSub":"再インストール防止ポリシーを書き込み、いつでも個別に復元できます。","btnRemoveIE":"旧版 IE を削除","btnRemoveEdge":"Microsoft Edge を削除","btnRemoveOneDrive":"OneDrive を削除","btnRemoveFirewall":"Windows ファイアウォール削除","btnUninstallApp":"選択アプリを完全削除","btnSelectiveRestore":"選択項目を復元","btnUninstallBloat":"強く推奨される項目を一括削除","btnRestoreAllApps":"削除済みをすべて復元","recSafe":"停止可能","recCaution":"要注意","recKeepService":"無効化非推奨","recStrongUninstall":"削除を強く推奨","recOptionalUninstall":"任意で削除","recKeepApp":"保持を推奨","inspectorTitle":"詳細解説と推奨事項","inspectorEmpty":"一覧からサービスまたはアプリを選択して詳細を確認してください。","inspectorPurpose":"用途","inspectorAdvice":"推奨","inspectorImpact":"影響評価","inspectorResource":"メモリ使用目安","inspectorBinary":"実行パス","inspectorDefaultStart":"初期スタートアップ値","inspectorPackage":"完全パッケージ名","inspectorBlockKey":"ブロックレジストリ","inspectorUninstallCmd":"削除コマンド","inspectorRestoreCmd":"復元コマンド","modalCoreTitle":"コアサービスを変更しますか？","modalCoreSubtitle":"注意：パソコンが破損する可能性があります","btnYes":"はい","btnNo":"いいえ","modalRestoreTitle":"選択的復元","modalRestoreDesc":"チェックした項目のみブロックを解除して再インストールします。","modalRestoreEmpty":"削除された項目はありません。","btnSelectAll":"すべて選択","btnDeselectAll":"選択解除","btnConfirmRestoreSelected":"選択項目を復元","btnCancel":"キャンセル","modalRebootTitle":"今すぐ再起動しますか？","modalRebootDesc":"デスクトップ版では shutdown /r /t 0 を実行します。","modalRebootConfirm":"再起動をシミュレート","modalRebootRequiredMessage":"現在いくつかのサービスを変更しました。一部のサービスはコンピューターを再起動しないと有効になりません。今すぐコンピューターを再起動しますか？","modalBatTitle":"ServiceStudio_Universal.bat 完全スクリプト","modalBatSubtitle":"単一 UTF-8 CRLF バッチファイル (PowerShell WPF 内蔵)。","btnCopyScript":"スクリプトをコピー","btnDownloadBat":".bat をダウンロード","btnClose":"閉じる","emptySearchTitle":"該当する項目がありません","emptySearchDesc":"検索条件を変更してください。","btnClearSearch":"検索をクリア","kindCoreComponent":"コア要素","kindUwpApp":"UWP アプリ","toastServiceUpdated":"サービスを更新しました: {name}","toastCoreRestored":"コアサービスを初期値に戻しました。","toastSettingsRestored":"トラックA完了：サービス設定のみ復元しました。","toastRegExported":"レジストリバックアップを出力しました。","toastRegImported":"バックアップから設定を復元しました。","toastAppUninstalled":"完全削除しました: {name}","toastCoreRemoved":"永久削除してブロックしました: {name}","toastBloatRemoved":"{count} 件のアプリを一括削除しました。","toastSelectedRestored":"トラックB完了：{count} 件を復元しました。","toastAllAppsRestored":"トラックB完了：全 {count} 件を復元しました。","toastRescanned":"再スキャンが完了しました。","toastCopied":".bat スクリプトをコピーしました。","toastBatDownloaded":"ダウンロードを開始しました。","toastRebootSimulated":"再起動確認をシミュレートしました。","toastSelectItemFirst":"先に項目を選択してください。"},"ko-KR":{"appTitle":"ServiceStudio","appSubtitle":"Windows 7 / 10 / 11 전체 권한 제어","navAll":"모든 시스템 서비스","navNormal":"일반 서비스","navRunning":"실행 중인 서비스","navDisabled":"사용 안 함 서비스","navCore":"핵심 시스템 서비스","navDriver":"커널 드라이버","navApps":"내장 앱 완전 삭제","sectionProtection":"보호 및 복원","btnExportReg":"백업 내보내기 (.reg)","btnImportReg":"백업 복원 (.reg)","btnRestoreSettings":"모든 설정 복원","btnRestoreCore":"핵심 서비스 복원","btnReboot":"PC 즉시 다시 시작","btnExportBat":".bat 스크립트 내보내기","searchServicesPlaceholder":"서비스 코드, 이름 검색...","searchAppsPlaceholder":"패키지 이름, 앱 이름 검색...","btnRescan":"다시 검색","btnCheckUpdate":"업데이트 확인","updateDialogTitle":"업데이트 확인","updateChecking":"업데이트 확인 중...","updateDownloading":"다운로드 중...","updateUpToDate":"현재 새 버전이 없습니다. 나중에 다시 업데이트를 확인해 주세요.","updateUrlNotConfigured":"원격 업데이트 URL($script:RemoteBatUrl)이 아직 설정되지 않았습니다.","updateFailed":"업데이트 확인 실패: {error}","updateInvalidFile":"다운로드한 파일이 올바른 .bat 스크립트가 아닙니다.","updateApplying":"파일 교체 중...","updateDoneTitle":"업데이트 확인 완료","btnOk":"확인","languageLabel":"언어","colServiceCode":"서비스 ID","colDisplayName":"표시 이름","colServiceType":"유형","colRunState":"상태","colStartType":"시작 유형","colPackageName":"패키지 이름","colLocalName":"앱 이름","colPublisher":"게시자","colRecommend":"삭제 권장","stateRunning":"실행 중","stateStopped":"중지됨","stateRemoved":"제거됨","stateInstalled":"설치됨","start0":"부팅 (0)","start1":"시스템 (1)","start2":"자동 (2)","start3":"수동 (3)","start4":"사용 안 함 (4)","catNormal":"일반","catCore":"핵심","catDriver":"드라이버","catProtected":"보호됨","btnStart":"시작","btnStop":"중지","btnKill":"강제 종료","btnSetBoot":"부팅 (0)","btnSetSystem":"시스템 (1)","btnSetAuto":"자동 (2)","btnSetManual":"수동 (3)","btnSetDisable":"사용 안 함 (4)","coreRemoveHeading":"핵심 시스템 구성 요소 영구 제거","coreRemoveSub":"제거 시 재설치 차단 정책이 기록되며 언제든 선택적으로 복원할 수 있습니다.","btnRemoveIE":"구버전 IE 제거","btnRemoveEdge":"Microsoft Edge 제거","btnRemoveOneDrive":"OneDrive 제거","btnRemoveFirewall":"Windows 방화벽 제거","btnUninstallApp":"선택 앱 완전 삭제","btnSelectiveRestore":"선택 항목 복원","btnUninstallBloat":"권장 삭제 항목 일괄 제거","btnRestoreAllApps":"제거된 항목 모두 복원","recSafe":"중지 가능","recCaution":"주의 필요","recKeepService":"비활성화 비권장","recStrongUninstall":"삭제 강력 권장","recOptionalUninstall":"선택적 삭제","recKeepApp":"유지 권장","inspectorTitle":"상세 분석 및 권장 사항","inspectorEmpty":"목록에서 서비스나 앱을 선택하세요.","inspectorPurpose":"용도","inspectorAdvice":"권장","inspectorImpact":"시스템 영향","inspectorResource":"백그라운드 메모리","inspectorBinary":"실행 경로","inspectorDefaultStart":"기본 시작 값","inspectorPackage":"전체 패키지 이름","inspectorBlockKey":"차단 레지스트리 키","inspectorUninstallCmd":"제거 명령","inspectorRestoreCmd":"복원 명령","modalCoreTitle":"핵심 서비스를 수정하시겠습니까?","modalCoreSubtitle":"주의: 컴퓨터가 손상될 수 있습니다","btnYes":"예","btnNo":"아니요","modalRestoreTitle":"구성 요소 및 앱 선택 복원","modalRestoreDesc":"선택한 항목만 차단을 해제하고 다시 설치합니다.","modalRestoreEmpty":"제거된 항목 기록이 없습니다.","btnSelectAll":"전체 선택","btnDeselectAll":"선택 해제","btnConfirmRestoreSelected":"선택 항목 복원","btnCancel":"취소","modalRebootTitle":"지금 다시 시작하시겠습니까?","modalRebootDesc":"데스크톱 .bat는 shutdown /r /t 0을 실행합니다.","modalRebootConfirm":"다시 시작 시뮬레이션","modalRebootRequiredMessage":"현재 일부 서비스를 수정했습니다. 일부 서비스는 컴퓨터를 다시 시작해야 적용됩니다. 지금 컴퓨터를 다시 시작하시겠습니까?","modalBatTitle":"ServiceStudio_Universal.bat 스크립트","modalBatSubtitle":"단일 UTF-8 CRLF 배치 파일 (PowerShell WPF 내장).","btnCopyScript":"스크립트 복사","btnDownloadBat":".bat 다운로드","btnClose":"닫기","emptySearchTitle":"일치하는 항목 없음","emptySearchDesc":"검색어를 조정하거나 필터를 변경하세요.","btnClearSearch":"검색 지우기","kindCoreComponent":"핵심 요소","kindUwpApp":"UWP 앱","toastServiceUpdated":"서비스 업데이트됨: {name}","toastCoreRestored":"핵심 서비스가 기본값으로 복원되었습니다.","toastSettingsRestored":"트랙 A 완료: 서비스 설정만 복원됨.","toastRegExported":"레지스트리 백업(.reg)을 내보냈습니다.","toastRegImported":"백업에서 설정을 복원했습니다.","toastAppUninstalled":"완전 제거됨: {name}","toastCoreRemoved":"영구 제거 및 차단됨: {name}","toastBloatRemoved":"{count}개 앱을 제거했습니다.","toastSelectedRestored":"트랙 B 완료: {count}개 항목 복원됨.","toastAllAppsRestored":"트랙 B 완료: 전체 {count}개 복원됨.","toastRescanned":"다시 검색이 완료되었습니다.","toastCopied":".bat 스크립트를 복사했습니다.","toastBatDownloaded":".bat 다운로드를 시작했습니다.","toastRebootSimulated":"다시 시작을 시뮬레이션했습니다.","toastSelectItemFirst":"먼저 항목을 선택하세요."},"ar-SA":{"appTitle":"ServiceStudio","appSubtitle":"لوحة تحكم Windows 7 / 10 / 11 بصلاحيات كاملة","navAll":"جميع خدمات النظام","navNormal":"الخدمات القياسية","navRunning":"الخدمات قيد التشغيل","navDisabled":"الخدمات المعطلة","navCore":"الخدمات الأساسية","navDriver":"برامج تشغيل النواة","navApps":"إزالة التطبيقات المدمجة","sectionProtection":"الحماية والاستعادة","btnExportReg":"تصدير نسخة احتياطية (.reg)","btnImportReg":"استعادة نسخة احتياطية (.reg)","btnRestoreSettings":"استعادة جميع الإعدادات","btnRestoreCore":"استعادة الخدمات الأساسية","btnReboot":"إعادة تشغيل الكمبيوتر","btnExportBat":"تصدير ملف .bat واحد","searchServicesPlaceholder":"ابحث عن رمز الخدمة أو الاسم...","searchAppsPlaceholder":"ابحث عن الحزمة أو التطبيق...","btnRescan":"إعادة الفحص","btnCheckUpdate":"التحقق من التحديث","updateDialogTitle":"التحقق من التحديثات","updateChecking":"جارٍ التحقق من التحديثات...","updateDownloading":"جارٍ التنزيل...","updateUpToDate":"لا يوجد إصدار جديد حاليًا. يُرجى التحقق من التحديثات لاحقًا.","updateUrlNotConfigured":"لم يتم تعيين رابط التحديث ($script:RemoteBatUrl) بعد.","updateFailed":"فشل التحقق من التحديث: {error}","updateInvalidFile":"الملف الذي تم تنزيله ليس سكربت .bat صالحاً.","updateApplying":"جارٍ استبدال الملف...","updateDoneTitle":"اكتمل التحقق من التحديثات","btnOk":"حسنًا","languageLabel":"اللغة","colServiceCode":"رمز الخدمة","colDisplayName":"اسم العرض","colServiceType":"النوع","colRunState":"الحالة","colStartType":"نوع البدء","colPackageName":"اسم الحزمة","colLocalName":"اسم التطبيق","colPublisher":"الناشر","colRecommend":"التوصية","stateRunning":"قيد التشغيل","stateStopped":"متوقف","stateRemoved":"محذوف نهائياً","stateInstalled":"مثبت","start0":"إقلاع (0)","start1":"نظام (1)","start2":"تلقائي (2)","start3":"يدوي (3)","start4":"معطل (4)","catNormal":"قياسي","catCore":"أساسي","catDriver":"تعريف","catProtected":"محمي","btnStart":"تشغيل","btnStop":"إيقاف","btnKill":"إنهاء قسري","btnSetBoot":"تعيين إقلاع (0)","btnSetSystem":"تعيين نظام (1)","btnSetAuto":"تلقائي (2)","btnSetManual":"يدوي (3)","btnSetDisable":"تعطيل (4)","coreRemoveHeading":"إزالة المكونات الأساسية نهائياً","coreRemoveSub":"تتم إضافة سياسات منع إعادة التثبيت وتسجيل العناصر للاستعادة الانتقائية.","btnRemoveIE":"إزالة IE القديم","btnRemoveEdge":"إزالة Microsoft Edge","btnRemoveOneDrive":"إزالة OneDrive","btnRemoveFirewall":"إزالة جدار حماية Windows","btnUninstallApp":"إزالة التطبيق المحدد","btnSelectiveRestore":"استعادة العناصر المحددة","btnUninstallBloat":"إزالة الموصى بحذفها بشدة","btnRestoreAllApps":"استعادة الكل","recSafe":"آمن للتعطيل","recCaution":"راجع بحذر","recKeepService":"يُنصح بالإبقاء","recStrongUninstall":"يُنصح بشدة بالإزالة","recOptionalUninstall":"إزالة اختيارية","recKeepApp":"يُنصح بالإبقاء","inspectorTitle":"التحليل والتوصيات","inspectorEmpty":"اختر أي خدمة أو تطبيق لعرض الشرح والأثر على النظام.","inspectorPurpose":"الغرض","inspectorAdvice":"التوصية","inspectorImpact":"تأثير النظام","inspectorResource":"ذاكرة الخلفية","inspectorBinary":"مسار التسجيل","inspectorDefaultStart":"القيمة الافتراضية","inspectorPackage":"اسم الحزمة الكامل","inspectorBlockKey":"مفتاح منع إعادة التثبيت","inspectorUninstallCmd":"أمر الإزالة","inspectorRestoreCmd":"أمر الاستعادة","modalCoreTitle":"هل تريد تعديل خدمة أساسية؟","modalCoreSubtitle":"تحذير: قد يؤدي ذلك إلى تلف الكمبيوتر","btnYes":"نعم","btnNo":"لا","modalRestoreTitle":"الاستعادة الانتقائية للمكونات والتطبيقات","modalRestoreDesc":"يتم عرض العناصر المسجلة في ServiceStudio_Uninstalled.json. سيتم استعادة العناصر المحددة فقط.","modalRestoreEmpty":"لا توجد مكونات أو تطبيقات محذوفة حالياً.","btnSelectAll":"تحديد الكل","btnDeselectAll":"إلغاء التحديد","btnConfirmRestoreSelected":"استعادة المحدد","btnCancel":"إلغاء","modalRebootTitle":"إعادة تشغيل الكمبيوتر الآن؟","modalRebootDesc":"يقوم ملف .bat بتنفيذ shutdown /r /t 0. تتم المحاكاة هنا بأمان.","modalRebootConfirm":"محاكاة إعادة التشغيل","modalRebootRequiredMessage":"لقد قمت حالياً بتعديل بعض الخدمات. تتطلب بعض الخدمات إعادة تشغيل الكمبيوتر لتصبح سارية المفعول. هل تريد إعادة تشغيل الكمبيوتر الآن؟","modalBatTitle":"ملف ServiceStudio_Universal.bat الكامل","modalBatSubtitle":"ملف دفعي واحد بترميز UTF-8 وواجهة PowerShell WPF.","btnCopyScript":"نسخ السكربت الكامل","btnDownloadBat":"تنزيل ملف .bat","btnClose":"إغلاق","emptySearchTitle":"لا توجد نتائج مطابقة","emptySearchDesc":"جرب تغيير كلمات البحث أو الفلتر.","btnClearSearch":"مسح البحث","kindCoreComponent":"مكون أساسي","kindUwpApp":"تطبيق UWP","toastServiceUpdated":"تم تحديث الخدمة: {name}","toastCoreRestored":"تمت استعادة الخدمات الأساسية إلى الافتراضي.","toastSettingsRestored":"المسار A مكتمل: تمت استعادة إعدادات الخدمات فقط.","toastRegExported":"تم تصدير النسخة الاحتياطية (.reg).","toastRegImported":"تمت استعادة إعدادات الخدمات من النسخة.","toastAppUninstalled":"تمت الإزالة النهائية: {name}","toastCoreRemoved":"تمت الإزالة ومنع إعادة التثبيت: {name}","toastBloatRemoved":"تمت إزالة {count} تطبيقات.","toastSelectedRestored":"المسار B مكتمل: تمت استعادة {count} عناصر.","toastAllAppsRestored":"المسار B مكتمل: تمت استعادة جميع العناصر ({count}).","toastRescanned":"تمت إعادة فحص الخدمات والتطبيقات.","toastCopied":"تم نسخ ملف .bat إلى الحافظة.","toastBatDownloaded":"بدأ تنزيل ServiceStudio_Universal.bat.","toastRebootSimulated":"تمت محاكاة إعادة التشغيل.","toastSelectItemFirst":"يرجى تحديد عنصر أولاً."},"es-ES":{"appTitle":"ServiceStudio","appSubtitle":"Windows 7 / 10 / 11 Full-Privilege Workbench","navAll":"Todos los servicios","navNormal":"Servicios estándar","navRunning":"En ejecución","navDisabled":"Deshabilitados","navCore":"Servicios principales","navDriver":"Controladores","navApps":"Desinstalar apps","sectionProtection":"Protection & Restore","btnExportReg":"Exportar copia (.reg)","btnImportReg":"Restaurar copia (.reg)","btnRestoreSettings":"Restaurar ajustes","btnRestoreCore":"Restaurar núcleo","btnReboot":"Reiniciar PC","btnExportBat":"Exportar .bat","searchServicesPlaceholder":"Search service ID, display name, or keyword...","searchAppsPlaceholder":"Search package name, app title, or publisher...","btnRescan":"Rescan","btnCheckUpdate":"Buscar actualización","updateDialogTitle":"Buscar actualizaciones","updateChecking":"Buscando actualizaciones...","updateDownloading":"Descargando...","updateUpToDate":"No hay ninguna versión nueva por ahora. Vuelve a comprobar más tarde.","updateUrlNotConfigured":"Remote update URL ($script:RemoteBatUrl) is not configured yet.","updateFailed":"Update check failed: {error}","updateInvalidFile":"Downloaded file is not a valid ServiceStudio .bat script. Update canceled.","updateApplying":"Reemplazando archivo...","updateDoneTitle":"Comprobación de actualización completada","btnOk":"Aceptar","languageLabel":"Language","colServiceCode":"Service ID","colDisplayName":"Display Name","colServiceType":"Type","colRunState":"State","colStartType":"Startup","colPackageName":"Package Name","colLocalName":"App Name","colPublisher":"Publisher","colRecommend":"Recommendation","stateRunning":"En ejecución","stateStopped":"Detenido","stateRemoved":"Removed","stateInstalled":"Installed","start0":"Boot (0)","start1":"System (1)","start2":"Auto (2)","start3":"Manual (3)","start4":"Disabled (4)","catNormal":"Standard","catCore":"Core","catDriver":"Driver","catProtected":"Protected","btnStart":"Iniciar","btnStop":"Detener","btnKill":"Terminar proceso","btnSetBoot":"Set Boot (0)","btnSetSystem":"Set System (1)","btnSetAuto":"Automático","btnSetManual":"Manual","btnSetDisable":"Deshabilitar","coreRemoveHeading":"Permanent Core Component Removal","coreRemoveSub":"Writes reinstall-block policies and saves entries for selective restore.","btnRemoveIE":"Remove Legacy IE","btnRemoveEdge":"Remove Microsoft Edge","btnRemoveOneDrive":"Remove OneDrive","btnRemoveFirewall":"Remove Windows Firewall","btnUninstallApp":"Desinstalar selección","btnSelectiveRestore":"Restaurar seleccionados","btnUninstallBloat":"Quitar recomendadas","btnRestoreAllApps":"Restaurar todo","recSafe":"Seguro desactivar","recCaution":"Revisar con cuidado","recKeepService":"Mantener activo","recStrongUninstall":"Muy recomendable quitar","recOptionalUninstall":"Opcional","recKeepApp":"Mantener instalada","inspectorTitle":"Analysis & Recommendation","inspectorEmpty":"Select any service or app from the list to inspect details.","inspectorPurpose":"Purpose","inspectorAdvice":"Recommendation","inspectorImpact":"System Impact","inspectorResource":"Background Memory","inspectorBinary":"Registry Image Path","inspectorDefaultStart":"Factory Default Start","inspectorPackage":"Full Package Name","inspectorBlockKey":"Block Registry Key","inspectorUninstallCmd":"Removal Command","inspectorRestoreCmd":"Restore Command","modalCoreTitle":"¿Modificar servicio principal?","modalCoreSubtitle":"Aviso: Esto puede dañar su equipo","btnYes":"Sí","btnNo":"No","modalRestoreTitle":"Selective Restore Components & Apps","modalRestoreDesc":"Loaded from ServiceStudio_Uninstalled.json. Only checked items are restored.","modalRestoreEmpty":"No removed components or apps recorded.","btnSelectAll":"Select All","btnDeselectAll":"Clear All","btnConfirmRestoreSelected":"Restore Checked Items","btnCancel":"Cancelar","modalRebootTitle":"Restart Computer Now?","modalRebootDesc":"The desktop .bat executes shutdown /r /t 0.","modalRebootConfirm":"Simulate Restart","modalRebootRequiredMessage":"Actualmente has modificado algunos servicios. Algunos servicios requieren reiniciar el equipo para surtir efecto. ¿Reiniciar el equipo ahora?","modalBatTitle":"ServiceStudio_Universal.bat Full Script","modalBatSubtitle":"Single UTF-8 CRLF batch file with embedded PowerShell WPF UI.","btnCopyScript":"Copy Full Script","btnDownloadBat":"Download .bat","btnClose":"Close","emptySearchTitle":"No matching items","emptySearchDesc":"Adjust your search keyword or switch filters.","btnClearSearch":"Clear Search","kindCoreComponent":"Core Component","kindUwpApp":"UWP App","toastServiceUpdated":"Updated service: {name}","toastCoreRestored":"Core services restored to factory defaults.","toastSettingsRestored":"Track A complete: service settings restored.","toastRegExported":"Exported registry backup (.reg).","toastRegImported":"Restored settings from backup.","toastAppUninstalled":"Removed: {name}","toastCoreRemoved":"Permanently removed: {name}","toastBloatRemoved":"Removed {count} apps.","toastSelectedRestored":"Track B complete: restored {count} items.","toastAllAppsRestored":"Track B complete: restored all {count} items.","toastRescanned":"Inventory rescanned.","toastCopied":"Script copied to clipboard.","toastBatDownloaded":"Downloaded ServiceStudio_Universal.bat.","toastRebootSimulated":"Restart simulated.","toastSelectItemFirst":"Select an item first."},"fr-FR":{"appTitle":"ServiceStudio","appSubtitle":"Windows 7 / 10 / 11 Full-Privilege Workbench","navAll":"Tous les services","navNormal":"Services standards","navRunning":"En cours","navDisabled":"Désactivés","navCore":"Services cœur","navDriver":"Pilotes noyau","navApps":"Désinstaller apps","sectionProtection":"Protection & Restore","btnExportReg":"Exporter (.reg)","btnImportReg":"Importer (.reg)","btnRestoreSettings":"Restaurer paramètres","btnRestoreCore":"Restaurer noyau","btnReboot":"Redémarrer PC","btnExportBat":"Exporter .bat","searchServicesPlaceholder":"Search service ID, display name, or keyword...","searchAppsPlaceholder":"Search package name, app title, or publisher...","btnRescan":"Rescan","btnCheckUpdate":"Vérifier les mises à jour","updateDialogTitle":"Vérifier les mises à jour","updateChecking":"Recherche de mises à jour...","updateDownloading":"Téléchargement...","updateUpToDate":"Aucune nouvelle version disponible pour le moment. Veuillez réessayer plus tard.","updateUrlNotConfigured":"Remote update URL ($script:RemoteBatUrl) is not configured yet.","updateFailed":"Update check failed: {error}","updateInvalidFile":"Downloaded file is not a valid ServiceStudio .bat script. Update canceled.","updateApplying":"Remplacement du fichier...","updateDoneTitle":"Vérification des mises à jour terminée","btnOk":"OK","languageLabel":"Language","colServiceCode":"Service ID","colDisplayName":"Display Name","colServiceType":"Type","colRunState":"State","colStartType":"Startup","colPackageName":"Package Name","colLocalName":"App Name","colPublisher":"Publisher","colRecommend":"Recommendation","stateRunning":"En cours","stateStopped":"Arrêté","stateRemoved":"Removed","stateInstalled":"Installed","start0":"Boot (0)","start1":"System (1)","start2":"Auto (2)","start3":"Manual (3)","start4":"Disabled (4)","catNormal":"Standard","catCore":"Core","catDriver":"Driver","catProtected":"Protected","btnStart":"Démarrer","btnStop":"Arrêter","btnKill":"Forcer arrêt","btnSetBoot":"Set Boot (0)","btnSetSystem":"Set System (1)","btnSetAuto":"Automatique","btnSetManual":"Manuel","btnSetDisable":"Désactiver","coreRemoveHeading":"Permanent Core Component Removal","coreRemoveSub":"Writes reinstall-block policies and saves entries for selective restore.","btnRemoveIE":"Remove Legacy IE","btnRemoveEdge":"Remove Microsoft Edge","btnRemoveOneDrive":"Remove OneDrive","btnRemoveFirewall":"Remove Windows Firewall","btnUninstallApp":"Désinstaller","btnSelectiveRestore":"Restaurer la sélection","btnUninstallBloat":"Supprimer recommandées","btnRestoreAllApps":"Tout restaurer","recSafe":"Safe to Disable","recCaution":"Review Carefully","recKeepService":"Keep Enabled","recStrongUninstall":"Strongly Recommend","recOptionalUninstall":"Optional Removal","recKeepApp":"Keep Installed","inspectorTitle":"Analysis & Recommendation","inspectorEmpty":"Select any service or app from the list to inspect details.","inspectorPurpose":"Purpose","inspectorAdvice":"Recommendation","inspectorImpact":"System Impact","inspectorResource":"Background Memory","inspectorBinary":"Registry Image Path","inspectorDefaultStart":"Factory Default Start","inspectorPackage":"Full Package Name","inspectorBlockKey":"Block Registry Key","inspectorUninstallCmd":"Removal Command","inspectorRestoreCmd":"Restore Command","modalCoreTitle":"Modifier ce service cœur ?","modalCoreSubtitle":"Attention : risque d’endommager l’ordinateur","btnYes":"Oui","btnNo":"Non","modalRestoreTitle":"Selective Restore Components & Apps","modalRestoreDesc":"Loaded from ServiceStudio_Uninstalled.json. Only checked items are restored.","modalRestoreEmpty":"No removed components or apps recorded.","btnSelectAll":"Select All","btnDeselectAll":"Clear All","btnConfirmRestoreSelected":"Restore Checked Items","btnCancel":"Annuler","modalRebootTitle":"Restart Computer Now?","modalRebootDesc":"The desktop .bat executes shutdown /r /t 0.","modalRebootConfirm":"Simulate Restart","modalRebootRequiredMessage":"Vous avez actuellement modifié certains services. Certains services nécessitent un redémarrage de l’ordinateur pour prendre effet. Redémarrer l’ordinateur maintenant ?","modalBatTitle":"ServiceStudio_Universal.bat Full Script","modalBatSubtitle":"Single UTF-8 CRLF batch file with embedded PowerShell WPF UI.","btnCopyScript":"Copy Full Script","btnDownloadBat":"Download .bat","btnClose":"Close","emptySearchTitle":"No matching items","emptySearchDesc":"Adjust your search keyword or switch filters.","btnClearSearch":"Clear Search","kindCoreComponent":"Core Component","kindUwpApp":"UWP App","toastServiceUpdated":"Updated service: {name}","toastCoreRestored":"Core services restored to factory defaults.","toastSettingsRestored":"Track A complete: service settings restored.","toastRegExported":"Exported registry backup (.reg).","toastRegImported":"Restored settings from backup.","toastAppUninstalled":"Removed: {name}","toastCoreRemoved":"Permanently removed: {name}","toastBloatRemoved":"Removed {count} apps.","toastSelectedRestored":"Track B complete: restored {count} items.","toastAllAppsRestored":"Track B complete: restored all {count} items.","toastRescanned":"Inventory rescanned.","toastCopied":"Script copied to clipboard.","toastBatDownloaded":"Downloaded ServiceStudio_Universal.bat.","toastRebootSimulated":"Restart simulated.","toastSelectItemFirst":"Select an item first."},"de-DE":{"appTitle":"ServiceStudio","appSubtitle":"Windows 7 / 10 / 11 Full-Privilege Workbench","navAll":"Alle Dienste","navNormal":"Standarddienste","navRunning":"Ausgeführt","navDisabled":"Deaktiviert","navCore":"Kerndienste","navDriver":"Kerneltreiber","navApps":"App-Deinstallation","sectionProtection":"Protection & Restore","btnExportReg":"Backup exportieren (.reg)","btnImportReg":"Backup einspielen (.reg)","btnRestoreSettings":"Einstellungen zurücksetzen","btnRestoreCore":"Kerndienste wiederherst.","btnReboot":"PC neu starten","btnExportBat":".bat exportieren","searchServicesPlaceholder":"Search service ID, display name, or keyword...","searchAppsPlaceholder":"Search package name, app title, or publisher...","btnRescan":"Rescan","btnCheckUpdate":"Nach Updates suchen","updateDialogTitle":"Nach Updates suchen","updateChecking":"Suche nach Updates...","updateDownloading":"Wird heruntergeladen...","updateUpToDate":"Derzeit ist keine neue Version verfügbar. Bitte später erneut prüfen.","updateUrlNotConfigured":"Remote update URL ($script:RemoteBatUrl) is not configured yet.","updateFailed":"Update check failed: {error}","updateInvalidFile":"Downloaded file is not a valid ServiceStudio .bat script. Update canceled.","updateApplying":"Datei wird ersetzt...","updateDoneTitle":"Updateprüfung abgeschlossen","btnOk":"OK","languageLabel":"Language","colServiceCode":"Service ID","colDisplayName":"Display Name","colServiceType":"Type","colRunState":"State","colStartType":"Startup","colPackageName":"Package Name","colLocalName":"App Name","colPublisher":"Publisher","colRecommend":"Recommendation","stateRunning":"Läuft","stateStopped":"Gestoppt","stateRemoved":"Removed","stateInstalled":"Installed","start0":"Boot (0)","start1":"System (1)","start2":"Auto (2)","start3":"Manual (3)","start4":"Disabled (4)","catNormal":"Standard","catCore":"Core","catDriver":"Driver","catProtected":"Protected","btnStart":"Starten","btnStop":"Beenden","btnKill":"Prozess beenden","btnSetBoot":"Set Boot (0)","btnSetSystem":"Set System (1)","btnSetAuto":"Automatisch","btnSetManual":"Manuell","btnSetDisable":"Deaktivieren","coreRemoveHeading":"Permanent Core Component Removal","coreRemoveSub":"Writes reinstall-block policies and saves entries for selective restore.","btnRemoveIE":"Remove Legacy IE","btnRemoveEdge":"Remove Microsoft Edge","btnRemoveOneDrive":"Remove OneDrive","btnRemoveFirewall":"Remove Windows Firewall","btnUninstallApp":"App entfernen","btnSelectiveRestore":"Auswahl wiederherst.","btnUninstallBloat":"Empfohlene entfernen","btnRestoreAllApps":"Alle wiederherstellen","recSafe":"Safe to Disable","recCaution":"Review Carefully","recKeepService":"Keep Enabled","recStrongUninstall":"Strongly Recommend","recOptionalUninstall":"Optional Removal","recKeepApp":"Keep Installed","inspectorTitle":"Analysis & Recommendation","inspectorEmpty":"Select any service or app from the list to inspect details.","inspectorPurpose":"Purpose","inspectorAdvice":"Recommendation","inspectorImpact":"System Impact","inspectorResource":"Background Memory","inspectorBinary":"Registry Image Path","inspectorDefaultStart":"Factory Default Start","inspectorPackage":"Full Package Name","inspectorBlockKey":"Block Registry Key","inspectorUninstallCmd":"Removal Command","inspectorRestoreCmd":"Restore Command","modalCoreTitle":"Kerndienst ändern?","modalCoreSubtitle":"Warnung: Dies kann den Computer beschädigen","btnYes":"Ja","btnNo":"Nein","modalRestoreTitle":"Selective Restore Components & Apps","modalRestoreDesc":"Loaded from ServiceStudio_Uninstalled.json. Only checked items are restored.","modalRestoreEmpty":"No removed components or apps recorded.","btnSelectAll":"Select All","btnDeselectAll":"Clear All","btnConfirmRestoreSelected":"Restore Checked Items","btnCancel":"Abbrechen","modalRebootTitle":"Restart Computer Now?","modalRebootDesc":"The desktop .bat executes shutdown /r /t 0.","modalRebootConfirm":"Simulate Restart","modalRebootRequiredMessage":"Sie haben derzeit einige Dienste geändert. Einige Dienste erfordern einen Neustart des Computers, um wirksam zu werden. Computer jetzt neu starten?","modalBatTitle":"ServiceStudio_Universal.bat Full Script","modalBatSubtitle":"Single UTF-8 CRLF batch file with embedded PowerShell WPF UI.","btnCopyScript":"Copy Full Script","btnDownloadBat":"Download .bat","btnClose":"Close","emptySearchTitle":"No matching items","emptySearchDesc":"Adjust your search keyword or switch filters.","btnClearSearch":"Clear Search","kindCoreComponent":"Core Component","kindUwpApp":"UWP App","toastServiceUpdated":"Updated service: {name}","toastCoreRestored":"Core services restored to factory defaults.","toastSettingsRestored":"Track A complete: service settings restored.","toastRegExported":"Exported registry backup (.reg).","toastRegImported":"Restored settings from backup.","toastAppUninstalled":"Removed: {name}","toastCoreRemoved":"Permanently removed: {name}","toastBloatRemoved":"Removed {count} apps.","toastSelectedRestored":"Track B complete: restored {count} items.","toastAllAppsRestored":"Track B complete: restored all {count} items.","toastRescanned":"Inventory rescanned.","toastCopied":"Script copied to clipboard.","toastBatDownloaded":"Downloaded ServiceStudio_Universal.bat.","toastRebootSimulated":"Restart simulated.","toastSelectItemFirst":"Select an item first."},"ru-RU":{"appTitle":"ServiceStudio","appSubtitle":"Windows 7 / 10 / 11 Full-Privilege Workbench","navAll":"Все службы","navNormal":"Обычные службы","navRunning":"Работающие","navDisabled":"Отключенные","navCore":"Системное ядро","navDriver":"Драйверы ядра","navApps":"Удаление приложений","sectionProtection":"Protection & Restore","btnExportReg":"Экспорт (.reg)","btnImportReg":"Импорт (.reg)","btnRestoreSettings":"Сбросить настройки","btnRestoreCore":"Восстановить ядро","btnReboot":"Перезагрузить ПК","btnExportBat":"Экспорт .bat","searchServicesPlaceholder":"Search service ID, display name, or keyword...","searchAppsPlaceholder":"Search package name, app title, or publisher...","btnRescan":"Rescan","btnCheckUpdate":"Проверить обновления","updateDialogTitle":"Проверка обновлений","updateChecking":"Проверка обновлений...","updateDownloading":"Загрузка...","updateUpToDate":"Новой версии пока нет. Пожалуйста, проверьте обновления позже.","updateUrlNotConfigured":"Remote update URL ($script:RemoteBatUrl) is not configured yet.","updateFailed":"Update check failed: {error}","updateInvalidFile":"Downloaded file is not a valid ServiceStudio .bat script. Update canceled.","updateApplying":"Замена файла...","updateDoneTitle":"Проверка обновлений завершена","btnOk":"ОК","languageLabel":"Language","colServiceCode":"Service ID","colDisplayName":"Display Name","colServiceType":"Type","colRunState":"State","colStartType":"Startup","colPackageName":"Package Name","colLocalName":"App Name","colPublisher":"Publisher","colRecommend":"Recommendation","stateRunning":"Выполняется","stateStopped":"Остановлена","stateRemoved":"Removed","stateInstalled":"Installed","start0":"Boot (0)","start1":"System (1)","start2":"Auto (2)","start3":"Manual (3)","start4":"Disabled (4)","catNormal":"Standard","catCore":"Core","catDriver":"Driver","catProtected":"Protected","btnStart":"Запустить","btnStop":"Остановить","btnKill":"Убить процесс","btnSetBoot":"Set Boot (0)","btnSetSystem":"Set System (1)","btnSetAuto":"Авто","btnSetManual":"Вручную","btnSetDisable":"Отключить","coreRemoveHeading":"Permanent Core Component Removal","coreRemoveSub":"Writes reinstall-block policies and saves entries for selective restore.","btnRemoveIE":"Remove Legacy IE","btnRemoveEdge":"Remove Microsoft Edge","btnRemoveOneDrive":"Remove OneDrive","btnRemoveFirewall":"Remove Windows Firewall","btnUninstallApp":"Удалить","btnSelectiveRestore":"Восстановить выбранные","btnUninstallBloat":"Удалить ненужные","btnRestoreAllApps":"Восстановить всё","recSafe":"Safe to Disable","recCaution":"Review Carefully","recKeepService":"Keep Enabled","recStrongUninstall":"Strongly Recommend","recOptionalUninstall":"Optional Removal","recKeepApp":"Keep Installed","inspectorTitle":"Analysis & Recommendation","inspectorEmpty":"Select any service or app from the list to inspect details.","inspectorPurpose":"Purpose","inspectorAdvice":"Recommendation","inspectorImpact":"System Impact","inspectorResource":"Background Memory","inspectorBinary":"Registry Image Path","inspectorDefaultStart":"Factory Default Start","inspectorPackage":"Full Package Name","inspectorBlockKey":"Block Registry Key","inspectorUninstallCmd":"Removal Command","inspectorRestoreCmd":"Restore Command","modalCoreTitle":"Изменить системную службу?","modalCoreSubtitle":"Внимание: это может повредить компьютер","btnYes":"Да","btnNo":"Нет","modalRestoreTitle":"Selective Restore Components & Apps","modalRestoreDesc":"Loaded from ServiceStudio_Uninstalled.json. Only checked items are restored.","modalRestoreEmpty":"No removed components or apps recorded.","btnSelectAll":"Select All","btnDeselectAll":"Clear All","btnConfirmRestoreSelected":"Restore Checked Items","btnCancel":"Отмена","modalRebootTitle":"Restart Computer Now?","modalRebootDesc":"The desktop .bat executes shutdown /r /t 0.","modalRebootConfirm":"Simulate Restart","modalRebootRequiredMessage":"Сейчас вы изменили некоторые службы. Для вступления в силу некоторых служб требуется перезагрузка компьютера. Перезагрузить компьютер сейчас?","modalBatTitle":"ServiceStudio_Universal.bat Full Script","modalBatSubtitle":"Single UTF-8 CRLF batch file with embedded PowerShell WPF UI.","btnCopyScript":"Copy Full Script","btnDownloadBat":"Download .bat","btnClose":"Close","emptySearchTitle":"No matching items","emptySearchDesc":"Adjust your search keyword or switch filters.","btnClearSearch":"Clear Search","kindCoreComponent":"Core Component","kindUwpApp":"UWP App","toastServiceUpdated":"Updated service: {name}","toastCoreRestored":"Core services restored to factory defaults.","toastSettingsRestored":"Track A complete: service settings restored.","toastRegExported":"Exported registry backup (.reg).","toastRegImported":"Restored settings from backup.","toastAppUninstalled":"Removed: {name}","toastCoreRemoved":"Permanently removed: {name}","toastBloatRemoved":"Removed {count} apps.","toastSelectedRestored":"Track B complete: restored {count} items.","toastAllAppsRestored":"Track B complete: restored all {count} items.","toastRescanned":"Inventory rescanned.","toastCopied":"Script copied to clipboard.","toastBatDownloaded":"Downloaded ServiceStudio_Universal.bat.","toastRebootSimulated":"Restart simulated.","toastSelectItemFirst":"Select an item first."},"pt-BR":{"appTitle":"ServiceStudio","appSubtitle":"Windows 7 / 10 / 11 Full-Privilege Workbench","navAll":"Todos os serviços","navNormal":"Servicios padrão","navRunning":"Em execução","navDisabled":"Desativados","navCore":"Serviços principais","navDriver":"Drivers do kernel","navApps":"Desinstalar apps","sectionProtection":"Protection & Restore","btnExportReg":"Exportar (.reg)","btnImportReg":"Restaurar (.reg)","btnRestoreSettings":"Restaurar ajustes","btnRestoreCore":"Restaurar núcleo","btnReboot":"Reiniciar PC","btnExportBat":"Exportar .bat","searchServicesPlaceholder":"Search service ID, display name, or keyword...","searchAppsPlaceholder":"Search package name, app title, or publisher...","btnRescan":"Rescan","btnCheckUpdate":"Verificar atualização","updateDialogTitle":"Verificar atualizações","updateChecking":"Verificando atualizações...","updateDownloading":"Baixando...","updateUpToDate":"Nenhuma nova versão disponível no momento. Verifique novamente mais tarde.","updateUrlNotConfigured":"Remote update URL ($script:RemoteBatUrl) is not configured yet.","updateFailed":"Update check failed: {error}","updateInvalidFile":"Downloaded file is not a valid ServiceStudio .bat script. Update canceled.","updateApplying":"Substituindo arquivo...","updateDoneTitle":"Verificação de atualização concluída","btnOk":"OK","languageLabel":"Language","colServiceCode":"Service ID","colDisplayName":"Display Name","colServiceType":"Type","colRunState":"State","colStartType":"Startup","colPackageName":"Package Name","colLocalName":"App Name","colPublisher":"Publisher","colRecommend":"Recommendation","stateRunning":"Running","stateStopped":"Stopped","stateRemoved":"Removed","stateInstalled":"Installed","start0":"Boot (0)","start1":"System (1)","start2":"Auto (2)","start3":"Manual (3)","start4":"Disabled (4)","catNormal":"Standard","catCore":"Core","catDriver":"Driver","catProtected":"Protected","btnStart":"Iniciar","btnStop":"Parar","btnKill":"Forçar encerramento","btnSetBoot":"Set Boot (0)","btnSetSystem":"Set System (1)","btnSetAuto":"Set Auto (2)","btnSetManual":"Set Manual (3)","btnSetDisable":"Disable (4)","coreRemoveHeading":"Permanent Core Component Removal","coreRemoveSub":"Writes reinstall-block policies and saves entries for selective restore.","btnRemoveIE":"Remove Legacy IE","btnRemoveEdge":"Remove Microsoft Edge","btnRemoveOneDrive":"Remove OneDrive","btnRemoveFirewall":"Remove Windows Firewall","btnUninstallApp":"Uninstall Selected App","btnSelectiveRestore":"Restore Selected Items","btnUninstallBloat":"Remove Strongly Recommended","btnRestoreAllApps":"Restore All Removed","recSafe":"Safe to Disable","recCaution":"Review Carefully","recKeepService":"Keep Enabled","recStrongUninstall":"Strongly Recommend","recOptionalUninstall":"Optional Removal","recKeepApp":"Keep Installed","inspectorTitle":"Analysis & Recommendation","inspectorEmpty":"Select any service or app from the list to inspect details.","inspectorPurpose":"Purpose","inspectorAdvice":"Recommendation","inspectorImpact":"System Impact","inspectorResource":"Background Memory","inspectorBinary":"Registry Image Path","inspectorDefaultStart":"Factory Default Start","inspectorPackage":"Full Package Name","inspectorBlockKey":"Block Registry Key","inspectorUninstallCmd":"Removal Command","inspectorRestoreCmd":"Restore Command","modalCoreTitle":"Modificar serviço principal?","modalCoreSubtitle":"Aviso: Pode danificar o computador","btnYes":"Sim","btnNo":"Não","modalRestoreTitle":"Selective Restore Components & Apps","modalRestoreDesc":"Loaded from ServiceStudio_Uninstalled.json. Only checked items are restored.","modalRestoreEmpty":"No removed components or apps recorded.","btnSelectAll":"Select All","btnDeselectAll":"Clear All","btnConfirmRestoreSelected":"Restore Checked Items","btnCancel":"Cancelar","modalRebootTitle":"Restart Computer Now?","modalRebootDesc":"The desktop .bat executes shutdown /r /t 0.","modalRebootConfirm":"Simulate Restart","modalRebootRequiredMessage":"Atualmente você modificou alguns serviços. Alguns serviços exigem a reinicialização do computador para entrar em vigor. Reiniciar o computador agora?","modalBatTitle":"ServiceStudio_Universal.bat Full Script","modalBatSubtitle":"Single UTF-8 CRLF batch file with embedded PowerShell WPF UI.","btnCopyScript":"Copy Full Script","btnDownloadBat":"Download .bat","btnClose":"Close","emptySearchTitle":"No matching items","emptySearchDesc":"Adjust your search keyword or switch filters.","btnClearSearch":"Clear Search","kindCoreComponent":"Core Component","kindUwpApp":"UWP App","toastServiceUpdated":"Updated service: {name}","toastCoreRestored":"Core services restored to factory defaults.","toastSettingsRestored":"Track A complete: service settings restored.","toastRegExported":"Exported registry backup (.reg).","toastRegImported":"Restored settings from backup.","toastAppUninstalled":"Removed: {name}","toastCoreRemoved":"Permanently removed: {name}","toastBloatRemoved":"Removed {count} apps.","toastSelectedRestored":"Track B complete: restored {count} items.","toastAllAppsRestored":"Track B complete: restored all {count} items.","toastRescanned":"Inventory rescanned.","toastCopied":"Script copied to clipboard.","toastBatDownloaded":"Downloaded ServiceStudio_Universal.bat.","toastRebootSimulated":"Restart simulated.","toastSelectItemFirst":"Select an item first."},"hi-IN":{"appTitle":"ServiceStudio","appSubtitle":"Windows 7 / 10 / 11 Full-Privilege Workbench","navAll":"सभी सिस्टम सेवाएं","navNormal":"सामान्य सेवाएं","navRunning":"चल रही सेवाएं","navDisabled":"अक्षम सेवाएं","navCore":"मुख्य सेवाएं","navDriver":"कर्नल ड्राइवर","navApps":"ऐप अनइंस्टॉलर","sectionProtection":"Protection & Restore","btnExportReg":"Export Backup (.reg)","btnImportReg":"Restore Backup (.reg)","btnRestoreSettings":"Restore All Settings","btnRestoreCore":"Restore Core Services","btnReboot":"Restart Computer","btnExportBat":".bat निर्यात करें","searchServicesPlaceholder":"Search service ID, display name, or keyword...","searchAppsPlaceholder":"Search package name, app title, or publisher...","btnRescan":"Rescan","btnCheckUpdate":"अपडेट जांचें","updateDialogTitle":"अपडेट जांचें","updateChecking":"अपडेट की जांच हो रही है...","updateDownloading":"डाउनलोड हो रहा है...","updateUpToDate":"अभी कोई नया संस्करण उपलब्ध नहीं है। कृपया बाद में पुनः जांचें।","updateUrlNotConfigured":"Remote update URL ($script:RemoteBatUrl) is not configured yet.","updateFailed":"Update check failed: {error}","updateInvalidFile":"Downloaded file is not a valid ServiceStudio .bat script. Update canceled.","updateApplying":"फ़ाइल बदली जा रही है...","updateDoneTitle":"अपडेट जांच पूर्ण","btnOk":"ठीक है","languageLabel":"Language","colServiceCode":"Service ID","colDisplayName":"Display Name","colServiceType":"Type","colRunState":"State","colStartType":"Startup","colPackageName":"Package Name","colLocalName":"App Name","colPublisher":"Publisher","colRecommend":"Recommendation","stateRunning":"Running","stateStopped":"Stopped","stateRemoved":"Removed","stateInstalled":"Installed","start0":"Boot (0)","start1":"System (1)","start2":"Auto (2)","start3":"Manual (3)","start4":"Disabled (4)","catNormal":"Standard","catCore":"Core","catDriver":"Driver","catProtected":"Protected","btnStart":"Start","btnStop":"Stop","btnKill":"Force Kill PID","btnSetBoot":"Set Boot (0)","btnSetSystem":"Set System (1)","btnSetAuto":"Set Auto (2)","btnSetManual":"Set Manual (3)","btnSetDisable":"Disable (4)","coreRemoveHeading":"Permanent Core Component Removal","coreRemoveSub":"Writes reinstall-block policies and saves entries for selective restore.","btnRemoveIE":"Remove Legacy IE","btnRemoveEdge":"Remove Microsoft Edge","btnRemoveOneDrive":"Remove OneDrive","btnRemoveFirewall":"Remove Windows Firewall","btnUninstallApp":"Uninstall Selected App","btnSelectiveRestore":"Restore Selected Items","btnUninstallBloat":"Remove Strongly Recommended","btnRestoreAllApps":"Restore All Removed","recSafe":"Safe to Disable","recCaution":"Review Carefully","recKeepService":"Keep Enabled","recStrongUninstall":"Strongly Recommend","recOptionalUninstall":"Optional Removal","recKeepApp":"Keep Installed","inspectorTitle":"Analysis & Recommendation","inspectorEmpty":"Select any service or app from the list to inspect details.","inspectorPurpose":"Purpose","inspectorAdvice":"Recommendation","inspectorImpact":"System Impact","inspectorResource":"Background Memory","inspectorBinary":"Registry Image Path","inspectorDefaultStart":"Factory Default Start","inspectorPackage":"Full Package Name","inspectorBlockKey":"Block Registry Key","inspectorUninstallCmd":"Removal Command","inspectorRestoreCmd":"Restore Command","modalCoreTitle":"क्या मुख्य सेवा बदलें?","modalCoreSubtitle":"चेतावनी: इससे कंप्यूटर को नुकसान हो सकता है","btnYes":"हाँ","btnNo":"नहीं","modalRestoreTitle":"Selective Restore Components & Apps","modalRestoreDesc":"Loaded from ServiceStudio_Uninstalled.json. Only checked items are restored.","modalRestoreEmpty":"No removed components or apps recorded.","btnSelectAll":"Select All","btnDeselectAll":"Clear All","btnConfirmRestoreSelected":"Restore Checked Items","btnCancel":"रद्द करें","modalRebootTitle":"Restart Computer Now?","modalRebootDesc":"The desktop .bat executes shutdown /r /t 0.","modalRebootConfirm":"Simulate Restart","modalRebootRequiredMessage":"आपने अभी कुछ सेवाओं को संशोधित किया है। कुछ सेवाओं को प्रभावी होने के लिए कंप्यूटर रीस्टार्ट करना आवश्यक है। क्या अभी कंप्यूटर रीस्टार्ट करें?","modalBatTitle":"ServiceStudio_Universal.bat Full Script","modalBatSubtitle":"Single UTF-8 CRLF batch file with embedded PowerShell WPF UI.","btnCopyScript":"Copy Full Script","btnDownloadBat":"Download .bat","btnClose":"Close","emptySearchTitle":"No matching items","emptySearchDesc":"Adjust your search keyword or switch filters.","btnClearSearch":"Clear Search","kindCoreComponent":"Core Component","kindUwpApp":"UWP App","toastServiceUpdated":"Updated service: {name}","toastCoreRestored":"Core services restored to factory defaults.","toastSettingsRestored":"Track A complete: service settings restored.","toastRegExported":"Exported registry backup (.reg).","toastRegImported":"Restored settings from backup.","toastAppUninstalled":"Removed: {name}","toastCoreRemoved":"Permanently removed: {name}","toastBloatRemoved":"Removed {count} apps.","toastSelectedRestored":"Track B complete: restored {count} items.","toastAllAppsRestored":"Track B complete: restored all {count} items.","toastRescanned":"Inventory rescanned.","toastCopied":"Script copied to clipboard.","toastBatDownloaded":"Downloaded ServiceStudio_Universal.bat.","toastRebootSimulated":"Restart simulated.","toastSelectItemFirst":"Select an item first."},"vi-VN":{"appTitle":"ServiceStudio","appSubtitle":"Windows 7 / 10 / 11 Full-Privilege Workbench","navAll":"Tất cả dịch vụ","navNormal":"Dịch vụ chuẩn","navRunning":"Đang chạy","navDisabled":"Đã tắt","navCore":"Dịch vụ cốt lõi","navDriver":"Trình điều khiển","navApps":"Gỡ ứng dụng có sẵn","sectionProtection":"Protection & Restore","btnExportReg":"Export Backup (.reg)","btnImportReg":"Restore Backup (.reg)","btnRestoreSettings":"Restore All Settings","btnRestoreCore":"Restore Core Services","btnReboot":"Restart Computer","btnExportBat":"Xuất file .bat","searchServicesPlaceholder":"Search service ID, display name, or keyword...","searchAppsPlaceholder":"Search package name, app title, or publisher...","btnRescan":"Rescan","btnCheckUpdate":"Kiểm tra cập nhật","updateDialogTitle":"Kiểm tra cập nhật","updateChecking":"Đang kiểm tra cập nhật...","updateDownloading":"Đang tải xuống...","updateUpToDate":"Hiện chưa có phiên bản mới. Vui lòng kiểm tra lại sau.","updateUrlNotConfigured":"Remote update URL ($script:RemoteBatUrl) is not configured yet.","updateFailed":"Update check failed: {error}","updateInvalidFile":"Downloaded file is not a valid ServiceStudio .bat script. Update canceled.","updateApplying":"Đang thay thế tệp...","updateDoneTitle":"Kiểm tra cập nhật hoàn tất","btnOk":"OK","languageLabel":"Language","colServiceCode":"Service ID","colDisplayName":"Display Name","colServiceType":"Type","colRunState":"State","colStartType":"Startup","colPackageName":"Package Name","colLocalName":"App Name","colPublisher":"Publisher","colRecommend":"Recommendation","stateRunning":"Running","stateStopped":"Stopped","stateRemoved":"Removed","stateInstalled":"Installed","start0":"Boot (0)","start1":"System (1)","start2":"Auto (2)","start3":"Manual (3)","start4":"Disabled (4)","catNormal":"Standard","catCore":"Core","catDriver":"Driver","catProtected":"Protected","btnStart":"Khởi động","btnStop":"Dừng","btnKill":"Buộc tắt","btnSetBoot":"Set Boot (0)","btnSetSystem":"Set System (1)","btnSetAuto":"Set Auto (2)","btnSetManual":"Set Manual (3)","btnSetDisable":"Disable (4)","coreRemoveHeading":"Permanent Core Component Removal","coreRemoveSub":"Writes reinstall-block policies and saves entries for selective restore.","btnRemoveIE":"Remove Legacy IE","btnRemoveEdge":"Remove Microsoft Edge","btnRemoveOneDrive":"Remove OneDrive","btnRemoveFirewall":"Remove Windows Firewall","btnUninstallApp":"Uninstall Selected App","btnSelectiveRestore":"Restore Selected Items","btnUninstallBloat":"Remove Strongly Recommended","btnRestoreAllApps":"Restore All Removed","recSafe":"Safe to Disable","recCaution":"Review Carefully","recKeepService":"Keep Enabled","recStrongUninstall":"Strongly Recommend","recOptionalUninstall":"Optional Removal","recKeepApp":"Keep Installed","inspectorTitle":"Analysis & Recommendation","inspectorEmpty":"Select any service or app from the list to inspect details.","inspectorPurpose":"Purpose","inspectorAdvice":"Recommendation","inspectorImpact":"System Impact","inspectorResource":"Background Memory","inspectorBinary":"Registry Image Path","inspectorDefaultStart":"Factory Default Start","inspectorPackage":"Full Package Name","inspectorBlockKey":"Block Registry Key","inspectorUninstallCmd":"Removal Command","inspectorRestoreCmd":"Restore Command","modalCoreTitle":"Sửa đổi dịch vụ cốt lõi?","modalCoreSubtitle":"Cảnh báo: Có thể gây hỏng máy tính","btnYes":"Có","btnNo":"Không","modalRestoreTitle":"Selective Restore Components & Apps","modalRestoreDesc":"Loaded from ServiceStudio_Uninstalled.json. Only checked items are restored.","modalRestoreEmpty":"No removed components or apps recorded.","btnSelectAll":"Select All","btnDeselectAll":"Clear All","btnConfirmRestoreSelected":"Restore Checked Items","btnCancel":"Hủy","modalRebootTitle":"Restart Computer Now?","modalRebootDesc":"The desktop .bat executes shutdown /r /t 0.","modalRebootConfirm":"Simulate Restart","modalRebootRequiredMessage":"Hiện tại bạn đã sửa đổi một số dịch vụ. Một số dịch vụ cần khởi động lại máy tính để có hiệu lực. Khởi động lại máy tính ngay bây giờ?","modalBatTitle":"ServiceStudio_Universal.bat Full Script","modalBatSubtitle":"Single UTF-8 CRLF batch file with embedded PowerShell WPF UI.","btnCopyScript":"Copy Full Script","btnDownloadBat":"Download .bat","btnClose":"Close","emptySearchTitle":"No matching items","emptySearchDesc":"Adjust your search keyword or switch filters.","btnClearSearch":"Clear Search","kindCoreComponent":"Core Component","kindUwpApp":"UWP App","toastServiceUpdated":"Updated service: {name}","toastCoreRestored":"Core services restored to factory defaults.","toastSettingsRestored":"Track A complete: service settings restored.","toastRegExported":"Exported registry backup (.reg).","toastRegImported":"Restored settings from backup.","toastAppUninstalled":"Removed: {name}","toastCoreRemoved":"Permanently removed: {name}","toastBloatRemoved":"Removed {count} apps.","toastSelectedRestored":"Track B complete: restored {count} items.","toastAllAppsRestored":"Track B complete: restored all {count} items.","toastRescanned":"Inventory rescanned.","toastCopied":"Script copied to clipboard.","toastBatDownloaded":"Downloaded ServiceStudio_Universal.bat.","toastRebootSimulated":"Restart simulated.","toastSelectItemFirst":"Select an item first."},"th-TH":{"appTitle":"ServiceStudio","appSubtitle":"Windows 7 / 10 / 11 Full-Privilege Workbench","navAll":"บริการทั้งหมด","navNormal":"บริการทั่วไป","navRunning":"กำลังทำงาน","navDisabled":"ปิดใช้งาน","navCore":"บริการหลัก","navDriver":"ไดรเวอร์เคอร์เนล","navApps":"ถอนการติดตั้งแอป","sectionProtection":"Protection & Restore","btnExportReg":"Export Backup (.reg)","btnImportReg":"Restore Backup (.reg)","btnRestoreSettings":"Restore All Settings","btnRestoreCore":"Restore Core Services","btnReboot":"Restart Computer","btnExportBat":"ส่งออก .bat","searchServicesPlaceholder":"Search service ID, display name, or keyword...","searchAppsPlaceholder":"Search package name, app title, or publisher...","btnRescan":"Rescan","btnCheckUpdate":"ตรวจสอบอัปเดต","updateDialogTitle":"ตรวจสอบอัปเดต","updateChecking":"กำลังตรวจสอบอัปเดต...","updateDownloading":"กำลังดาวน์โหลด...","updateUpToDate":"ยังไม่มีเวอร์ชันใหม่ในขณะนี้ กรุณาตรวจสอบอีกครั้งในภายหลัง","updateUrlNotConfigured":"Remote update URL ($script:RemoteBatUrl) is not configured yet.","updateFailed":"Update check failed: {error}","updateInvalidFile":"Downloaded file is not a valid ServiceStudio .bat script. Update canceled.","updateApplying":"กำลังแทนที่ไฟล์...","updateDoneTitle":"ตรวจสอบอัปเดตเสร็จสมบูรณ์","btnOk":"ตกลง","languageLabel":"Language","colServiceCode":"Service ID","colDisplayName":"Display Name","colServiceType":"Type","colRunState":"State","colStartType":"Startup","colPackageName":"Package Name","colLocalName":"App Name","colPublisher":"Publisher","colRecommend":"Recommendation","stateRunning":"Running","stateStopped":"Stopped","stateRemoved":"Removed","stateInstalled":"Installed","start0":"Boot (0)","start1":"System (1)","start2":"Auto (2)","start3":"Manual (3)","start4":"Disabled (4)","catNormal":"Standard","catCore":"Core","catDriver":"Driver","catProtected":"Protected","btnStart":"Start","btnStop":"Stop","btnKill":"Force Kill PID","btnSetBoot":"Set Boot (0)","btnSetSystem":"Set System (1)","btnSetAuto":"Set Auto (2)","btnSetManual":"Set Manual (3)","btnSetDisable":"Disable (4)","coreRemoveHeading":"Permanent Core Component Removal","coreRemoveSub":"Writes reinstall-block policies and saves entries for selective restore.","btnRemoveIE":"Remove Legacy IE","btnRemoveEdge":"Remove Microsoft Edge","btnRemoveOneDrive":"Remove OneDrive","btnRemoveFirewall":"Remove Windows Firewall","btnUninstallApp":"Uninstall Selected App","btnSelectiveRestore":"Restore Selected Items","btnUninstallBloat":"Remove Strongly Recommended","btnRestoreAllApps":"Restore All Removed","recSafe":"Safe to Disable","recCaution":"Review Carefully","recKeepService":"Keep Enabled","recStrongUninstall":"Strongly Recommend","recOptionalUninstall":"Optional Removal","recKeepApp":"Keep Installed","inspectorTitle":"Analysis & Recommendation","inspectorEmpty":"Select any service or app from the list to inspect details.","inspectorPurpose":"Purpose","inspectorAdvice":"Recommendation","inspectorImpact":"System Impact","inspectorResource":"Background Memory","inspectorBinary":"Registry Image Path","inspectorDefaultStart":"Factory Default Start","inspectorPackage":"Full Package Name","inspectorBlockKey":"Block Registry Key","inspectorUninstallCmd":"Removal Command","inspectorRestoreCmd":"Restore Command","modalCoreTitle":"แก้ไขบริการหลักหรือไม่?","modalCoreSubtitle":"คำเตือน: อาจทำให้คอมพิวเตอร์เสียหายได้","btnYes":"ใช่","btnNo":"ไม่","modalRestoreTitle":"Selective Restore Components & Apps","modalRestoreDesc":"Loaded from ServiceStudio_Uninstalled.json. Only checked items are restored.","modalRestoreEmpty":"No removed components or apps recorded.","btnSelectAll":"Select All","btnDeselectAll":"Clear All","btnConfirmRestoreSelected":"Restore Checked Items","btnCancel":"ยกเลิก","modalRebootTitle":"Restart Computer Now?","modalRebootDesc":"The desktop .bat executes shutdown /r /t 0.","modalRebootConfirm":"Simulate Restart","modalRebootRequiredMessage":"ขณะนี้คุณได้แก้ไขบางบริการแล้ว บางบริการจำเป็นต้องรีสตาร์ทคอมพิวเตอร์จึงจะมีผล ต้องการรีสตาร์ทคอมพิวเตอร์ทันทีหรือไม่?","modalBatTitle":"ServiceStudio_Universal.bat Full Script","modalBatSubtitle":"Single UTF-8 CRLF batch file with embedded PowerShell WPF UI.","btnCopyScript":"Copy Full Script","btnDownloadBat":"Download .bat","btnClose":"Close","emptySearchTitle":"No matching items","emptySearchDesc":"Adjust your search keyword or switch filters.","btnClearSearch":"Clear Search","kindCoreComponent":"Core Component","kindUwpApp":"UWP App","toastServiceUpdated":"Updated service: {name}","toastCoreRestored":"Core services restored to factory defaults.","toastSettingsRestored":"Track A complete: service settings restored.","toastRegExported":"Exported registry backup (.reg).","toastRegImported":"Restored settings from backup.","toastAppUninstalled":"Removed: {name}","toastCoreRemoved":"Permanently removed: {name}","toastBloatRemoved":"Removed {count} apps.","toastSelectedRestored":"Track B complete: restored {count} items.","toastAllAppsRestored":"Track B complete: restored all {count} items.","toastRescanned":"Inventory rescanned.","toastCopied":"Script copied to clipboard.","toastBatDownloaded":"Downloaded ServiceStudio_Universal.bat.","toastRebootSimulated":"Restart simulated.","toastSelectItemFirst":"Select an item first."},"id-ID":{"appTitle":"ServiceStudio","appSubtitle":"Windows 7 / 10 / 11 Full-Privilege Workbench","navAll":"Semua Layanan","navNormal":"Layanan Standar","navRunning":"Sedang Berjalan","navDisabled":"Dinonaktifkan","navCore":"Layanan Inti","navDriver":"Driver Kernel","navApps":"Hapus Aplikasi Bawaan","sectionProtection":"Protection & Restore","btnExportReg":"Export Backup (.reg)","btnImportReg":"Restore Backup (.reg)","btnRestoreSettings":"Restore All Settings","btnRestoreCore":"Restore Core Services","btnReboot":"Restart Computer","btnExportBat":"Ekspor .bat","searchServicesPlaceholder":"Search service ID, display name, or keyword...","searchAppsPlaceholder":"Search package name, app title, or publisher...","btnRescan":"Rescan","btnCheckUpdate":"Cek Pembaruan","updateDialogTitle":"Cek Pembaruan","updateChecking":"Memeriksa pembaruan...","updateDownloading":"Mengunduh...","updateUpToDate":"Belum ada versi baru saat ini. Silakan periksa lagi nanti.","updateUrlNotConfigured":"Remote update URL ($script:RemoteBatUrl) is not configured yet.","updateFailed":"Update check failed: {error}","updateInvalidFile":"Downloaded file is not a valid ServiceStudio .bat script. Update canceled.","updateApplying":"Mengganti file...","updateDoneTitle":"Pemeriksaan pembaruan selesai","btnOk":"OK","languageLabel":"Language","colServiceCode":"Service ID","colDisplayName":"Display Name","colServiceType":"Type","colRunState":"State","colStartType":"Startup","colPackageName":"Package Name","colLocalName":"App Name","colPublisher":"Publisher","colRecommend":"Recommendation","stateRunning":"Running","stateStopped":"Stopped","stateRemoved":"Removed","stateInstalled":"Installed","start0":"Boot (0)","start1":"System (1)","start2":"Auto (2)","start3":"Manual (3)","start4":"Disabled (4)","catNormal":"Standard","catCore":"Core","catDriver":"Driver","catProtected":"Protected","btnStart":"Mulai","btnStop":"Hentikan","btnKill":"Paksa Tutup","btnSetBoot":"Set Boot (0)","btnSetSystem":"Set System (1)","btnSetAuto":"Set Auto (2)","btnSetManual":"Set Manual (3)","btnSetDisable":"Disable (4)","coreRemoveHeading":"Permanent Core Component Removal","coreRemoveSub":"Writes reinstall-block policies and saves entries for selective restore.","btnRemoveIE":"Remove Legacy IE","btnRemoveEdge":"Remove Microsoft Edge","btnRemoveOneDrive":"Remove OneDrive","btnRemoveFirewall":"Remove Windows Firewall","btnUninstallApp":"Uninstall Selected App","btnSelectiveRestore":"Restore Selected Items","btnUninstallBloat":"Remove Strongly Recommended","btnRestoreAllApps":"Restore All Removed","recSafe":"Safe to Disable","recCaution":"Review Carefully","recKeepService":"Keep Enabled","recStrongUninstall":"Strongly Recommend","recOptionalUninstall":"Optional Removal","recKeepApp":"Keep Installed","inspectorTitle":"Analysis & Recommendation","inspectorEmpty":"Select any service or app from the list to inspect details.","inspectorPurpose":"Purpose","inspectorAdvice":"Recommendation","inspectorImpact":"System Impact","inspectorResource":"Background Memory","inspectorBinary":"Registry Image Path","inspectorDefaultStart":"Factory Default Start","inspectorPackage":"Full Package Name","inspectorBlockKey":"Block Registry Key","inspectorUninstallCmd":"Removal Command","inspectorRestoreCmd":"Restore Command","modalCoreTitle":"Ubah Layanan Inti?","modalCoreSubtitle":"Peringatan: Dapat merusak komputer Anda","btnYes":"Ya","btnNo":"Tidak","modalRestoreTitle":"Selective Restore Components & Apps","modalRestoreDesc":"Loaded from ServiceStudio_Uninstalled.json. Only checked items are restored.","modalRestoreEmpty":"No removed components or apps recorded.","btnSelectAll":"Select All","btnDeselectAll":"Clear All","btnConfirmRestoreSelected":"Restore Checked Items","btnCancel":"Batal","modalRebootTitle":"Restart Computer Now?","modalRebootDesc":"The desktop .bat executes shutdown /r /t 0.","modalRebootConfirm":"Simulate Restart","modalRebootRequiredMessage":"Saat ini Anda telah mengubah beberapa layanan. Beberapa layanan memerlukan mulai ulang komputer agar berlaku. Mulai ulang komputer sekarang?","modalBatTitle":"ServiceStudio_Universal.bat Full Script","modalBatSubtitle":"Single UTF-8 CRLF batch file with embedded PowerShell WPF UI.","btnCopyScript":"Copy Full Script","btnDownloadBat":"Download .bat","btnClose":"Close","emptySearchTitle":"No matching items","emptySearchDesc":"Adjust your search keyword or switch filters.","btnClearSearch":"Clear Search","kindCoreComponent":"Core Component","kindUwpApp":"UWP App","toastServiceUpdated":"Updated service: {name}","toastCoreRestored":"Core services restored to factory defaults.","toastSettingsRestored":"Track A complete: service settings restored.","toastRegExported":"Exported registry backup (.reg).","toastRegImported":"Restored settings from backup.","toastAppUninstalled":"Removed: {name}","toastCoreRemoved":"Permanently removed: {name}","toastBloatRemoved":"Removed {count} apps.","toastSelectedRestored":"Track B complete: restored {count} items.","toastAllAppsRestored":"Track B complete: restored all {count} items.","toastRescanned":"Inventory rescanned.","toastCopied":"Script copied to clipboard.","toastBatDownloaded":"Downloaded ServiceStudio_Universal.bat.","toastRebootSimulated":"Restart simulated.","toastSelectItemFirst":"Select an item first."}},"patches":{"it-IT":{"navAll":"Tutti i servizi","navNormal":"Servizi standard","navRunning":"In esecuzione","navDisabled":"Disabilitati","navCore":"Servizi di sistema","navDriver":"Driver kernel","navApps":"Disinstalla app","sectionProtection":"Protezione e ripristino","btnExportReg":"Esporta backup (.reg)","btnImportReg":"Ripristina backup (.reg)","btnRestoreSettings":"Ripristina impostazioni","btnRestoreCore":"Ripristina servizi core","btnReboot":"Riavvia PC","btnRescan":"Scansiona","btnStart":"Avvia","btnStop":"Arresta","btnKill":"Termina processo","btnSetAuto":"Automatico","btnSetManual":"Manuale","btnSetDisable":"Disabilita","stateRunning":"In esecuzione","stateStopped":"Arrestato","btnUninstallApp":"Disinstalla app","btnSelectiveRestore":"Ripristina selezionati","btnRestoreAllApps":"Ripristina tutto","modalCoreTitle":"Modificare il servizio principale?","modalCoreSubtitle":"Attenzione: potrebbe danneggiare il computer","modalRebootRequiredMessage":"Attualmente hai modificato alcuni servizi. Alcuni servizi richiedono il riavvio del computer per avere effetto. Riavviare il computer ora?","btnYes":"Sì","btnNo":"No","btnCancel":"Annulla"},"nl-NL":{"navAll":"Alle services","navNormal":"Standaardservices","navRunning":"Actief","navDisabled":"Uitgeschakeld","navCore":"Kernservices","navDriver":"Kernelstuurprogramma’s","navApps":"Apps verwijderen","sectionProtection":"Beveiliging en herstel","btnExportReg":"Back-up exporteren (.reg)","btnImportReg":"Back-up herstellen (.reg)","btnRestoreSettings":"Instellingen herstellen","btnRestoreCore":"Kernservices herstellen","btnReboot":"PC herstarten","btnRescan":"Opnieuw scannen","btnStart":"Starten","btnStop":"Stoppen","btnKill":"Proces beëindigen","btnSetAuto":"Automatisch","btnSetManual":"Handmatig","btnSetDisable":"Uitschakelen","stateRunning":"Actief","stateStopped":"Gestopt","btnUninstallApp":"App verwijderen","btnSelectiveRestore":"Selectie herstellen","btnRestoreAllApps":"Alles herstellen","modalCoreTitle":"Kernservice wijzigen?","modalCoreSubtitle":"Waarschuwing: kan schade aan de computer veroorzaken","modalRebootRequiredMessage":"U heeft momenteel enkele services gewijzigd. Sommige services vereisen een herstart van de computer om van kracht te worden. De computer nu opnieuw opstarten?","btnYes":"Ja","btnNo":"Nee","btnCancel":"Annuleren"},"pl-PL":{"navAll":"Wszystkie usługi","navNormal":"Standardowe usługi","navRunning":"Uruchomione","navDisabled":"Wyłączone","navCore":"Usługi systemowe","navDriver":"Sterowniki jądra","navApps":"Odinstaluj aplikacje","sectionProtection":"Ochrona i przywracanie","btnExportReg":"Eksportuj kopię (.reg)","btnImportReg":"Przywróć kopię (.reg)","btnRestoreSettings":"Przywróć ustawienia","btnRestoreCore":"Przywróć usługi rdzenia","btnReboot":"Uruchom ponownie","btnRescan":"Skanuj ponownie","btnStart":"Uruchom","btnStop":"Zatrzymaj","btnKill":"Zakończ proces","btnSetAuto":"Automatycznie","btnSetManual":"Ręcznie","btnSetDisable":"Wyłącz","stateRunning":"Uruchomiona","stateStopped":"Zatrzymana","btnUninstallApp":"Odinstaluj","btnSelectiveRestore":"Przywróć wybrane","btnRestoreAllApps":"Przywróć wszystko","modalCoreTitle":"Zmienić usługę systemową?","modalCoreSubtitle":"Uwaga: może to uszkodzić komputer","modalRebootRequiredMessage":"Obecnie zmodyfikowano niektóre usługi. Niektóre usługi wymagają ponownego uruchomienia komputera, aby zaczęły działać. Czy uruchomić komputer ponownie teraz?","btnYes":"Tak","btnNo":"Nie","btnCancel":"Anuluj"},"uk-UA":{"navAll":"Усі служби","navNormal":"Звичайні служби","navRunning":"Виконуються","navDisabled":"Вимкнені","navCore":"Основні служби","navDriver":"Драйвери ядра","navApps":"Видалення програм","sectionProtection":"Захист і відновлення","btnExportReg":"Експорт (.reg)","btnImportReg":"Імпорт (.reg)","btnRestoreSettings":"Відновити налаштування","btnRestoreCore":"Відновити ядро","btnReboot":"Перезавантажити ПК","btnRescan":"Сканувати знову","btnStart":"Запустити","btnStop":"Зупинити","btnKill":"Завершити процес","btnSetAuto":"Автоматично","btnSetManual":"Вручну","btnSetDisable":"Вимкнути","stateRunning":"Працює","stateStopped":"Зупинено","btnUninstallApp":"Видалити програму","btnSelectiveRestore":"Відновити вибране","btnRestoreAllApps":"Відновити все","modalCoreTitle":"Змінити системну службу?","modalCoreSubtitle":"Увага: це може пошкодити комп’ютер","modalRebootRequiredMessage":"Наразі ви змінили деякі служби. Деякі служби потребують перезавантаження комп’ютера, щоб набути чинності. Перезавантажити комп’ютер зараз?","btnYes":"Так","btnNo":"Ні","btnCancel":"Скасувати"},"tr-TR":{"navAll":"Tüm hizmetler","navNormal":"Standart hizmetler","navRunning":"Çalışanlar","navDisabled":"Devre dışı","navCore":"Çekirdek hizmetler","navDriver":"Çekirdek sürücüleri","navApps":"Uygulama kaldır","sectionProtection":"Koruma ve geri yükleme","btnExportReg":"Yedeği dışa aktar (.reg)","btnImportReg":"Yedeği geri yükle (.reg)","btnRestoreSettings":"Ayarları geri yükle","btnRestoreCore":"Çekirdeği geri yükle","btnReboot":"Bilgisayarı yeniden başlat","btnRescan":"Yeniden tara","btnStart":"Başlat","btnStop":"Durdur","btnKill":"İşlemi sonlandır","btnSetAuto":"Otomatik","btnSetManual":"El ile","btnSetDisable":"Devre dışı","stateRunning":"Çalışıyor","stateStopped":"Durduruldu","btnUninstallApp":"Uygulamayı kaldır","btnSelectiveRestore":"Seçilenleri geri yükle","btnRestoreAllApps":"Tümünü geri yükle","modalCoreTitle":"Çekirdek hizmet değiştirilsin mi?","modalCoreSubtitle":"Uyarı: Bilgisayarınıza zarar verebilir","modalRebootRequiredMessage":"Şu anda bazı hizmetleri değiştirdiniz. Bazı hizmetlerin geçerli olması için bilgisayarın yeniden başlatılması gerekir. Bilgisayar şimdi yeniden başlatılsın mı?","btnYes":"Evet","btnNo":"Hayır","btnCancel":"İptal"},"el-GR":{"navAll":"Όλες οι υπηρεσίες","navNormal":"Τυπικές υπηρεσίες","navRunning":"Σε εκτέλεση","navDisabled":"Απενεργοποιημένες","navCore":"Βασικές υπηρεσίες","navDriver":"Προγράμματα οδήγησης","navApps":"Κατάργηση εφαρμογών","sectionProtection":"Προστασία & επαναφορά","btnReboot":"Επανεκκίνηση Υ/Η","btnRescan":"Επανασάρωση","btnStart":"Έναρξη","btnStop":"Διακοπή","btnKill":"Τερματισμός","stateRunning":"Εκτελείται","stateStopped":"Σταματημένη","modalCoreTitle":"Τροποποίηση βασικής υπηρεσίας;","modalCoreSubtitle":"Προσοχή: μπορεί να προκαλέσει βλάβη","modalRebootRequiredMessage":"Αυτή τη στιγμή έχετε τροποποιήσει ορισμένες υπηρεσίες. Ορισμένες υπηρεσίες απαιτούν επανεκκίνηση του υπολογιστή για να τεθούν σε ισχύ. Επανεκκίνηση τώρα;","btnYes":"Ναι","btnNo":"Όχι","btnCancel":"Ακύρωση"},"he-IL":{"navAll":"כל השירותים","navNormal":"שירותים רגילים","navRunning":"פועלים כעת","navDisabled":"מושבתים","navCore":"שירותי ליבה","navDriver":"מנהלי התקן","navApps":"הסרת אפליקציות","sectionProtection":"הגנה ושחזור","btnExportReg":"ייצוא גיבוי (.reg)","btnImportReg":"שחזור גיבוי (.reg)","btnRestoreSettings":"שחזור הגדרות","btnRestoreCore":"שחזור ליבה","btnReboot":"הפעלה מחדש","btnRescan":"סריקה מחדש","btnStart":"הפעל","btnStop":"עצור","btnKill":"סיים תהליך","btnSetAuto":"אוטומטי","btnSetManual":"ידני","btnSetDisable":"השבת","stateRunning":"פועל","stateStopped":"מופסק","btnUninstallApp":"הסר אפליקציה","btnSelectiveRestore":"שחזר נבחרים","btnRestoreAllApps":"שחזר הכל","modalCoreTitle":"לשנות שירות ליבה?","modalCoreSubtitle":"אזהרה: עלול לגרום נזק למחשב","modalRebootRequiredMessage":"שינית כעת כמה שירותים. חלק מהשירותים דורשים הפעלה מחדש של המחשב כדי שייכנסו לתוקף. להפעיל מחדש את המחשב כעת?","btnYes":"כן","btnNo":"לא","btnCancel":"ביטול"},"fa-IR":{"navAll":"همه سرویس‌ها","navNormal":"سرویس‌های عادی","navRunning":"در حال اجرا","navDisabled":"غیرفعال‌شده","navCore":"سرویس‌های هسته","navDriver":"درایورهای هسته","navApps":"حذف برنامه‌ها","sectionProtection":"محافظت و بازیابی","btnExportReg":"پشتیبان‌گیری (.reg)","btnImportReg":"بازیابی پشتیبان (.reg)","btnRestoreSettings":"بازیابی تنظیمات","btnRestoreCore":"بازیابی هسته","btnReboot":"راه‌اندازی مجدد","btnRescan":"اسکن مجدد","btnStart":"شروع","btnStop":"توقف","btnKill":"پایان پردازش","btnSetAuto":"خودکار","btnSetManual":"دستی","btnSetDisable":"غیرفعال","stateRunning":"در حال اجرا","stateStopped":"متوقف","btnUninstallApp":"حذف برنامه","btnSelectiveRestore":"بازیابی انتخابی","btnRestoreAllApps":"بازیابی همه","modalCoreTitle":"سرویس هسته تغییر کند؟","modalCoreSubtitle":"هشدار: ممکن است به رایانه آسیب برساند","modalRebootRequiredMessage":"شما در حال حاضر برخی از سرویس‌ها را تغییر داده‌اید. برخی از سرویس‌ها برای اعمال شدن نیاز به راه‌اندازی مجدد رایانه دارند. آیا اکنون رایانه مجدداً راه‌اندازی شود؟","btnYes":"بله","btnNo":"خیر","btnCancel":"لغو"},"ur-PK":{"navAll":"تمام سروسز","navNormal":"عام سروسز","navRunning":"جاری سروسز","navDisabled":"غیر فعال","navCore":"بنیادی سروسز","navDriver":"کرنل ڈرائیورز","navApps":"ایپس ہٹائیں","sectionProtection":"تحفظ اور بحالی","btnReboot":"کمپیوٹر ری اسٹارٹ","btnRescan":"دوبارہ اسکین","btnStart":"شروع کریں","btnStop":"روکیں","btnKill":"ختم کریں","stateRunning":"جاری","stateStopped":"بند","modalCoreTitle":"بنیادی سروس تبدیل کریں؟","modalCoreSubtitle":"انتباہ: کمپیوٹر کو نقصان پہنچ سکتا ہے","modalRebootRequiredMessage":"آپ نے اس وقت کچھ سروسز میں تبدیلی کی ہے۔ کچھ سروسز کے لاگو ہونے کے لیے کمپیوٹر کو ری اسٹارٹ کرنا ضروری ہے۔ کیا ابھی کمپیوٹر ری اسٹارٹ کریں؟","btnYes":"ہاں","btnNo":"نہیں","btnCancel":"منسوخ"},"bn-BD":{"navAll":"সব সার্ভিস","navNormal":"সাধারণ সার্ভিস","navRunning":"চলমান","navDisabled":"নিষ্ক্রিয়","navCore":"কোর সার্ভিস","navDriver":"কার্নেল ড্রাইভার","navApps":"অ্যাপ আনইনস্টল","sectionProtection":"সুরক্ষা ও পুনরুদ্ধার","btnReboot":"পিসি রিস্টার্ট","btnRescan":"পুনরায় স্ক্যান","btnStart":"চালু করুন","btnStop":"বন্ধ করুন","btnKill":"প্রসেস বন্ধ","stateRunning":"চলমান","stateStopped":"বন্ধ","modalCoreTitle":"কোর সার্ভিস পরিবর্তন করবেন?","modalCoreSubtitle":"সতর্কতা: কম্পিউটারের ক্ষতি হতে পারে","modalRebootRequiredMessage":"আপনি বর্তমানে কিছু সার্ভিস পরিবর্তন করেছেন। কিছু সার্ভিস কার্যকর হতে কম্পিউটার রিস্টার্ট করা প্রয়োজন। এখনই কি কম্পিউটার রিস্টার্ট করবেন?","btnYes":"হ্যাঁ","btnNo":"না","btnCancel":"বাতিল"},"ms-MY":{"navAll":"Semua perkhidmatan","navNormal":"Perkhidmatan biasa","navRunning":"Sedang berjalan","navDisabled":"Dinyahaktifkan","navCore":"Perkhidmatan teras","navDriver":"Pemacu kernel","navApps":"Nyahpasang aplikasi","sectionProtection":"Perlindungan & pemulihan","btnReboot":"Mula semula PC","btnRescan":"Imbas semula","btnStart":"Mula","btnStop":"Henti","btnKill":"Tamatkan proses","stateRunning":"Berjalan","stateStopped":"Berhenti","modalCoreTitle":"Ubah perkhidmatan teras?","modalCoreSubtitle":"Amaran: boleh merosakkan komputer anda","modalRebootRequiredMessage":"Anda telah mengubah beberapa perkhidmatan buat masa ini. Sesetengah perkhidmatan memerlukan komputer dimulakan semula untuk berkuat kuasa. Mulakan semula komputer sekarang?","btnYes":"Ya","btnNo":"Tidak","btnCancel":"Batal"},"fil-PH":{"navAll":"Lahat ng serbisyo","navNormal":"Karaniwang serbisyo","navRunning":"Tumatakbo","navDisabled":"Naka-disable","navCore":"Pangunahing serbisyo","navDriver":"Mga driver ng kernel","navApps":"Mag-uninstall ng app","sectionProtection":"Proteksyon at restore","btnReboot":"I-restart ang PC","btnRescan":"I-scan muli","btnStart":"Simulan","btnStop":"Ihinto","btnKill":"Tapusin ang proseso","stateRunning":"Tumatakbo","stateStopped":"Nakihinto","modalCoreTitle":"Baguhin ang core service?","modalCoreSubtitle":"Babala: maaaring makasira ng computer","modalRebootRequiredMessage":"Kasalukuyan mong binago ang ilang serbisyo. Ang ilang serbisyo ay nangangailangan ng pag-restart ng computer upang magkabisa. I-restart na ba ang computer ngayon?","btnYes":"Oo","btnNo":"Hindi","btnCancel":"Kanselahin"},"sv-SE":{"navAll":"Alla tjänster","navNormal":"Standardtjänster","navRunning":"Körs","navDisabled":"Inaktiverade","navCore":"Kärntjänster","navDriver":"Kärndrivrutiner","navApps":"Avinstallera appar","sectionProtection":"Skydd & återställning","btnReboot":"Starta om datorn","btnRescan":"Skanna igen","btnStart":"Starta","btnStop":"Stoppa","btnKill":"Avsluta process","stateRunning":"Körs","stateStopped":"Stoppad","modalCoreTitle":"Ändra kärntjänst?","modalCoreSubtitle":"Varning: kan skada datorn","modalRebootRequiredMessage":"Du har för närvarande ändrat vissa tjänster. Vissa tjänster kräver att datorn startas om för att börja gälla. Starta om datorn nu?","btnYes":"Ja","btnNo":"Nej","btnCancel":"Avbryt"},"nb-NO":{"navAll":"Alle tjenester","navNormal":"Standardtjenester","navRunning":"Kjører","navDisabled":"Deaktivert","navCore":"Kjernetjenester","navDriver":"Kjernedrivere","navApps":"Avinstaller apper","sectionProtection":"Beskyttelse og gjenoppretting","btnReboot":"Start PC på nytt","btnRescan":"Skann på nytt","btnStart":"Start","btnStop":"Stopp","btnKill":"Avslutt prosess","stateRunning":"Kjører","stateStopped":"Stoppet","modalCoreTitle":"Endre kjernetjeneste?","modalCoreSubtitle":"Advarsel: kan skade datamaskinen","modalRebootRequiredMessage":"Du har for øyeblikket endret noen tjenester. Noen tjenester krever omstart av datamaskinen for å tre i kraft. Starte datamaskinen på nytt nå?","btnYes":"Ja","btnNo":"Nei","btnCancel":"Avbryt"},"da-DK":{"navAll":"Alle tjenester","navNormal":"Standardtjenester","navRunning":"Kører","navDisabled":"Deaktiveret","navCore":"Kernetjenester","navDriver":"Kernedrivere","navApps":"Afinstaller apps","sectionProtection":"Beskyttelse & gendannelse","btnReboot":"Genstart PC","btnRescan":"Scan igen","btnStart":"Start","btnStop":"Stop","btnKill":"Afslut proces","stateRunning":"Kører","stateStopped":"Stoppet","modalCoreTitle":"Ændre kernetjeneste?","modalCoreSubtitle":"Advarsel: kan skade computeren","modalRebootRequiredMessage":"Du har i øjeblikket ændret nogle tjenester. Nogle tjenester kræver genstart af computeren for at træde i kraft. Genstart computeren nu?","btnYes":"Ja","btnNo":"Nej","btnCancel":"Annuller"},"fi-FI":{"navAll":"Kaikki palvelut","navNormal":"Peruspalvelut","navRunning":"Käynnissä","navDisabled":"Poistettu käytöstä","navCore":"Ydinpalvelut","navDriver":"Ydinajurit","navApps":"Poista sovelluksia","sectionProtection":"Suojaus ja palautus","btnReboot":"Käynnistä uudelleen","btnRescan":"Skannaa uudelleen","btnStart":"Käynnistä","btnStop":"Pysäytä","btnKill":"Lopeta prosessi","stateRunning":"Käynnissä","stateStopped":"Pysäytetty","modalCoreTitle":"Muokataanko ydinpalvelua?","modalCoreSubtitle":"Varoitus: voi vahingoittaa tietokonetta","modalRebootRequiredMessage":"Olet tällä hetkellä muokannut joitakin palveluita. Jotkin palvelut vaativat tietokoneen uudelleenkäynnistyksen tullakseen voimaan. Käynnistetäänkö tietokone uudelleen nyt?","btnYes":"Kyllä","btnNo":"Ei","btnCancel":"Peruuta"},"cs-CZ":{"navAll":"Všechny služby","navNormal":"Běžné služby","navRunning":"Spuštěné","navDisabled":"Zakázané","navCore":"Jádrové služby","navDriver":"Ovladače jádra","navApps":"Odinstalovat aplikace","sectionProtection":"Ochrana a obnova","btnReboot":"Restartovat PC","btnRescan":"Znovu prohledat","btnStart":"Spustit","btnStop":"Zastavit","btnKill":"Ukončit proces","stateRunning":"Spuštěno","stateStopped":"Zastaveno","modalCoreTitle":"Upravit jádrovou službu?","modalCoreSubtitle":"Varování: může poškodit počítač","modalRebootRequiredMessage":"Aktuálně jste upravili některé služby. Některé služby vyžadují restartování počítače, aby se projevily. Restartovat počítač nyní?","btnYes":"Ano","btnNo":"Ne","btnCancel":"Zrušit"},"sk-SK":{"navAll":"Všetky služby","navNormal":"Bežné služby","navRunning":"Spustené","navDisabled":"Zakázané","navCore":"Jadrové služby","navDriver":"Ovládače jadra","navApps":"Odinštalovať aplikácie","sectionProtection":"Ochrana a obnova","btnReboot":"Reštartovať PC","btnRescan":"Znova skenovať","btnStart":"Spustiť","btnStop":"Zastaviť","btnKill":"Ukončiť proces","stateRunning":"Beží","stateStopped":"Zastavené","modalCoreTitle":"Zmeniť jadrovú službu?","modalCoreSubtitle":"Upozornenie: môže poškodiť počítač","modalRebootRequiredMessage":"Momentálne ste upravili niektoré služby. Niektoré služby vyžadujú reštartovanie počítača, aby sa prejavili. Reštartovať počítač teraz?","btnYes":"Áno","btnNo":"Nie","btnCancel":"Zrušiť"},"hu-HU":{"navAll":"Minden szolgáltatás","navNormal":"Normál szolgáltatások","navRunning":"Futó","navDisabled":"Letiltva","navCore":"Rendszermag-szolgáltatások","navDriver":"Kernel-illesztők","navApps":"Alkalmazás eltávolítás","sectionProtection":"Védelem és visszaállítás","btnReboot":"Újraindítás","btnRescan":"Újraellenőrzés","btnStart":"Indítás","btnStop":"Leállítás","btnKill":"Folyamat kilövése","stateRunning":"Fut","stateStopped":"Leállítva","modalCoreTitle":"Módosítja az alapszolgáltatást?","modalCoreSubtitle":"Figyelem: károsíthatja a számítógépet","modalRebootRequiredMessage":"Jelenleg módosított néhány szolgáltatást. Egyes szolgáltatások érvénybe lépéséhez a számítógép újraindítása szükséges. Újraindítja most a számítógépet?","btnYes":"Igen","btnNo":"Nem","btnCancel":"Mégse"},"ro-RO":{"navAll":"Toate serviciile","navNormal":"Servicii normale","navRunning":"În execuție","navDisabled":"Dezactivate","navCore":"Servicii de bază","navDriver":"Drivere kernel","navApps":"Dezinstalare aplicații","sectionProtection":"Protecție și restaurare","btnReboot":"Repornește PC","btnRescan":"Rescanează","btnStart":"Pornește","btnStop":"Oprește","btnKill":"Termină procesul","stateRunning":"Rulează","stateStopped":"Oprit","modalCoreTitle":"Modifici serviciul de bază?","modalCoreSubtitle":"Atenție: poate deteriora calculatorul","modalRebootRequiredMessage":"În prezent ați modificat unele servicii. Unele servicii necesită repornirea computerului pentru a avea efect. Reporniți computerul acum?","btnYes":"Da","btnNo":"Nu","btnCancel":"Anulează"},"bg-BG":{"navAll":"Всички услуги","navNormal":"Стандартни услуги","navRunning":"Активни","navDisabled":"Деактивирани","navCore":"Основни услуги","navDriver":"Ядрени драйвери","navApps":"Премахване на приложения","sectionProtection":"Защита и възстановяване","btnReboot":"Рестартирай компютъра","btnRescan":"Сканирай отново","btnStart":"Старт","btnStop":"Стоп","btnKill":"Прекъсни процес","stateRunning":"Работи","stateStopped":"Спряна","modalCoreTitle":"Промяна на основна услуга?","modalCoreSubtitle":"Внимание: може да повреди компютъра","modalRebootRequiredMessage":"В момента сте променили някои услуги. Някои услуги изискват рестартиране на компютъра, за да влязат в сила. Да се рестартира ли компютърът сега?","btnYes":"Да","btnNo":"Не","btnCancel":"Отказ"},"hr-HR":{"navAll":"Sve usluge","navNormal":"Standardne usluge","navRunning":"Pokrenute","navDisabled":"Onemogućene","navCore":"Osnovne usluge","navDriver":"Upravljački programi","navApps":"Deinstaliraj aplikacije","btnReboot":"Ponovno pokreni PC","btnRescan":"Ponovno skeniraj","btnStart":"Pokreni","btnStop":"Zaustavi","modalRebootRequiredMessage":"Trenutno ste izmijenili neke usluge. Neke usluge zahtijevaju ponovno pokretanje računala da bi stupile na snagu. Ponovno pokrenuti računalo sada?","btnYes":"Da","btnNo":"Ne","btnCancel":"Odustani"},"sr-RS":{"navAll":"Све услуге","navNormal":"Стандардне услуге","navRunning":"Покренуте","navDisabled":"Онемогућене","navCore":"Основне услуге","navDriver":"Драјвери језгра","navApps":"Уклањање апликација","btnReboot":"Рестартуј рачунар","btnRescan":"Поново скенирај","btnStart":"Покрени","btnStop":"Заустави","modalRebootRequiredMessage":"Тренутно сте изменили неке услуге. Неке услуге захтевају поновно покретање рачунара да би ступиле на снагу. Да ли желите да поново покренете рачунар сада?","btnYes":"Да","btnNo":"Не","btnCancel":"Откажи"},"sl-SI":{"navAll":"Vse storitve","navNormal":"Standardne storitve","navRunning":"V teku","navDisabled":"Onemogočene","navCore":"Jedrne storitve","navDriver":"Gonilniki jedra","navApps":"Odstrani aplikacije","btnReboot":"Znova zaženi PC","btnRescan":"Znova preišči","btnStart":"Zaženi","btnStop":"Ustavi","modalRebootRequiredMessage":"Trenutno ste spremenili nekatere storitve. Nekatere storitve zahtevajo ponovni zagon računalnika, da začnejo veljati. Ali želite računalnik znova zagnati zdaj?","btnYes":"Da","btnNo":"Ne","btnCancel":"Prekliči"},"lt-LT":{"navAll":"Visos paslaugos","navNormal":"Standartinės paslaugos","navRunning":"Veikiančios","navDisabled":"Išjungtos","navCore":"Pagrindinės paslaugos","navDriver":"Branduolio tvarkyklės","navApps":"Pašalinti programas","btnReboot":"Perkrauti kompiuterį","btnRescan":"Nuskaityti iš naujo","btnStart":"Paleisti","btnStop":"Stabdyti","modalRebootRequiredMessage":"Šiuo metu pakeitėte kai kurias paslaugas. Kai kurioms paslaugoms reikia iš naujo paleisti kompiuterį, kad jos įsigaliotų. Paleisti kompiuterį iš naujo dabar?","btnYes":"Taip","btnNo":"Ne","btnCancel":"Atšaukti"},"lv-LV":{"navAll":"Visi pakalpojumi","navNormal":"Standarta pakalpojumi","navRunning":"Darbojas","navDisabled":"Atspējoti","navCore":"Kodola pakalpojumi","navDriver":"Kodola draiveri","navApps":"Atinstalēt lietotnes","btnReboot":"Pārstartēt datoru","btnRescan":"Skenēt vēlreiz","btnStart":"Sākt","btnStop":"Apturēt","modalRebootRequiredMessage":"Pašlaik esat mainījis dažus pakalpojumus. Dažiem pakalpojumiem ir nepieciešama datora pārstartēšana, lai tie stātos spēkā. Pārstartēt datoru tagad?","btnYes":"Jā","btnNo":"Nē","btnCancel":"Atcelt"},"et-EE":{"navAll":"Kõik teenused","navNormal":"Tavateenused","navRunning":"Töötab","navDisabled":"Keelatud","navCore":"Tuumteenused","navDriver":"Tuumadraiverid","navApps":"Desinstalli rakendused","btnReboot":"Taaskäivita arvuti","btnRescan":"Skanni uuesti","btnStart":"Käivita","btnStop":"Peata","modalRebootRequiredMessage":"Olete praegu mõnda teenust muutnud. Mõne teenuse jõustumiseks tuleb arvuti taaskäivitada. Kas taaskäivitada arvuti kohe?","btnYes":"Jah","btnNo":"Ei","btnCancel":"Tühista"},"is-IS":{"navAll":"Allar þjónustur","navRunning":"Í gangi","navDisabled":"Óvirkar","navCore":"Kjarnþjónustur","navApps":"Fjarlægja forrit","btnReboot":"Endurræsa tölvu","btnStart":"Ræsa","btnStop":"Stöðva","modalRebootRequiredMessage":"Þú hefur breytt sumum þjónustum. Sumar þjónustur þurfa að endurræsa tölvuna til að taka gildi. Endurræsa tölvuna núna?","btnYes":"Já","btnNo":"Nei","btnCancel":"Hætta við"},"ca-ES":{"navAll":"Tots els serveis","navRunning":"En execució","navDisabled":"Desactivats","navCore":"Serveis del nucli","navApps":"Desinstal·la aplicacions","btnReboot":"Reinicia l’ordinador","btnStart":"Inicia","btnStop":"Atura","modalRebootRequiredMessage":"Actualment has modificat alguns serveis. Alguns serveis requereixen reiniciar l’ordinador per tenir efecte. Vols reiniciar l’ordinador ara?","btnYes":"Sí","btnNo":"No","btnCancel":"Cancel·la"},"sw-KE":{"navAll":"Huduma zote","navNormal":"Huduma za kawaida","navRunning":"Zinazoendelea","navDisabled":"Zilizozimwa","navCore":"Huduma za msingi","navDriver":"Viendeshi vya kernel","navApps":"Ondoa programu","btnReboot":"Anzisha upya kompyuta","btnStart":"Anza","btnStop":"Simamisha","modalRebootRequiredMessage":"Kwa sasa umebadilisha baadhi ya huduma. Baadhi ya huduma zinahitaji kompyuta kuanzishwa upya ili zianze kufanya kazi. Anzisha upya kompyuta sasa?","btnYes":"Ndiyo","btnNo":"Hapana","btnCancel":"Ghairi"},"af-ZA":{"navAll":"Alle dienste","navRunning":"Aktief","navDisabled":"Gedeaktiveer","navCore":"Kerndienste","navApps":"Deïnstalleer programme","btnReboot":"Herbegin rekenaar","btnStart":"Begin","btnStop":"Stop","modalRebootRequiredMessage":"Jy het tans sommige dienste gewysig. Sommige dienste vereis ’n herbegin van die rekenaar om in werking te tree. Herbegin die rekenaar nou?","btnYes":"Ja","btnNo":"Nee","btnCancel":"Kanselleer"},"am-ET":{"navAll":"ሁሉም አገልግሎቶች","navRunning":"በመስራት ላይ","navDisabled":"የተዘጉ","navCore":"ዋና አገልግሎቶች","navApps":"መተግበሪያዎችን አስወግድ","btnReboot":"ኮምፒውተር ዳግም አስጀምር","btnStart":"ጀምር","btnStop":"አቁም","modalRebootRequiredMessage":"በአሁኑ ጊዜ አንዳንድ አገልግሎቶችን ቀይረዋል። አንዳንድ አገልግሎቶች እንዲተገበሩ ኮምፒውተሩን ዳግም ማስጀመር ያስፈልጋል። ኮምፒውተሩን አሁን ዳግም ማስጀመር ይፈልጋሉ?","btnYes":"አዎ","btnNo":"አይ","btnCancel":"ሰርዝ"},"kk-KZ":{"navAll":"Барлық қызметтер","navRunning":"Істеп тұрғандар","navDisabled":"Өшірілген","navCore":"Негізгі қызметтер","navApps":"Қолданбаларды жою","btnReboot":"Қайта іске қосу","btnStart":"Іске қосу","btnStop":"Тоқтату","modalRebootRequiredMessage":"Қазір кейбір қызметтерді өзгерттіңіз. Кейбір қызметтер күшіне енуі үшін компьютерді қайта іске қосу қажет. Компьютерді қазір қайта іске қосу керек пе?","btnYes":"Иә","btnNo":"Жоқ","btnCancel":"Болдырмау"},"uz-UZ":{"navAll":"Barcha xizmatlar","navRunning":"Ishlayotgan","navDisabled":"Oʻchirilgan","navCore":"Asosiy xizmatlar","navApps":"Ilovalarni oʻchirish","btnReboot":"Qayta ishga tushirish","btnStart":"Boshlash","btnStop":"Toʻxtatish","modalRebootRequiredMessage":"Hozirda siz baʼzi xizmatlarni oʻzgartirdingiz. Baʼzi xizmatlar kuchga kirishi uchun kompyuterni qayta ishga tushirish talab qilinadi. Kompyuterni hozir qayta ishga tushirasizmi?","btnYes":"Ha","btnNo":"Yoʻq","btnCancel":"Bekor qilish"},"ka-GE":{"navAll":"ყველა სერვისი","navRunning":"აქტიური","navDisabled":"გამორთული","navCore":"ბირთვის სერვისები","navApps":"აპების წაშლა","btnReboot":"გადატვირთვა","btnStart":"დაწყება","btnStop":"შეჩერება","modalRebootRequiredMessage":"ამჟამად შეცვალეთ ზოგიერთი სერვისი. ზოგიერთი სერვისის ასამოქმედებლად საჭიროა კომპიუტერის გადატვირთვა. გადავტვირთოთ კომპიუტერი ახლა?","btnYes":"დიახ","btnNo":"არა","btnCancel":"გაუქმება"},"hy-AM":{"navAll":"Բոլոր ծառայությունները","navRunning":"Ակտիվ","navDisabled":"Անջատված","navCore":"Հիմնական ծառայություններ","navApps":"Հեռացնել հավելվածները","btnReboot":"Վերագործարկել","btnStart":"Սկսել","btnStop":"Կանգնեցնել","modalRebootRequiredMessage":"Դուք ներկայումս փոփոխել եք որոշ ծառայություններ: Որոշ ծառայություններ ուժի մեջ մտնելու համար պահանջում են համակարգչի վերագործարկում: Վերագործարկե՞լ համակարգիչը հիմա:","btnYes":"Այո","btnNo":"Ոչ","btnCancel":"Չեղարկել"},"az-AZ":{"navAll":"Bütün xidmətlər","navRunning":"İşləyir","navDisabled":"Deaktiv","navCore":"Əsas xidmətlər","navApps":"Tətbiqləri sil","btnReboot":"Yenidən başlat","btnStart":"Başlat","btnStop":"Dayandır","modalRebootRequiredMessage":"Hazırda bəzi xidmətləri dəyişdirmisiniz. Bəzi xidmətlərin qüvvəyə minməsi üçün kompüterin yenidən başladılması tələb olunur. Kompüter indi yenidən başlasın?","btnYes":"Bəli","btnNo":"Xeyr","btnCancel":"Ləğv et"},"mn-MN":{"navAll":"Бүх үйлчилгээ","navRunning":"Ажиллаж буй","navDisabled":"Идэвхгүй","navCore":"Үндсэн үйлчилгээ","navApps":"Апп устгах","btnReboot":"Дахин эхлүүлэх","btnStart":"Эхлүүлэх","btnStop":"Зогсоох","modalRebootRequiredMessage":"Та одоогоор зарим үйлчилгээг өөрчилсөн байна. Зарим үйлчилгээ хүчин төгөлдөр болохын тулд компьютерийг дахин эхлүүлэх шаардлагатай. Компьютерийг одоо дахин эхлүүлэх үү?","btnYes":"Тийм","btnNo":"Үгүй","btnCancel":"Цуцлах"},"km-KH":{"navAll":"សេវាកម្មទាំងអស់","navRunning":"កំពុងដំណើរការ","navDisabled":"បានបិទ","navCore":"សេវាកម្មស្នូល","navApps":"លុបកម្មវិធី","btnReboot":"ចាប់ផ្តើមឡើងវិញ","btnStart":"ចាប់ផ្តើម","btnStop":"បញ្ឈប់","modalRebootRequiredMessage":"បច្ចុប្បន្នអ្នកបានកែប្រែសេវាកម្មមួយចំនួន។ សេវាកម្មមួយចំនួនតម្រូវឱ្យចាប់ផ្តើមកុំព្យូទ័រឡើងវិញដើម្បីឱ្យមានប្រសិទ្ធភាព។ ចាប់ផ្តើមកុំព្យូទ័រឡើងវិញឥឡូវនេះទេ?","btnYes":"បាទ/ចាស","btnNo":"ទេ","btnCancel":"បោះបង់"},"lo-LA":{"navAll":"ບໍລິການທັງໝົດ","navRunning":"ກຳລັງເຮັດວຽກ","navDisabled":"ປິດໃຊ້ງານແລ້ວ","navCore":"ບໍລິການຫຼັກ","navApps":"ຖອນການຕິດຕັ້ງແອັບ","btnReboot":"ເລີ່ມເຄື່ອງໃໝ່","btnStart":"ເລີ່ມ","btnStop":"ຢຸດ","modalRebootRequiredMessage":"ຂະນະນີ້ທ່ານໄດ້ແກ້ໄຂບາງບໍລິການແລ້ວ. ບາງບໍລິການຈຳເປັນຕ້ອງເລີ່ມເຄື່ອງໃໝ່ເພື່ອໃຫ້ມີຜົນ. ເລີ່ມເຄື່ອງໃໝ່ດຽວນີ້ບໍ່?","btnYes":"ແມ່ນ","btnNo":"ບໍ່","btnCancel":"ຍົກເລີກ"},"my-MM":{"navAll":"ဝန်ဆောင်မှုအားလုံး","navRunning":"အလုပ်လုပ်နေဆဲ","navDisabled":"ပိတ်ထားသည်","navCore":"အခြေခံဝန်ဆောင်မှု","navApps":"အက်ပ်များဖယ်ရှားရန်","btnReboot":"ပြန်လည်စတင်ရန်","btnStart":"စတင်ရန်","btnStop":"ရပ်ရန်","modalRebootRequiredMessage":"လက်ရှိတွင် သင်သည် ဝန်ဆောင်မှုအချို့ကို ပြင်ဆင်ထားပါသည်။ ဝန်ဆောင်မှုအချို့ အသက်ဝင်စေရန် ကွန်ပျူတာကို ပြန်လည်စတင်ရန် လိုအပ်ပါသည်။ ယခု ကွန်ပျူတာကို ပြန်လည်စတင်မလား။","btnYes":"ဟုတ်","btnNo":"မဟုတ်","btnCancel":"ပယ်ဖျက်ရန်"},"ne-NP":{"navAll":"सबै सेवाहरू","navRunning":"चलिरहेका","navDisabled":"निष्क्रिय","navCore":"मुख्य सेवाहरू","navApps":"एप हटाउनुहोस्","btnReboot":"पुनः सुरु गर्नुहोस्","btnStart":"सुरु","btnStop":"रोक्नुहोस्","modalRebootRequiredMessage":"तपाईंले हाल केही सेवाहरू परिमार्जन गर्नुभएको छ। केही सेवाहरू लागू हुन कम्प्युटर पुनः सुरु गर्न आवश्यक छ। के अहिले कम्प्युटर पुनः सुरु गर्ने?","btnYes":"हो","btnNo":"होइन","btnCancel":"रद्द"},"si-LK":{"navAll":"සියලුම සේවා","navRunning":"ක්‍රියාත්මක වෙමින්","navDisabled":"අක්‍රියයි","navCore":"මූලික සේවා","navApps":"යෙදුම් ඉවත් කරන්න","btnReboot":"නැවත අරඹන්න","btnStart":"අරඹන්න","btnStop":"නවත්වන්න","modalRebootRequiredMessage":"ඔබ දැනට සමහර සේවා වෙනස් කර ඇත. සමහර සේවා ක්‍රියාත්මක වීමට පරිගණකය නැවත ආරම්භ කිරීම අවශ්‍ය වේ. දැන් පරිගණකය නැවත ආරම්භ කරන්නද?","btnYes":"ඔව්","btnNo":"නැත","btnCancel":"අවලංගු කරන්න"},"ta-IN":{"navAll":"அனைத்து சேவைகள்","navRunning":"இயங்குகின்றன","navDisabled":"முடக்கப்பட்டவை","navCore":"முக்கிய சேவைகள்","navApps":"ஆப்ஸை நீக்கு","btnReboot":"மீண்டும் தொடங்கு","btnStart":"தொடங்கு","btnStop":"நிறுத்து","modalRebootRequiredMessage":"நீங்கள் தற்போது சில சேவைகளை மாற்றியுள்ளீர்கள். சில சேவைகள் செயல்பட கணினியை மீண்டும் தொடங்க வேண்டும். இப்போது கணினியை மீண்டும் தொடங்கவா?","btnYes":"ஆம்","btnNo":"இல்லை","btnCancel":"ரத்து செய்"},"te-IN":{"navAll":"అన్ని సేవలు","navRunning":"నడుస్తున్నవి","navDisabled":"నిలిపివేసినవి","navCore":"ప్రధాన సేవలు","navApps":"యాప్‌లను తీసివేయి","btnReboot":"పునఃప్రారంభించు","btnStart":"ప్రారంభించు","btnStop":"ఆపు","modalRebootRequiredMessage":"మీరు ప్రస్తుతం కొన్ని సేవలను సవరించారు. కొన్ని సేవలు అమలులోకి రావడానికి కంప్యూటర్‌ను పునఃప్రారంభించడం అవసరం. ఇప్పుడే కంప్యూటర్‌ను పునఃప్రారంభించాలా?","btnYes":"అవును","btnNo":"కాదు","btnCancel":"రద్దు"},"ml-IN":{"navAll":"എല്ലാ സേവനങ്ങളും","navRunning":"പ്രവർത്തിക്കുന്നു","navDisabled":"പ്രവർത്തനരഹിതം","navCore":"പ്രധാന സേവനങ്ങൾ","navApps":"ആപ്പുകൾ നീക്കുക","btnReboot":"പുനരാരംഭിക്കുക","btnStart":"ആരംഭിക്കുക","btnStop":"നിർത്തുക","modalRebootRequiredMessage":"നിങ്ങൾ നിലവിൽ ചില സേവനങ്ങളിൽ മാറ്റം വരുത്തിയിട്ടുണ്ട്. ചില സേവനങ്ങൾ പ്രാബല്യത്തിൽ വരാൻ കമ്പ്യൂട്ടർ പുനരാരംഭിക്കേണ്ടതുണ്ട്. ഇപ്പോൾ കമ്പ്യൂട്ടർ പുനരാരംഭിക്കണോ?","btnYes":"അതെ","btnNo":"അല്ല","btnCancel":"റദ്ദാക്കുക"},"kn-IN":{"navAll":"ಎಲ್ಲಾ ಸೇವೆಗಳು","navRunning":"ಚಾಲ್ತಿಯಲ್ಲಿರುವವು","navDisabled":"ನಿಷ್ಕ್ರಿಯಗೊಂಡವು","navCore":"ಪ್ರಮುಖ ಸೇವೆಗಳು","navApps":"ಅಪ್ಲಿಕೇಶನ್‌ಗಳನ್ನು ತೆಗೆದುಹಾಕಿ","btnReboot":"ಮರುಪ್ರಾರಂಭಿಸಿ","btnStart":"ಪ್ರಾರಂಭಿಸಿ","btnStop":"ನಿಲ್ಲಿಸಿ","modalRebootRequiredMessage":"ನೀವು ಪ್ರಸ್ತುತ ಕೆಲವು ಸೇವೆಗಳನ್ನು ಮಾರ್ಪಡಿಸಿದ್ದೀರಿ. ಕೆಲವು ಸೇವೆಗಳು ಜಾರಿಗೆ ಬರಲು ಕಂಪ್ಯೂಟರ್ ಮರುಪ್ರಾರಂಭಿಸುವ ಅಗತ್ಯವಿದೆ. ಈಗಲೇ ಕಂಪ್ಯೂಟರ್ ಮರುಪ್ರಾರಂಭಿಸಬೇಕೇ?","btnYes":"ಹೌದು","btnNo":"ಇಲ್ಲ","btnCancel":"ರದ್ದು"},"mr-IN":{"navAll":"सर्व सेवा","navRunning":"सुरू असलेल्या","navDisabled":"बंद केलेल्या","navCore":"मुख्य सेवा","navApps":"अॅप्स काढा","btnReboot":"पुनः सुरू करा","btnStart":"सुरू करा","btnStop":"थांबवा","modalRebootRequiredMessage":"तुम्ही सध्या काही सेवांमध्ये बदल केला आहे. काही सेवा लागू होण्यासाठी संगणक पुन्हा सुरू करणे आवश्यक आहे. आता संगणक पुन्हा सुरू करायचा का?","btnYes":"होय","btnNo":"नाही","btnCancel":"रद्द करा"},"gu-IN":{"navAll":"બધી સેવાઓ","navRunning":"ચાલુ","navDisabled":"બંધ","navCore":"મુખ્ય સેવાઓ","navApps":"એપ્સ દૂર કરો","btnReboot":"પુનઃપ્રારંભ કરો","btnStart":"શરૂ કરો","btnStop":"રોકો","modalRebootRequiredMessage":"તમે હાલમાં કેટલીક સેવાઓમાં ફેરફાર કર્યો છે. કેટલીક સેવાઓ લાગુ થવા માટે કમ્પ્યુટર પુનઃપ્રારંભ કરવું જરૂરી છે. શું હમણાં કમ્પ્યુટર પુનઃપ્રારંભ કરીએ?","btnYes":"હા","btnNo":"ના","btnCancel":"રદ કરો"},"pa-IN":{"navAll":"ਸਾਰੀਆਂ ਸੇਵਾਵਾਂ","navRunning":"ਚੱਲ ਰਹੀਆਂ","navDisabled":"ਬੰਦ","navCore":"ਮੁੱਖ ਸੇਵਾਵਾਂ","navApps":"ਐਪਾਂ ਹਟਾਓ","btnReboot":"ਮੁੜ ਚਾਲੂ ਕਰੋ","btnStart":"ਸ਼ੁਰੂ","btnStop":"ਰੋਕੋ","modalRebootRequiredMessage":"ਤੁਸੀਂ ਫਿਲਹਾਲ ਕੁਝ ਸੇਵਾਵਾਂ ਵਿੱਚ ਬਦਲਾਅ ਕੀਤਾ ਹੈ। ਕੁਝ ਸੇਵਾਵਾਂ ਲਾਗੂ ਹੋਣ ਲਈ ਕੰਪਿਊਟਰ ਨੂੰ ਮੁੜ ਚਾਲੂ ਕਰਨਾ ਜ਼ਰੂਰੀ ਹੈ। ਕੀ ਹੁਣੇ ਕੰਪਿਊਟਰ ਮੁੜ ਚਾਲੂ ਕਰੀਏ?","btnYes":"ਹਾਂ","btnNo":"ਨਹੀਂ","btnCancel":"ਰੱਦ ਕਰੋ"},"sq-AL":{"navAll":"Të gjitha shërbimet","navRunning":"Aktive","navDisabled":"Të çaktivizuara","navCore":"Shërbimet bazë","navApps":"Çinstalo aplikacione","btnReboot":"Rinis kompjuterin","btnStart":"Fillo","btnStop":"Ndalo","modalRebootRequiredMessage":"Aktualisht keni ndryshuar disa shërbime. Disa shërbime kërkojnë rinisjen e kompjuterit që të hyjnë në fuqi. Ta rinisim kompjuterin tani?","btnYes":"Po","btnNo":"Jo","btnCancel":"Anulo"},"be-BY":{"navAll":"Усе службы","navRunning":"Актыўныя","navDisabled":"Адключаныя","navCore":"Асноўныя службы","navApps":"Выдаліць праграмы","btnReboot":"Перазагрузіць ПК","btnStart":"Запусціць","btnStop":"Спыніць","modalRebootRequiredMessage":"Зараз вы змянілі некаторыя службы. Для ўступлення ў сілу некаторых службаў патрабуецца перазагрузка камп’ютара. Перазагрузіць камп’ютар зараз?","btnYes":"Так","btnNo":"Не","btnCancel":"Адмена"},"mk-MK":{"navAll":"Сите услуги","navRunning":"Активни","navDisabled":"Оневозможени","navCore":"Основни услуги","navApps":"Отстрани апликации","btnReboot":"Рестартирај компјутер","btnStart":"Стартувај","btnStop":"Запри","modalRebootRequiredMessage":"Во моментов изменивте некои услуги. Некои услуги бараат рестартирање на компјутерот за да стапат во сила. Дали да се рестартира компјутерот сега?","btnYes":"Да","btnNo":"Не","btnCancel":"Откажи"},"bs-BA":{"navAll":"Sve usluge","navRunning":"Pokrenute","navDisabled":"Onemogućene","navCore":"Osnovne usluge","navApps":"Ukloni aplikacije","btnReboot":"Ponovo pokreni PC","btnStart":"Pokreni","btnStop":"Zaustavi","modalRebootRequiredMessage":"Trenutno ste izmijenili neke usluge. Neke usluge zahtijevaju ponovno pokretanje računara da bi stupile na snagu. Ponovo pokrenuti računar sada?","btnYes":"Da","btnNo":"Ne","btnCancel":"Otkaži"},"mt-MT":{"navAll":"Is-servizzi kollha","navRunning":"Attivi","navDisabled":"Diżattivati","navApps":"Neħħi apps","btnStart":"Ibda","btnStop":"Waqqaf","modalRebootRequiredMessage":"Bħalissa biddilt xi servizzi. Xi servizzi jeħtieġu li terġa’ tixgħel il-kompjuter biex jieħdu effett. Terġa’ tixgħel il-kompjuter issa?","btnYes":"Iva","btnNo":"Le","btnCancel":"Ikkanċella"},"cy-GB":{"navAll":"Pob gwasanaeth","navRunning":"Yn rhedeg","navDisabled":"Analluogwyd","navApps":"Dadosod apiau","btnStart":"Cychwyn","btnStop":"Stopio","modalRebootRequiredMessage":"Rydych chi wedi addasu rhai gwasanaethau ar hyn o bryd. Mae angen ailgychwyn y cyfrifiadur er mwyn i rai gwasanaethau ddod i rym. Ailgychwyn y cyfrifiadur nawr?","btnYes":"Ie","btnNo":"Na","btnCancel":"Canslo"},"ga-IE":{"navAll":"Gach seirbhís","navRunning":"Ag rith","navDisabled":"Díchumasaithe","navApps":"Díshuiteáil aipeanna","btnStart":"Tosaigh","btnStop":"Stop","modalRebootRequiredMessage":"Tá roinnt seirbhísí athraithe agat faoi láthair. Teastaíonn atosú ríomhaire le go mbeidh roinnt seirbhísí i bhfeidhm. An ríomhaire a atosú anois?","btnYes":"Tá","btnNo":"Níl","btnCancel":"Cealaigh"},"eu-ES":{"navAll":"Zerbitzu guztiak","navRunning":"Abian","navDisabled":"Desgaituta","navApps":"Desinstalatu aplikazioak","btnStart":"Hasi","btnStop":"Gelditu","modalRebootRequiredMessage":"Une honetan zerbitzu batzuk aldatu dituzu. Zerbitzu batzuek ordenagailua berrabiaraztea behar dute eragina izateko. Ordenagailua orain berrabiarazi?","btnYes":"Bai","btnNo":"Ez","btnCancel":"Utzi"},"gl-ES":{"navAll":"Todos os servizos","navRunning":"En execución","navDisabled":"Desactivados","navApps":"Desinstalar apps","btnStart":"Iniciar","btnStop":"Deter","modalRebootRequiredMessage":"Actualmente modificaches algúns servizos. Algúns servizos requiren reiniciar o ordenador para ter efecto. Reiniciar o ordenador agora?","btnYes":"Si","btnNo":"Non","btnCancel":"Cancelar"},"zu-ZA":{"navAll":"Zonke izinsizakalo","navRunning":"Eziqhubekayo","navDisabled":"Ezikhutshaziwe","navApps":"Khipha izinhlelo","btnStart":"Qala","btnStop":"Misa","modalRebootRequiredMessage":"Okwamanje ushintshe ezinye izinsizakalo. Ezinye izinsizakalo zidinga ukuthi ikhompyutha iqalwe kabusha ukuze zisebenze. Qala ikhompyutha kabusha manje?","btnYes":"Yebo","btnNo":"Cha","btnCancel":"Khansela"},"ha-NG":{"navAll":"Duk ayyuka","navRunning":"Masu aiki","navDisabled":"An kashe","navApps":"Cire manhajoji","btnStart":"Fara","btnStop":"Tsaya","modalRebootRequiredMessage":"A halin yanzu kun gyara wasu ayyuka. Wasu ayyuka na buƙatar sake kunna kwamfuta kafin su yi aiki. A sake kunna kwamfuta yanzu?","btnYes":"Eh","btnNo":"A’a","btnCancel":"Soke"},"yo-NG":{"navAll":"Gbogbo iṣẹ́","navRunning":"Tó ń ṣiṣẹ́","navDisabled":"Tó ti pa","navApps":"Yọ àwọn ààpù kúrò","btnStart":"Bẹ̀rẹ̀","btnStop":"Dúró","modalRebootRequiredMessage":"Lọ́wọ́lọ́wọ́ o ti ṣàtúnṣe àwọn iṣẹ́ kan. Àwọn iṣẹ́ kan nílò kí kọ̀mpútà tún bẹ̀rẹ̀ kí wọ́n tó ṣiṣẹ́. Tún kọ̀mpútà bẹ̀rẹ̀ nísinsìnyí?","btnYes":"Bẹ́ẹ̀ni","btnNo":"Rárá","btnCancel":"Fagilé"},"ht-HT":{"navAll":"Tout sèvis yo","navRunning":"K ap mache","navDisabled":"Deaktive","navApps":"Dezenstale aplikasyon","btnStart":"Kòmanse","btnStop":"Kanpe","modalRebootRequiredMessage":"Ou sot modifye kèk sèvis kounye a. Kèk sèvis bezwen òdinatè a rekòmanse pou yo ka pran efè. Rekòmanse òdinatè a kounye a?","btnYes":"Wi","btnNo":"Non","btnCancel":"Anile"}},"rtlPrefixes":["ar","he","fa","ur","ps","dv","sd","ug","ckb","yi","syr","nqo"]}
'@ | ConvertFrom-Json

$script:ServicesKbList = @'
[{"name":"RpcSs","displayName":"Remote Procedure Call (RPC)","type":"Win32ShareProcess","category":"core","defaultStart":2,"recommendation":"do_not_disable","description":{"zh-TW":"Windows 核心程序間通訊基礎服務，幾乎所有系統元件與桌面介面皆依賴此服務運作。","zh-CN":"Windows 核心进程间通信基础服务，几乎所有系统组件与桌面界面均依赖此服务。","en-US":"Core Windows RPC endpoint mapper and service control manager dependency required for boot and shell stability.","ar-SA":"خدمة اتصال الإجراءات البعيدة الأساسية اللازمة لاستقرار نظام Windows."},"advice":{"zh-TW":"嚴禁停用。停用將導致開機失敗、工作列癱瘓或藍底白字。","zh-CN":"严禁禁用。禁用会导致开机失败、任务栏瘫痪或蓝屏。","en-US":"Do not disable. Disabling causes boot failure or an unusable desktop shell."}},{"name":"DcomLaunch","displayName":"DCOM Server Process Launcher","type":"Win32ShareProcess","category":"core","defaultStart":2,"recommendation":"do_not_disable","description":{"zh-TW":"負責啟動 COM 與 DCOM 伺服器程序，是圖形介面、音效與應用程式啟動的底層支柱。","zh-CN":"负责启动 COM 与 DCOM 服务器进程，是图形界面、音效与应用启动的底层支柱。","en-US":"Launches COM and DCOM server processes required by core OS components and desktop apps."},"advice":{"zh-TW":"嚴禁停用。停止後系統將立即異常重啟或無法載入桌面。","zh-CN":"严禁禁用。停止后系统会异常重启或无法加载桌面。","en-US":"Do not disable. Stopping forces immediate system crash or reboot."}},{"name":"PlugPlay","displayName":"Plug and Play","type":"Win32ShareProcess","category":"core","defaultStart":3,"recommendation":"do_not_disable","description":{"zh-TW":"讓電腦自動偵測並適應硬體變更（如 USB、顯示卡、音效卡與儲存裝置）。","zh-CN":"让计算机自动检测并适应硬件变更（USB、显卡、声卡及存储设备）。","en-US":"Enables the OS to recognize and adapt to hardware changes with minimal user intervention."},"advice":{"zh-TW":"不建議關閉。停用可能造成滑鼠鍵盤或外接硬體無法辨識。","zh-CN":"不建议关闭。禁用可能导致外设与存储设备无法识别。","en-US":"Keep enabled. Disabling breaks USB, audio, and GPU device detection."}},{"name":"Power","displayName":"Power","type":"Win32ShareProcess","category":"core","defaultStart":2,"recommendation":"do_not_disable","description":{"zh-TW":"管理系統電源原則、睡眠/休眠切換與 CPU 動態頻率調整通知。","zh-CN":"管理系统电源策略、睡眠/休眠切换及 CPU 频率调整通知。","en-US":"Manages power policy, sleep/hibernate states, and power policy notification delivery."},"advice":{"zh-TW":"嚴禁停用。停用後系統無法正確管理電源與效能調節。","zh-CN":"严禁禁用。禁用后系统无法正常管理电源与性能调节。","en-US":"Do not disable. Required for system power state transitions and stability."}},{"name":"LSM","displayName":"Local Session Manager","type":"Win32ShareProcess","category":"core","defaultStart":2,"recommendation":"do_not_disable","description":{"zh-TW":"管理本機使用者登入工作階段與桌面切換。","zh-CN":"管理本地用户登录会话与桌面切换。","en-US":"Core Windows service managing local user sessions and desktop logon flows."},"advice":{"zh-TW":"嚴禁停用。否則無法進入 Windows 登入畫面。","zh-CN":"严禁禁用。否则无法进入 Windows 登录界面。","en-US":"Do not disable. Disabling prevents user login."}},{"name":"BrokerInfrastructure","displayName":"Background Tasks Infrastructure Service","type":"Win32ShareProcess","category":"core","defaultStart":2,"recommendation":"do_not_disable","description":{"zh-TW":"控制哪些背景工作可在系統中執行，影響開始功能表與 UWP 核心元件。","zh-CN":"控制可在系统中运行的后台任务，影响开始菜单与 UWP 核心组件。","en-US":"Controls which background tasks can run on the system for Start Menu and modern apps."},"advice":{"zh-TW":"嚴禁停用。停用後可能造成無法開機或開始功能表失效。","zh-CN":"严禁禁用。禁用可能导致无法开机或开始菜单失效。","en-US":"Do not disable. Essential for Windows 10/11 shell startup."}},{"name":"SamSs","displayName":"Security Accounts Manager","type":"Win32ShareProcess","category":"core","defaultStart":2,"recommendation":"do_not_disable","description":{"zh-TW":"儲存本機帳號與安全性憑證，與 lsass.exe 緊密整合。","zh-CN":"存储本地账户与安全凭据，与 lsass.exe 紧密集成。","en-US":"Stores local user account security information inside the LSA subsystem."},"advice":{"zh-TW":"嚴禁停用。停用將無法登入系統並失去管理員驗證機制。","zh-CN":"严禁禁用。禁用后无法登录系统并破坏管理员认证。","en-US":"Do not disable. Required for authentication and logon."}},{"name":"Winmgmt","displayName":"Windows Management Instrumentation","type":"Win32ShareProcess","category":"core","defaultStart":2,"recommendation":"do_not_disable","description":{"zh-TW":"提供 WMI 系統管理資訊介面，驅動程式、監控工具與防火牆均依賴此服務。","zh-CN":"提供 WMI 系统管理信息接口，驱动、监控工具与防火墙均依赖此服务。","en-US":"Provides a common interface for OS management data consumed by system utilities and installers."},"advice":{"zh-TW":"不建議關閉。停用可能導致裝置管理員、事件檢視器與多數軟體異常。","zh-CN":"不建议关闭。禁用可能导致设备管理器与多数软件异常。","en-US":"Keep enabled. Many hardware tools and Windows settings require WMI."}},{"name":"ProfSvc","displayName":"User Profile Service","type":"Win32ShareProcess","category":"core","defaultStart":2,"recommendation":"do_not_disable","description":{"zh-TW":"負責載入與卸載使用者設定檔。","zh-CN":"负责加载与卸载用户配置文件。","en-US":"Loads and unloads user profiles during sign-in and sign-out."},"advice":{"zh-TW":"嚴禁停用。停用後登入將出現「無法登入您的帳戶」。","zh-CN":"严禁禁用。禁用后会出现无法加载用户配置文件错误。","en-US":"Do not disable. Disabling locks users out of their desktop profiles."}},{"name":"EventLog","displayName":"Windows Event Log","type":"Win32OwnProcess","category":"core","defaultStart":2,"recommendation":"do_not_disable","description":{"zh-TW":"管理事件檢視器紀錄與系統錯誤稽核。","zh-CN":"管理事件查看器日志与系统错误审计。","en-US":"Manages OS event logging and diagnostics consumed by troubleshooting tools."},"advice":{"zh-TW":"不建議關閉。部分核心服務與排程工作依賴 EventLog。","zh-CN":"不建议关闭。部分核心服务与计划任务依赖 EventLog。","en-US":"Keep enabled. Task Scheduler and system diagnostics rely on it."}},{"name":"mpssvc","displayName":"Windows Defender Firewall","type":"Win32ShareProcess","category":"protected","defaultStart":2,"recommendation":"caution","description":{"zh-TW":"Windows 內建防火牆服務，防止未授權網路連線進入本機。","zh-CN":"Windows 内置防火墙服务，阻止未授权网络连接进入本机。","en-US":"Windows Defender Firewall protects the system by blocking unauthorized network access."},"advice":{"zh-TW":"若無第三方防火牆不建議關閉。可於「內建應用程式卸載專區」永久移除或還原。","zh-CN":"若无第三方防火墙不建议关闭。可在卸载专区永久移除或还原。","en-US":"Review carefully. Keep enabled unless replaced by another firewall."}},{"name":"WinDefend","displayName":"Microsoft Defender Antivirus Service","type":"Win32OwnProcess","category":"protected","defaultStart":2,"recommendation":"caution","description":{"zh-TW":"微軟內建防毒即時掃描核心引擎，受 TrustedInstaller 與 Tamper Protection 保護。","zh-CN":"微软内置杀毒实时扫描引擎，受 TrustedInstaller 与防篡改保护。","en-US":"Real-time malware protection service protected by TrustedInstaller and Tamper Protection."},"advice":{"zh-TW":"僅在已安裝其他可靠防毒軟體且關閉「竄改保護」時才考慮停用。","zh-CN":"仅在已安装其他杀毒软件且关闭防篡改保护时才建议停用。","en-US":"Keep enabled unless another antivirus suite is installed."}},{"name":"WdNisSvc","displayName":"Microsoft Defender Network Inspection","type":"Win32OwnProcess","category":"protected","defaultStart":3,"recommendation":"caution","description":{"zh-TW":"監控網路封包中的已知漏洞攻擊行為。","zh-CN":"监控网络数据包中的已知漏洞攻击行为。","en-US":"Protects against intrusion attempts targeting known network protocol vulnerabilities."},"advice":{"zh-TW":"跟隨 Defender 主服務運作，若保留防毒建議維持手動。","zh-CN":"随 Defender 主服务运行，建议保持手动。","en-US":"Leave at Manual if Defender Antivirus is active."}},{"name":"Sense","displayName":"Windows Defender Advanced Threat Protection","type":"Win32OwnProcess","category":"protected","defaultStart":3,"recommendation":"safe","description":{"zh-TW":"企業端點威脅偵測 (EDR) 服務，家用版通常無需執行。","zh-CN":"企业端点威胁检测服务，家庭版通常无需运行。","en-US":"Enterprise endpoint detection and response monitoring service."},"advice":{"zh-TW":"一般個人電腦可安全停用。","zh-CN":"普通个人电脑可安全禁用。","en-US":"Safe to disable on unmanaged home PCs."}},{"name":"SecurityHealthService","displayName":"Windows Security Service","type":"Win32OwnProcess","category":"protected","defaultStart":3,"recommendation":"caution","description":{"zh-TW":"「Windows 安全性」儀表板與裝置健康狀態提示服務。","zh-CN":"Windows 安全中心面板与设备健康状态服务。","en-US":"Powers the Windows Security dashboard and device protection alerts."},"advice":{"zh-TW":"若停用，設定中的安全性頁面可能無法正常開啟。","zh-CN":"禁用后设置中的安全中心页面可能无法正常打开。","en-US":"Review carefully if you rely on the Windows Security UI."}},{"name":"wuauserv","displayName":"Windows Update","type":"Win32ShareProcess","category":"protected","defaultStart":3,"recommendation":"caution","description":{"zh-TW":"Windows 更新主服務，負責偵測、下載與安裝系統更新及驅動程式。","zh-CN":"Windows 更新主服务，负责检测、下载与安装系统更新和驱动。","en-US":"Detects, downloads, and installs Windows OS updates and driver packages."},"advice":{"zh-TW":"若想徹底阻斷自動更新，須同時停用 UsoSvc、WaaSMedicSvc 與 BITS。","zh-CN":"如需彻底阻止自动更新，需同时禁用 UsoSvc、WaaSMedicSvc 与 BITS。","en-US":"To pause updates permanently, also review UsoSvc, WaaSMedicSvc, and BITS."}},{"name":"UsoSvc","displayName":"Update Orchestrator Service","type":"Win32ShareProcess","category":"protected","defaultStart":2,"recommendation":"caution","description":{"zh-TW":"更新協調器服務，負責排程喚醒與自動重啟電腦以套用更新。","zh-CN":"更新协调器服务，负责调度唤醒并自动重启安装更新。","en-US":"Manages Windows Update scheduling, wake timers, and update restarts."},"advice":{"zh-TW":"停用後需透過奪權機制才能防止系統自動恢復為啟動狀態。","zh-CN":"禁用时需配合注册表夺权以防止被系统自动还原。","en-US":"Protected service; requires ownership override to persist disabled state."}},{"name":"WaaSMedicSvc","displayName":"Windows Update Medic Service","type":"Win32ShareProcess","category":"protected","defaultStart":3,"recommendation":"caution","description":{"zh-TW":"微軟更新「修復守護服務」，會在偵測到 wuauserv 被停用時自動將其修復開啟。","zh-CN":"微软更新修复守护服务，检测到更新被禁用时会自动修复重启。","en-US":"Monitors and automatically repairs disabled Windows Update components."},"advice":{"zh-TW":"進階使用者若停用更新，可一併透過五段式奪權設為 4 (停用)。","zh-CN":"高级用户若需彻底阻止更新修复，可通过夺权设为 4（禁用）。","en-US":"Requires TrustedInstaller ownership override to keep disabled."}},{"name":"BITS","displayName":"Background Intelligent Transfer Service","type":"Win32ShareProcess","category":"protected","defaultStart":2,"recommendation":"caution","description":{"zh-TW":"利用閒置頻寬於背景傳輸更新檔與 Microsoft Store 下載資料。","zh-CN":"利用空闲带宽后台传输更新文件与商店下载数据。","en-US":"Transfers files in the background using idle network bandwidth for Updates and Store."},"advice":{"zh-TW":"停用可減少背景更新下載，但也會影響 Microsoft Store 與部分瀏覽器更新。","zh-CN":"禁用可减少后台流量，但也会影响应用商店下载。","en-US":"May break Microsoft Store downloads and background installers if disabled."}},{"name":"TrustedInstaller","displayName":"Windows Modules Installer","type":"Win32OwnProcess","category":"protected","defaultStart":3,"recommendation":"do_not_disable","description":{"zh-TW":"系統模組安裝與最高權杖擁有者服務，DISM 與 Windows 元件增減均依賴它。","zh-CN":"系统模块安装与最高令牌拥有者服务，DISM 与组件增减均依赖它。","en-US":"Enables installation, modification, and removal of Windows updates and optional features."},"advice":{"zh-TW":"請保持手動 (3)，本工具本身也需啟動此服務進行安全權杖模擬。","zh-CN":"请保持手动 (3)，本工具亦依赖此服务执行安全令牌模拟。","en-US":"Keep at Manual (3). Required by DISM and optional feature changes."}},{"name":"CryptSvc","displayName":"Cryptographic Services","type":"Win32ShareProcess","category":"protected","defaultStart":2,"recommendation":"do_not_disable","description":{"zh-TW":"驗證數位簽章與憑證目錄，驅動安裝與軟體簽章檢查必需。","zh-CN":"验证数字签名与证书目录，驱动安装与软件签名校验必需。","en-US":"Verifies cryptographic signatures on Windows files, drivers, and certificates."},"advice":{"zh-TW":"不建議關閉。停用可能導致驅動無法安裝與 HTTPS 憑證異常。","zh-CN":"不建议关闭。禁用会导致驱动安装失败与证书错误。","en-US":"Keep enabled to preserve driver signing and SSL trust."}},{"name":"ACPI","displayName":"Microsoft ACPI Driver","type":"KernelDriver","category":"driver","defaultStart":0,"recommendation":"do_not_disable","description":{"zh-TW":"進階組態與電源介面核心驅動程式，開機階段 (Start=0) 必須載入。","zh-CN":"高级配置与电源接口内核驱动，开机引导阶段 (Start=0) 必须加载。","en-US":"Boot-start kernel driver interfacing OS with motherboard ACPI tables and power hardware."},"advice":{"zh-TW":"嚴禁修改。變更啟動類型將直接導致無法開機 (INACCESSIBLE_BOOT_DEVICE)。","zh-CN":"严禁修改。变更启动值将直接导致无法开机蓝屏。","en-US":"Do not modify. Boot-critical driver."}},{"name":"Ntfs","displayName":"NTFS File System Driver","type":"FileSystemDriver","category":"driver","defaultStart":0,"recommendation":"do_not_disable","description":{"zh-TW":"Windows 主要硬碟檔案系統驅動，負責所有磁碟讀寫。","zh-CN":"Windows 主文件系统驱动，负责所有 NTFS 磁盘读写。","en-US":"Primary Windows file system driver required to mount C: and read OS files."},"advice":{"zh-TW":"絕對禁止修改或停用。","zh-CN":"绝对禁止修改或禁用。","en-US":"Never disable or change start type."}},{"name":"volmgr","displayName":"Volume Manager Driver","type":"KernelDriver","category":"driver","defaultStart":0,"recommendation":"do_not_disable","description":{"zh-TW":"磁碟區管理員驅動程式，開機時掛載所有分割區。","zh-CN":"卷管理器驱动，开机时挂载所有分区。","en-US":"Boot-critical volume manager mounting disk partitions."},"advice":{"zh-TW":"嚴禁修改。維持 Start=0 (Boot)。","zh-CN":"严禁修改。保持 Start=0 (Boot)。","en-US":"Do not alter. Must stay Boot (0)."}},{"name":"Disk","displayName":"Disk Driver","type":"KernelDriver","category":"driver","defaultStart":0,"recommendation":"do_not_disable","description":{"zh-TW":"通用磁碟裝置核心驅動，支援 SSD / NVMe / HDD。","zh-CN":"通用磁盘设备内核驱动，支持 SSD / NVMe / HDD。","en-US":"Core disk class driver for SSD, NVMe, and HDD storage."},"advice":{"zh-TW":"嚴禁修改。","zh-CN":"严禁修改。","en-US":"Do not modify."}},{"name":"storport","displayName":"Storage Port Driver","type":"KernelDriver","category":"driver","defaultStart":0,"recommendation":"do_not_disable","description":{"zh-TW":"儲存控制器埠驅動，連結 AHCI / NVMe / RAID 控制器。","zh-CN":"存储控制器端口驱动，衔接 AHCI / NVMe / RAID 控制器。","en-US":"Storage miniport architecture driver powering NVMe and SATA controllers."},"advice":{"zh-TW":"嚴禁修改。","zh-CN":"严禁修改。","en-US":"Do not modify."}},{"name":"PartMgr","displayName":"Partition Driver","type":"KernelDriver","category":"driver","defaultStart":0,"recommendation":"do_not_disable","description":{"zh-TW":"硬碟分割區表核心驅動程式 (MBR / GPT)。","zh-CN":"硬盘分区表内核驱动 (MBR / GPT)。","en-US":"Parses and exposes MBR and GPT disk partitions."},"advice":{"zh-TW":"嚴禁修改。","zh-CN":"严禁修改。","en-US":"Do not modify."}},{"name":"Tcpip","displayName":"TCP/IP Protocol Driver","type":"KernelDriver","category":"driver","defaultStart":0,"recommendation":"do_not_disable","description":{"zh-TW":"IPv4 / IPv6 網路通訊協定核心驅動。","zh-CN":"IPv4 / IPv6 网络协议内核驱动。","en-US":"Kernel TCP/IP network stack required for all networking."},"advice":{"zh-TW":"嚴禁停用。停用後完全無法上網且多數系統服務啟動失敗。","zh-CN":"严禁禁用。禁用后完全断网且系统服务报错。","en-US":"Do not disable. Disabling removes all network connectivity."}},{"name":"NDIS","displayName":"NDIS System Driver","type":"KernelDriver","category":"driver","defaultStart":0,"recommendation":"do_not_disable","description":{"zh-TW":"網路介面卡驅動程式規格框架。","zh-CN":"网络适配器驱动规范框架。","en-US":"Network Driver Interface Specification core subsystem."},"advice":{"zh-TW":"嚴禁停用。","zh-CN":"严禁禁用。","en-US":"Do not disable."}},{"name":"kbdclass","displayName":"Keyboard Class Driver","type":"KernelDriver","category":"driver","defaultStart":1,"recommendation":"do_not_disable","description":{"zh-TW":"鍵盤輸入核心類別驅動 (Start=1 System)。","zh-CN":"键盘输入内核类驱动 (Start=1 System)。","en-US":"System-start keyboard class driver handling keystrokes."},"advice":{"zh-TW":"嚴禁停用。否則所有鍵盤將完全無反應。","zh-CN":"严禁禁用。否则所有键盘将完全失效。","en-US":"Do not disable or keyboard input stops completely."}},{"name":"mouclass","displayName":"Mouse Class Driver","type":"KernelDriver","category":"driver","defaultStart":1,"recommendation":"do_not_disable","description":{"zh-TW":"滑鼠指標核心類別驅動 (Start=1 System)。","zh-CN":"鼠标指针内核类驱动 (Start=1 System)。","en-US":"System-start mouse class driver handling pointer input."},"advice":{"zh-TW":"嚴禁停用。否則滑鼠游標將無法移動。","zh-CN":"严禁禁用。否则鼠标指针无法移动。","en-US":"Do not disable or mouse input stops completely."}},{"name":"DiagTrack","displayName":"Connected User Experiences and Telemetry","type":"Win32OwnProcess","category":"normal","defaultStart":2,"recommendation":"safe","description":{"zh-TW":"微軟遙測與診斷資料蒐集服務，持續於背景上傳使用紀錄至伺服器。","zh-CN":"微软遥测与诊断数据收集服务，持续在后台上传使用记录。","en-US":"Collects and transmits Windows diagnostic and usage telemetry data to Microsoft."},"advice":{"zh-TW":"強烈建議關閉。停用可顯著提升隱私並降低背景磁碟與網路佔用。","zh-CN":"强烈建议关闭。禁用可提升隐私并降低后台磁盘与网络占用。","en-US":"Safe to disable. Improves privacy and lowers background disk/network activity."}},{"name":"SysMain","displayName":"SysMain (Superfetch)","type":"Win32ShareProcess","category":"normal","defaultStart":2,"recommendation":"safe","description":{"zh-TW":"預先載入常用應用程式至記憶體。在高速 NVMe SSD 上常造成不必要的磁碟寫入。","zh-CN":"预加载常用程序到内存。在高速 SSD 上常造成不必要的磁盘占用。","en-US":"Preloads frequently used apps into RAM; often unnecessary on fast NVMe SSDs."},"advice":{"zh-TW":"SSD 使用者可安全關閉；傳統機械硬碟使用者可視體驗保留。","zh-CN":"SSD 用户可安全关闭；机械硬盘用户可按需保留。","en-US":"Safe to disable on SSDs to reduce memory churn and disk bursts."}},{"name":"WSearch","displayName":"Windows Search","type":"Win32OwnProcess","category":"normal","defaultStart":2,"recommendation":"safe","description":{"zh-TW":"持續在背景建立檔案內容搜尋索引，低配硬碟容易出現 100% 負載。","zh-CN":"持续在后台建立文件搜索索引，旧硬盘易出现 100% 占用。","en-US":"Background content indexer powering Windows Explorer and Start Menu file search."},"advice":{"zh-TW":"若平時少用內建搜尋或改用 Everything，可安全停用。","zh-CN":"若少用内置搜索或改用 Everything，可安全禁用。","en-US":"Safe to disable if you use lightweight alternatives like Everything."}},{"name":"Spooler","displayName":"Print Spooler","type":"Win32OwnProcess","category":"normal","defaultStart":2,"recommendation":"safe","description":{"zh-TW":"管理印表機佇列與列印工作，過去曾多次爆出遠端提權漏洞。","zh-CN":"管理打印机队列与打印任务，历史上曾多次出现高危漏洞。","en-US":"Loads files to memory for later printing to physical or PDF printers."},"advice":{"zh-TW":"沒有接印表機或不使用 Microsoft Print to PDF 的電腦可安全關閉。","zh-CN":"无打印机且不用 PDF 打印的用户可安全禁用。","en-US":"Safe to disable if you do not print or use Print to PDF."}},{"name":"Fax","displayName":"Fax","type":"Win32OwnProcess","category":"normal","defaultStart":3,"recommendation":"safe","description":{"zh-TW":"傳統電話數據機傳真收發服務。","zh-CN":"传统电话调制解调器传真服务。","en-US":"Enables sending and receiving faxes via a fax modem."},"advice":{"zh-TW":"現代電腦幾乎用不到，可安全停用。","zh-CN":"现代电脑几乎用不到，可安全禁用。","en-US":"Safe to disable on modern PCs."}},{"name":"MapsBroker","displayName":"Downloaded Maps Manager","type":"Win32OwnProcess","category":"normal","defaultStart":2,"recommendation":"safe","description":{"zh-TW":"管理 Windows 離線地圖的下載與背景更新。","zh-CN":"管理 Windows 离线地图下载与后台更新。","en-US":"Windows service managing downloaded offline map data."},"advice":{"zh-TW":"可安全停用。","zh-CN":"可安全禁用。","en-US":"Safe to disable."}},{"name":"WerSvc","displayName":"Windows Error Reporting Service","type":"Win32OwnProcess","category":"normal","defaultStart":3,"recommendation":"safe","description":{"zh-TW":"當程式當機時蒐集錯誤傾印並嘗試傳送報告給微軟。","zh-CN":"程序崩溃时收集错误转储并尝试上传报告至微软。","en-US":"Reports application crashes and hangs to Microsoft."},"advice":{"zh-TW":"可安全停用，減少程式閃退時的額外卡頓。","zh-CN":"可安全禁用，减少崩溃时的额外卡顿。","en-US":"Safe to disable to avoid crash reporting overhead."}},{"name":"XblAuthManager","displayName":"Xbox Live Auth Manager","type":"Win32ShareProcess","category":"normal","defaultStart":3,"recommendation":"safe","description":{"zh-TW":"Xbox Live 帳號驗證與登入服務。","zh-CN":"Xbox Live 账户验证与登录服务。","en-US":"Provides authentication and authorization for Xbox Live."},"advice":{"zh-TW":"不玩微軟商店/Xbox 遊戲者可安全停用。","zh-CN":"不玩微软商店或 Xbox 游戏的用户可安全禁用。","en-US":"Safe to disable if you do not use Xbox or Game Pass."}},{"name":"XblGameSave","displayName":"Xbox Live Game Save","type":"Win32ShareProcess","category":"normal","defaultStart":3,"recommendation":"safe","description":{"zh-TW":"同步 Xbox Live 雲端遊戲存檔。","zh-CN":"同步 Xbox Live 云端游戏存档。","en-US":"Synchronizes Xbox Live game save data to the cloud."},"advice":{"zh-TW":"非 Xbox 玩家可安全停用。","zh-CN":"非 Xbox 玩家可安全禁用。","en-US":"Safe to disable if not using Xbox games."}},{"name":"XboxNetApiSvc","displayName":"Xbox Live Networking Service","type":"Win32ShareProcess","category":"normal","defaultStart":3,"recommendation":"safe","description":{"zh-TW":"支援 Xbox Live 多人連線與 Teredo 穿透。","zh-CN":"支持 Xbox Live 联机与 Teredo 网络穿透。","en-US":"Supports Xbox Live multiplayer networking."},"advice":{"zh-TW":"非 Xbox 玩家可安全停用。","zh-CN":"非 Xbox 玩家可安全禁用。","en-US":"Safe to disable if not playing Xbox multiplayer."}},{"name":"RemoteRegistry","displayName":"Remote Registry","type":"Win32ShareProcess","category":"normal","defaultStart":4,"recommendation":"safe","description":{"zh-TW":"允許遠端電腦修改本機登錄檔，具明顯資安風險。","zh-CN":"允许远程电脑修改本地注册表，存在安全风险。","en-US":"Allows remote users to modify registry settings on this computer."},"advice":{"zh-TW":"強烈建議維持停用 (4)。","zh-CN":"强烈建议保持禁用 (4)。","en-US":"Keep disabled (4) for security."}},{"name":"TermService","displayName":"Remote Desktop Services","type":"Win32ShareProcess","category":"normal","defaultStart":3,"recommendation":"caution","description":{"zh-TW":"遠端桌面連線 (RDP) 核心服務。","zh-CN":"远程桌面连接 (RDP) 核心服务。","en-US":"Allows users to connect interactively to a remote computer via RDP."},"advice":{"zh-TW":"不使用遠端桌面可停用；否則請維持手動或自動。","zh-CN":"不使用远程桌面可禁用；否则请保留。","en-US":"Safe to disable if you never use Remote Desktop."}},{"name":"bthserv","displayName":"Bluetooth Support Service","type":"Win32ShareProcess","category":"normal","defaultStart":3,"recommendation":"caution","description":{"zh-TW":"支援藍牙耳機、鍵鼠與檔案傳輸裝置。","zh-CN":"支持蓝牙耳机、键鼠与文件传输设备。","en-US":"Supports discovery and association of remote Bluetooth devices."},"advice":{"zh-TW":"桌上型電腦若無藍牙硬體可安全停用。","zh-CN":"无蓝牙硬件的台式机可安全禁用。","en-US":"Safe to disable on desktops without Bluetooth."}},{"name":"Audiosrv","displayName":"Windows Audio","type":"Win32OwnProcess","category":"normal","defaultStart":2,"recommendation":"do_not_disable","description":{"zh-TW":"管理所有 Windows 應用程式的音訊輸出與麥克風錄音裝置。","zh-CN":"管理所有 Windows 应用的音频输出与麦克风录音。","en-US":"Manages audio for Windows-based programs and devices."},"advice":{"zh-TW":"一般電腦請勿停用，否則將完全沒有聲音。","zh-CN":"普通电脑请勿禁用，否则将完全无声。","en-US":"Keep enabled unless running a headless server."}},{"name":"Themes","displayName":"Themes","type":"Win32ShareProcess","category":"normal","defaultStart":2,"recommendation":"caution","description":{"zh-TW":"管理 Windows 視覺主題、桌布與深色介面風格。","zh-CN":"管理 Windows 视觉主题、壁纸与深色界面风格。","en-US":"Provides user experience theme management."},"advice":{"zh-TW":"僅極限低記憶體環境才建議停用，停用後介面將退回傳統外觀。","zh-CN":"仅极限精简环境建议禁用。","en-US":"Keep enabled for normal desktop visuals."}},{"name":"Dhcp","displayName":"DHCP Client","type":"Win32ShareProcess","category":"normal","defaultStart":2,"recommendation":"do_not_disable","description":{"zh-TW":"自動向路由器取得 IP 位址與 DNS 設定。","zh-CN":"自动向路由器获取 IP 地址与 DNS 配置。","en-US":"Registers and updates IP addresses and DNS records automatically."},"advice":{"zh-TW":"非靜態 IP 環境請勿停用。","zh-CN":"非静态 IP 环境请勿禁用。","en-US":"Keep enabled unless using static IPv4/IPv6 configuration."}},{"name":"Dnscache","displayName":"DNS Client","type":"Win32ShareProcess","category":"normal","defaultStart":2,"recommendation":"do_not_disable","description":{"zh-TW":"快取網域名稱解析 (DNS) 結果並加速網頁連線。","zh-CN":"缓存域名解析 (DNS) 结果并加速网页连接。","en-US":"Caches DNS queries and registers computer names."},"advice":{"zh-TW":"不建議關閉，Windows 10/11 上此服務受保護且影響網路解析。","zh-CN":"不建议关闭，Windows 10/11 下影响域名解析。","en-US":"Keep enabled for fast and reliable DNS resolution."}},{"name":"WpnService","displayName":"Windows Push Notifications System Service","type":"Win32ShareProcess","category":"normal","defaultStart":2,"recommendation":"safe","description":{"zh-TW":"控制 Windows 通知中心與右下角推播橫幅。","zh-CN":"控制 Windows 通知中心与右下角推送横幅。","en-US":"Supports local and cloud push notifications shown in Action Center."},"advice":{"zh-TW":"若不想收到任何系統廣告與推播通知，可評估停用。","zh-CN":"若不想接收系统推送横幅，可按需禁用。","en-US":"Safe to disable if you do not rely on toast notifications."}},{"name":"PcaSvc","displayName":"Program Compatibility Assistant","type":"Win32ShareProcess","category":"normal","defaultStart":3,"recommendation":"safe","description":{"zh-TW":"偵測舊版軟體相容性問題並彈出建議提示。","zh-CN":"检测旧版软件兼容性问题并弹出建议。","en-US":"Monitors programs for known compatibility issues."},"advice":{"zh-TW":"可安全停用。","zh-CN":"可安全禁用。","en-US":"Safe to disable if you manage compatibility manually."}},{"name":"TrkWks","displayName":"Distributed Link Tracking Client","type":"Win32OwnProcess","category":"normal","defaultStart":2,"recommendation":"safe","description":{"zh-TW":"維持區域網路 NTFS 捷徑連結追蹤。","zh-CN":"维护局域网 NTFS 快捷方式链接跟踪。","en-US":"Maintains links between NTFS files across network computers."},"advice":{"zh-TW":"個人家用電腦可安全停用。","zh-CN":"个人家用电脑可安全禁用。","en-US":"Safe to disable on standalone PCs."}},{"name":"edgeupdate","displayName":"Microsoft Edge Update Service","type":"Win32OwnProcess","category":"normal","defaultStart":2,"recommendation":"safe","description":{"zh-TW":"背景自動更新 Microsoft Edge 瀏覽器與 WebView2。","zh-CN":"后台自动更新 Microsoft Edge 浏览器与 WebView2。","en-US":"Keeps Microsoft Edge and Edge components updated automatically."},"advice":{"zh-TW":"若已移除 Edge，請保持停用 (4)。","zh-CN":"若已移除 Edge，请保持禁用 (4)。","en-US":"Safe to disable if Edge is removed or updated manually."}},{"name":"WbioSrvc","displayName":"Windows Biometric Service","type":"Win32OwnProcess","category":"normal","defaultStart":3,"recommendation":"safe","description":{"zh-TW":"管理指紋辨識與臉部解鎖 (Windows Hello)。","zh-CN":"管理指纹识别与人脸解锁 (Windows Hello)。","en-US":"Supports fingerprint and facial recognition biometric login."},"advice":{"zh-TW":"無生物辨識裝置可安全停用。","zh-CN":"无生物识别设备可安全禁用。","en-US":"Safe to disable on PCs without biometric sensors."}},{"name":"lfsvc","displayName":"Geolocation Service","type":"Win32ShareProcess","category":"normal","defaultStart":3,"recommendation":"safe","description":{"zh-TW":"監視目前系統的地理位置並回報給應用程式。","zh-CN":"监视系统当前地理位置并提供给应用。","en-US":"Monitors the current location of the system."},"advice":{"zh-TW":"重視隱私的桌上型電腦使用者可安全停用。","zh-CN":"重视隐私的台式机用户可安全禁用。","en-US":"Safe to disable for enhanced privacy."}},{"name":"wisvc","displayName":"Windows Insider Service","type":"Win32OwnProcess","category":"normal","defaultStart":3,"recommendation":"safe","description":{"zh-TW":"支援 Windows 測試人員計畫 (Insider Preview) 預覽版更新。","zh-CN":"支持 Windows 预览体验计划测试版更新。","en-US":"Provides infrastructure support for the Windows Insider Program."},"advice":{"zh-TW":"一般正式版使用者可安全停用。","zh-CN":"普通正式版用户可安全禁用。","en-US":"Safe to disable on stable Windows releases."}},{"name":"LanmanServer","displayName":"Server","type":"Win32ShareProcess","category":"normal","defaultStart":2,"recommendation":"caution","description":{"zh-TW":"支援區域網路 SMB 檔案、印表機與具名管道共用。","zh-CN":"支持局域网 SMB 文件、打印机与命名管道共享。","en-US":"Supports SMB file, print, and named-pipe sharing over the LAN."},"advice":{"zh-TW":"有區網共用資料夾需求時請保持開啟。","zh-CN":"需局域网共享文件夹时请保持开启。","en-US":"Keep enabled if you share files across your local network."}}]
'@ | ConvertFrom-Json

$script:AppsKbList = @'
[{"packageName":"Microsoft.BingNews","publisher":"Microsoft Corporation","ramImpactMb":48,"recommendation":"strongly_recommend","displayName":{"zh-TW":"Microsoft 新聞","zh-CN":"Microsoft 新闻","en-US":"Microsoft News"},"description":{"zh-TW":"內建新聞推播應用程式，會定期於背景更新動態磚與新聞內容。","zh-CN":"内置新闻推送应用，定期在后台更新动态磁贴与新闻内容。","en-US":"Preinstalled news reader app that refreshes headlines in the background."},"impact":{"zh-TW":"卸載後對系統毫無影響，並可減少背景網路流量。","zh-CN":"卸载后对系统无任何影响，并减少后台流量。","en-US":"Zero OS impact. Removes background news polling."}},{"packageName":"Microsoft.BingWeather","publisher":"Microsoft Corporation","ramImpactMb":42,"recommendation":"strongly_recommend","displayName":{"zh-TW":"MSN 天氣","zh-CN":"MSN 天气","en-US":"MSN Weather"},"description":{"zh-TW":"微軟內建天氣預報小工具，常駐於工作列與開始功能表推播。","zh-CN":"微软内置天气预报应用，常驻任务栏与开始菜单。","en-US":"Weather widget and forecasting app linked to the taskbar feed."},"impact":{"zh-TW":"無任何副作用，釋放背景記憶體。","zh-CN":"无副作用，释放后台内存。","en-US":"No impact on system stability."}},{"packageName":"Microsoft.BingFinance","publisher":"Microsoft Corporation","ramImpactMb":36,"recommendation":"strongly_recommend","displayName":{"zh-TW":"MSN 財經","zh-CN":"MSN 财经","en-US":"MSN Money"},"description":{"zh-TW":"股票與財經新聞推播應用程式。","zh-CN":"股票与财经新闻推送应用。","en-US":"Preinstalled finance news and stock ticker app."},"impact":{"zh-TW":"安全卸載，無系統影響。","zh-CN":"安全卸载，无系统影响。","en-US":"Safe to remove completely."}},{"packageName":"Microsoft.BingSports","publisher":"Microsoft Corporation","ramImpactMb":34,"recommendation":"strongly_recommend","displayName":{"zh-TW":"MSN 體育","zh-CN":"MSN 体育","en-US":"MSN Sports"},"description":{"zh-TW":"體育賽事比分與新聞背景推播。","zh-CN":"体育赛事比分与新闻后台推送。","en-US":"Sports scores and news updates app."},"impact":{"zh-TW":"安全卸載，無系統影響。","zh-CN":"安全卸载，无系统影响。","en-US":"Safe to remove completely."}},{"packageName":"Microsoft.GetHelp","publisher":"Microsoft Corporation","ramImpactMb":55,"recommendation":"strongly_recommend","displayName":{"zh-TW":"取得協助","zh-CN":"获取帮助","en-US":"Get Help"},"description":{"zh-TW":"微軟線上客服疑難排解視窗，對進階使用者實用性低。","zh-CN":"微软在线客服疑难解答窗口，实用性较低。","en-US":"Microsoft virtual support agent and troubleshooting wizard."},"impact":{"zh-TW":"可安全卸載，不影響本機控制面板功能。","zh-CN":"可安全卸载，不影响本地系统功能。","en-US":"Safe to remove; Settings troubleshooting remains intact."}},{"packageName":"Microsoft.Getstarted","publisher":"Microsoft Corporation","ramImpactMb":38,"recommendation":"strongly_recommend","displayName":{"zh-TW":"秘訣 (Tips)","zh-CN":"提示 (Tips)","en-US":"Microsoft Tips"},"description":{"zh-TW":"Windows 使用教學與推廣廣告通知程式。","zh-CN":"Windows 使用教学与推广通知程序。","en-US":"Onboarding tips and promotional Windows feature prompts."},"impact":{"zh-TW":"可安全卸載，減少系統教學彈窗。","zh-CN":"可安全卸载，减少推广弹窗。","en-US":"Safe to remove; cuts unsolicited tips notifications."}},{"packageName":"Microsoft.MicrosoftSolitaireCollection","publisher":"Microsoft Corporation","ramImpactMb":92,"recommendation":"strongly_recommend","displayName":{"zh-TW":"接龍合集","zh-CN":"纸牌合集","en-US":"Solitaire Collection"},"description":{"zh-TW":"含內購廣告的預裝休閒卡牌遊戲，佔用約 150MB 空間。","zh-CN":"含内购广告的预装纸牌游戏。","en-US":"Ad-supported preinstalled card game bundle."},"impact":{"zh-TW":"可安全卸載並釋放空間。","zh-CN":"可安全卸载并释放空间。","en-US":"Safe to remove; reclaims disk space."}},{"packageName":"Microsoft.MicrosoftOfficeHub","publisher":"Microsoft Corporation","ramImpactMb":68,"recommendation":"strongly_recommend","displayName":{"zh-TW":"Microsoft 365 (推廣入口)","zh-CN":"Microsoft 365 (推广)","en-US":"Microsoft 365 Hub"},"description":{"zh-TW":"導向網頁版 Office 與訂閱廣告的啟動殼，非完整桌面版 Office。","zh-CN":"指向网页版 Office 的订阅推广启动器，非本地 Office。","en-US":"Web launcher stub promoting Microsoft 365 subscriptions."},"impact":{"zh-TW":"不影響已安裝的獨立桌面版 Word / Excel / PowerPoint。","zh-CN":"不影响已安装的独立桌面版 Office。","en-US":"Does not affect standalone desktop Word/Excel/PowerPoint."}},{"packageName":"Microsoft.WindowsFeedbackHub","publisher":"Microsoft Corporation","ramImpactMb":46,"recommendation":"strongly_recommend","displayName":{"zh-TW":"意見反應中樞","zh-CN":"反馈中心","en-US":"Feedback Hub"},"description":{"zh-TW":"向微軟回報問題與遙測建議的預裝工具。","zh-CN":"向微软提交问题反馈与诊断建议的工具。","en-US":"Diagnostics and user feedback submission app."},"impact":{"zh-TW":"安全卸載，降低遙測互動。","zh-CN":"安全卸载，降低遥测交互。","en-US":"Safe to remove."}},{"packageName":"Microsoft.People","publisher":"Microsoft Corporation","ramImpactMb":28,"recommendation":"strongly_recommend","displayName":{"zh-TW":"連絡人","zh-CN":"人脉","en-US":"Microsoft People"},"description":{"zh-TW":"同步 Outlook / Exchange 聯絡人清單的舊版 UWP 程式。","zh-CN":"同步联系人的旧版 UWP 应用。","en-US":"Legacy contact hub synced with Microsoft accounts."},"impact":{"zh-TW":"安全卸載。","zh-CN":"安全卸载。","en-US":"Safe to remove."}},{"packageName":"Microsoft.YourPhone","publisher":"Microsoft Corporation","ramImpactMb":118,"recommendation":"strongly_recommend","displayName":{"zh-TW":"手機連結 (Phone Link)","zh-CN":"手机连接 (Phone Link)","en-US":"Phone Link"},"description":{"zh-TW":"常駐背景同步手機簡訊與通知，耗用超過 100MB 記憶體。","zh-CN":"后台常驻同步手机短信与通知，占用较高内存。","en-US":"Background Android/iOS companion app consuming substantial idle RAM."},"impact":{"zh-TW":"若無手機連線需求強烈建議卸載，可明顯釋放記憶體。","zh-CN":"若无手机互联需求强烈建议卸载。","en-US":"Strongly recommended to remove if you do not pair your phone."}},{"packageName":"Microsoft.549981C3F5F10","publisher":"Microsoft Corporation","ramImpactMb":62,"recommendation":"strongly_recommend","displayName":{"zh-TW":"Cortana 語音助理","zh-CN":"Cortana 语音助手","en-US":"Cortana"},"description":{"zh-TW":"已停止服務的舊版語音助理套件。","zh-CN":"已停止服务的旧版语音助手。","en-US":"Deprecated voice assistant app retired by Microsoft."},"impact":{"zh-TW":"強烈建議卸載。","zh-CN":"强烈建议卸载。","en-US":"Safe and recommended to remove."}},{"packageName":"Microsoft.WindowsMaps","publisher":"Microsoft Corporation","ramImpactMb":54,"recommendation":"strongly_recommend","displayName":{"zh-TW":"Windows 地圖","zh-CN":"Windows 地图","en-US":"Windows Maps"},"description":{"zh-TW":"離線地圖檢視程式，桌機使用者幾乎不會開啟。","zh-CN":"离线地图应用，桌面端极少使用。","en-US":"Preinstalled offline maps viewer."},"impact":{"zh-TW":"安全卸載。","zh-CN":"安全卸载。","en-US":"Safe to remove."}},{"packageName":"Microsoft.MixedReality.Portal","publisher":"Microsoft Corporation","ramImpactMb":60,"recommendation":"strongly_recommend","displayName":{"zh-TW":"混合實境入口","zh-CN":"混合现实门户","en-US":"Mixed Reality Portal"},"description":{"zh-TW":"Windows Mixed Reality VR 頭盔入口（已停止維護）。","zh-CN":"VR 头显入口应用（已停止维护）。","en-US":"Deprecated Windows Mixed Reality VR portal."},"impact":{"zh-TW":"無 VR 裝置可安全卸載。","zh-CN":"无 VR 设备可安全卸载。","en-US":"Safe to remove without a WMR headset."}},{"packageName":"Microsoft.ZuneVideo","publisher":"Microsoft Corporation","ramImpactMb":44,"recommendation":"strongly_recommend","displayName":{"zh-TW":"電影與電視","zh-CN":"电影和电视","en-US":"Movies & TV"},"description":{"zh-TW":"微軟影片商店播放器，已被新版 Media Player 或 VLC/MPV 取代。","zh-CN":"微软视频播放器，通常被 VLC / PotPlayer 取代。","en-US":"Legacy video storefront and playback app."},"impact":{"zh-TW":"使用其他播放器者可安全卸載。","zh-CN":"使用第三方播放器可安全卸载。","en-US":"Safe to remove if using VLC or mpv."}},{"packageName":"Clipchamp.Clipchamp","publisher":"Microsoft Corporation","ramImpactMb":86,"recommendation":"strongly_recommend","displayName":{"zh-TW":"Clipchamp 影片編輯器","zh-CN":"Clipchamp 视频剪辑","en-US":"Clipchamp Video Editor"},"description":{"zh-TW":"Windows 11 預裝的網頁封裝剪輯軟體，體積肥大且需登入帳號。","zh-CN":"Windows 11 预装网页封装剪辑软件，体积较大。","en-US":"Cloud-linked video editor bundled with Windows 11."},"impact":{"zh-TW":"安全卸載並釋放磁碟空間。","zh-CN":"安全卸载并释放空间。","en-US":"Safe to remove."}},{"packageName":"Microsoft.Todos","publisher":"Microsoft Corporation","ramImpactMb":40,"recommendation":"optional","displayName":{"zh-TW":"Microsoft To Do","zh-CN":"Microsoft To Do","en-US":"Microsoft To Do"},"description":{"zh-TW":"雲端待辦事項清單工具。","zh-CN":"云端待办事项工具。","en-US":"Cloud-synced task and reminder list app."},"impact":{"zh-TW":"不使用 Microsoft 待辦清單即可安全卸載。","zh-CN":"不用即可安全卸载。","en-US":"Optional removal."}},{"packageName":"Microsoft.WindowsAlarms","publisher":"Microsoft Corporation","ramImpactMb":26,"recommendation":"optional","displayName":{"zh-TW":"時鐘 (鬧鐘與計時器)","zh-CN":"时钟 (闹钟)","en-US":"Windows Clock"},"description":{"zh-TW":"鬧鐘、計時器、碼表與專注時段工具。","zh-CN":"闹钟、计时器与专注时段工具。","en-US":"Alarms, timers, stopwatch, and focus sessions."},"impact":{"zh-TW":"不影響系統右下角系統時鐘顯示。","zh-CN":"不影响任务栏系统时钟。","en-US":"Does not affect the taskbar system clock."}},{"packageName":"Microsoft.WindowsSoundRecorder","publisher":"Microsoft Corporation","ramImpactMb":24,"recommendation":"optional","displayName":{"zh-TW":"錄音機","zh-CN":"录音机","en-US":"Sound Recorder"},"description":{"zh-TW":"簡易麥克風錄音應用程式。","zh-CN":"简易麦克风录音应用。","en-US":"Basic audio recording utility."},"impact":{"zh-TW":"安全卸載，不影響麥克風驅動。","zh-CN":"安全卸载，不影响麦克风驱动。","en-US":"Safe to remove; microphone drivers stay intact."}},{"packageName":"Microsoft.MicrosoftStickyNotes","publisher":"Microsoft Corporation","ramImpactMb":45,"recommendation":"optional","displayName":{"zh-TW":"自黏便箋","zh-CN":"便笺","en-US":"Sticky Notes"},"description":{"zh-TW":"桌面便利貼筆記軟體。","zh-CN":"桌面便利贴笔记应用。","en-US":"Quick desktop sticky note tool."},"impact":{"zh-TW":"若無使用可卸載；有重要筆記請先備份。","zh-CN":"不用可卸载；若有笔记请先备份。","en-US":"Optional removal; back up saved notes first."}},{"packageName":"Microsoft.GamingApp","publisher":"Microsoft Corporation","ramImpactMb":124,"recommendation":"optional","displayName":{"zh-TW":"Xbox 應用程式","zh-CN":"Xbox 应用","en-US":"Xbox App"},"description":{"zh-TW":"Xbox Game Pass 與商店遊戲啟動平台。","zh-CN":"Xbox Game Pass 与商店游戏平台。","en-US":"Xbox PC Game Pass launcher and social client."},"impact":{"zh-TW":"不訂閱 Game Pass 者可卸載以減少背景程序。","zh-CN":"非 Xbox 玩家可卸载以减少后台进程。","en-US":"Optional; remove if you only use Steam/Epic."}},{"packageName":"Microsoft.XboxGamingOverlay","publisher":"Microsoft Corporation","ramImpactMb":74,"recommendation":"optional","displayName":{"zh-TW":"Xbox Game Bar","zh-CN":"Xbox Game Bar","en-US":"Xbox Game Bar"},"description":{"zh-TW":"Win+G 遊戲錄影與浮動效能監控列。","zh-CN":"Win+G 游戏录屏与悬浮监控栏。","en-US":"Win+G gaming overlay, capture, and widget bar."},"impact":{"zh-TW":"卸載可降低遊戲畫面延遲；少數雙核 CPU 排程軟體可能需保留。","zh-CN":"卸载可降低游戏延迟。","en-US":"Optional; may lower overlay overhead in fullscreen games."}},{"packageName":"Microsoft.Paint","publisher":"Microsoft Corporation","ramImpactMb":32,"recommendation":"optional","displayName":{"zh-TW":"小畫家","zh-CN":"画图","en-US":"Microsoft Paint"},"description":{"zh-TW":"Windows 內建簡易點陣圖編輯器。","zh-CN":"Windows 内置简易位图编辑器。","en-US":"Built-in raster image editor."},"impact":{"zh-TW":"可依個人需求保留或卸載。","zh-CN":"按个人需求保留或卸载。","en-US":"Optional; keep if you edit quick screenshots."}},{"packageName":"Microsoft.ScreenSketch","publisher":"Microsoft Corporation","ramImpactMb":38,"recommendation":"keep","displayName":{"zh-TW":"剪取工具","zh-CN":"截图工具","en-US":"Snipping Tool"},"description":{"zh-TW":"支援 Win+Shift+S 快捷鍵的螢幕截圖與標註工具。","zh-CN":"支持 Win+Shift+S 的截图与标注工具。","en-US":"Powers Win+Shift+S screen captures and annotations."},"impact":{"zh-TW":"建議保留，日常截圖非常便利。","zh-CN":"建议保留，日常截图非常方便。","en-US":"Recommended to keep installed."}},{"packageName":"Microsoft.WindowsCalculator","publisher":"Microsoft Corporation","ramImpactMb":20,"recommendation":"keep","displayName":{"zh-TW":"小算盤","zh-CN":"计算器","en-US":"Calculator"},"description":{"zh-TW":"輕量級標準、科學與程式設計師計算機。","zh-CN":"轻量级标准与科学计算器。","en-US":"Lightweight standard, scientific, and programmer calculator."},"impact":{"zh-TW":"極低資源佔用，建議保留。","zh-CN":"极低资源占用，建议保留。","en-US":"Tiny footprint; keep installed."}},{"packageName":"Microsoft.WindowsNotepad","publisher":"Microsoft Corporation","ramImpactMb":22,"recommendation":"keep","displayName":{"zh-TW":"記事本","zh-CN":"记事本","en-US":"Notepad"},"description":{"zh-TW":"系統預設純文字編輯器。","zh-CN":"系统默认纯文本编辑器。","en-US":"Default plain-text editor."},"impact":{"zh-TW":"建議保留。","zh-CN":"建议保留。","en-US":"Keep installed."}},{"packageName":"Microsoft.WindowsTerminal","publisher":"Microsoft Corporation","ramImpactMb":58,"recommendation":"keep","displayName":{"zh-TW":"Windows 終端機","zh-CN":"Windows 终端","en-US":"Windows Terminal"},"description":{"zh-TW":"現代多分頁命令列主機，支援 PowerShell 與 CMD。","zh-CN":"现代多标签命令行终端，支持 PowerShell 与 CMD。","en-US":"Modern tabbed terminal host for PowerShell and Command Prompt."},"impact":{"zh-TW":"強烈建議保留，開發與管理系統必備。","zh-CN":"强烈建议保留，系统管理必备。","en-US":"Recommended to keep for administration."}},{"packageName":"Microsoft.WindowsStore","publisher":"Microsoft Corporation","ramImpactMb":66,"recommendation":"keep","displayName":{"zh-TW":"Microsoft Store","zh-CN":"Microsoft Store","en-US":"Microsoft Store"},"description":{"zh-TW":"官方應用程式商店，負責更新 UWP 套件與還原部分內建工具。","zh-CN":"官方应用商店，负责更新 UWP 包与还原内置工具。","en-US":"Official store required for updating built-in packages and drivers."},"impact":{"zh-TW":"不建議卸載。移除後將無法透過商店重新安裝應用程式。","zh-CN":"不建议卸载。移除后无法从商店重装应用。","en-US":"Keep installed to update and reinstall store apps."}}]
'@ | ConvertFrom-Json

$script:CoreComponentsKb = @'
[{"id":"ie","registryBlock":"DISM Feature: Internet-Explorer-Optional-amd64 (Disabled)","uninstallCommand":"dism /online /Disable-Feature /FeatureName:Internet-Explorer-Optional-amd64 /Remove /NoRestart","restoreCommand":"dism /online /Enable-Feature /FeatureName:Internet-Explorer-Optional-amd64 /NoRestart","label":{"zh-TW":"IE 舊版瀏覽器","zh-CN":"IE 旧版浏览器","en-US":"Legacy Internet Explorer","ar-SA":"متصفح IE القديم"},"description":{"zh-TW":"已停止維護的舊版 Internet Explorer 11 功能模組，移除後可降低漏洞攻擊面並清除排程與殘留目錄。","zh-CN":"已停止维护的旧版 IE 11 功能模块，移除可降低漏洞风险并清理残留目录。","en-US":"Deprecated Internet Explorer 11 optional feature. Removal trims legacy attack surface and leftover files."},"impact":{"zh-TW":"現代網站皆不再支援 IE；若企業內網需使用 IE 模式，可隨時於還原視窗勾選啟用。","zh-CN":"现代网站不再支持 IE；若内网有需求可随时勾选恢复。","en-US":"Modern websites do not require IE. Only legacy enterprise ActiveX apps may be affected."},"recommendation":"strongly_recommend"},{"id":"edge","registryBlock":"HKLM\\SOFTWARE\\Microsoft\\EdgeUpdate\\DoNotUpdateToEdgeWithChromium = 1","uninstallCommand":"setup.exe --uninstall --system-level --verbose-logging --force-uninstall","restoreCommand":"winget install --id Microsoft.Edge -e --accept-package-agreements --accept-source-agreements","label":{"zh-TW":"Microsoft Edge","zh-CN":"Microsoft Edge","en-US":"Microsoft Edge","ar-SA":"Microsoft Edge"},"description":{"zh-TW":"強制終止 msedge.exe 與更新程序，解除預裝封鎖並寫入 DoNotUpdateToEdgeWithChromium=1 防止自動重裝。","zh-CN":"强制结束 msedge.exe 与更新程序，卸载并写入 DoNotUpdateToEdgeWithChromium=1 防止重装。","en-US":"Terminates Edge processes, force-uninstalls system-level Edge, and sets DoNotUpdateToEdgeWithChromium=1."},"impact":{"zh-TW":"大幅釋放背景記憶體與磁碟空間。注意保留 WebView2 Runtime 即可確保多數桌面軟體正常運作。","zh-CN":"显著释放后台内存与磁盘空间。保留 WebView2 Runtime 可确保桌面软件正常。","en-US":"Frees significant RAM and disk space. Separate WebView2 apps stay unaffected."},"recommendation":"optional"},{"id":"onedrive","registryBlock":"HKLM\\SOFTWARE\\Policies\\Microsoft\\Windows\\OneDrive\\DisableFileSyncNGSC = 1","uninstallCommand":"OneDriveSetup.exe /uninstall","restoreCommand":"OneDriveSetup.exe (and System.IsPinnedToNameSpaceTree = 1)","label":{"zh-TW":"OneDrive 雲端硬碟","zh-CN":"OneDrive 云端硬盘","en-US":"Microsoft OneDrive","ar-SA":"OneDrive"},"description":{"zh-TW":"強制結束 OneDrive.exe、解除安裝、隱藏檔案總管左側導覽圖示並寫入 DisableFileSyncNGSC=1 防止復發。","zh-CN":"强制结束 OneDrive.exe、卸载、隐藏资源管理器图标并写入 DisableFileSyncNGSC=1。","en-US":"Kills OneDrive, uninstalls client, unpins Explorer sidebar icon, and blocks sync policy."},"impact":{"zh-TW":"避免系統自動將桌面與文件搬移至雲端空間，降低背景 I/O 與網路頻寬消耗。","zh-CN":"防止桌面与文档被自动上传云端，减少后台读写与带宽占用。","en-US":"Stops unexpected cloud folder redirection and lowers background disk/network usage."},"recommendation":"strongly_recommend"},{"id":"firewall","registryBlock":"HKLM\\SOFTWARE\\Policies\\Microsoft\\WindowsFirewall\\EnableFirewall = 0 & mpssvc Start=4","uninstallCommand":"netsh advfirewall set allprofiles state off && sc config mpssvc start= disabled","restoreCommand":"sc config mpssvc start= auto && netsh advfirewall set allprofiles state on","label":{"zh-TW":"Windows 內建防火牆","zh-CN":"Windows 内置防火墙","en-US":"Windows Defender Firewall","ar-SA":"جدار حماية Windows"},"description":{"zh-TW":"關閉所有設定檔防火牆、奪權停用 mpssvc 服務 (Start=4) 並寫入 EnableFirewall=0 群組原則。","zh-CN":"关闭所有配置文件防火墙、夺权禁用 mpssvc (Start=4) 并写入 EnableFirewall=0。","en-US":"Disables all firewall profiles, takes ownership of mpssvc (Start=4), and disables via policy."},"impact":{"zh-TW":"高風險操作：除非已安裝第三方防火牆，否則電腦將暴露於區域網路與網際網路攻擊之下。","zh-CN":"高风险操作：除非已安装第三方防火墙，否则将降低网络安全性。","en-US":"High risk: only disable when using a dedicated third-party firewall."},"recommendation":"keep"}]
'@ | ConvertFrom-Json

$script:ServicesKbMap = @{}
foreach ($item in $script:ServicesKbList) { $script:ServicesKbMap[$item.name.ToLower()] = $item }

$script:AppsKbMap = @{}
foreach ($item in $script:AppsKbList) { $script:AppsKbMap[$item.packageName.ToLower()] = $item }

$script:CoreKbMap = @{}
foreach ($item in $script:CoreComponentsKb) { $script:CoreKbMap[$item.id.ToLower()] = $item }

# --- Build O(1) Language Meta Map ---
$script:LangMetaMap = @{}
foreach ($lang in $script:I18nData.languages) {
    $script:LangMetaMap[$lang.code.ToLower()] = $lang
}

# --- Language Detection & Global Fallback Lookup Helpers (All Countries) ---
function Detect-SystemLanguage {
    $cultureName = [System.Globalization.CultureInfo]::CurrentUICulture.Name
    if ($cultureName) {
        $lower = $cultureName.ToLower()
        if ($script:LangMetaMap.ContainsKey($lower)) { return $script:LangMetaMap[$lower].code }
        if ($lower.StartsWith('zh-tw') -or $lower.StartsWith('zh-hk') -or $lower.StartsWith('zh-mo') -or $lower.StartsWith('zh-hant')) { return 'zh-TW' }
        if ($lower.StartsWith('zh')) { return 'zh-CN' }
        $primary = ($lower -split '-')[0]
        foreach ($lang in $script:I18nData.languages) {
            if (($lang.code.ToLower() -split '-')[0] -eq $primary) { return $lang.code }
        }
    }
    return 'en-US'
}

$script:CurrentLang = Detect-SystemLanguage
$script:CurrentMode = 'all'
$script:SelectedCoreId = $null
$script:AllServices = New-Object System.Collections.ArrayList
$script:AllApps = New-Object System.Collections.ArrayList
$script:ServiceViewRows = New-Object 'System.Collections.Generic.List[object]'
$script:AppViewRows = New-Object 'System.Collections.Generic.List[object]'
$script:SuppressSelectionEvent = $false
$script:RemovedRecordsCount = -1
$script:CoreState = @{ ie = $false; edge = $false; onedrive = $false; firewall = $false }
$script:PendingReboot = $false

function Get-UiText {
    param([string]$Key)
    $lang = $script:CurrentLang
    $lower = $lang.ToLower()
    $meta = $script:LangMetaMap[$lower]
    $fb = if ($meta) { Get-PropVal $meta 'fallback' $null } else { $null }
    $primary = ($lower -split '-')[0]

    # 1. Exact full dictionary
    $dict = Get-PropVal $script:I18nData.strings $lang $null
    if ($null -ne $dict) {
        $val = Get-PropVal $dict $Key $null
        if ($null -ne $val -and [string]$val -ne '') { return [string]$val }
    }
    # 2. Exact patch dictionary
    $patch = Get-PropVal $script:I18nData.patches $lang $null
    if ($null -ne $patch) {
        $val = Get-PropVal $patch $Key $null
        if ($null -ne $val -and [string]$val -ne '') { return [string]$val }
    }
    # 3. Regional parent fallback (e.g. zh-HK -> zh-TW, fr-CA -> fr-FR, ar-EG -> ar-SA)
    if ($fb) {
        $fbDict = Get-PropVal $script:I18nData.strings $fb $null
        if ($null -ne $fbDict) {
            $val = Get-PropVal $fbDict $Key $null
            if ($null -ne $val -and [string]$val -ne '') { return [string]$val }
        }
        $fbPatch = Get-PropVal $script:I18nData.patches $fb $null
        if ($null -ne $fbPatch) {
            $val = Get-PropVal $fbPatch $Key $null
            if ($null -ne $val -and [string]$val -ne '') { return [string]$val }
        }
    }
    # 4. Primary 2-letter language prefix fallback
    foreach ($p in $script:I18nData.strings.PSObject.Properties) {
        if ($p.Name.ToLower().StartsWith("$primary-")) {
            $val = Get-PropVal $p.Value $Key $null
            if ($null -ne $val -and [string]$val -ne '') { return [string]$val }
        }
    }
    foreach ($p in $script:I18nData.patches.PSObject.Properties) {
        if ($p.Name.ToLower().StartsWith("$primary-")) {
            $val = Get-PropVal $p.Value $Key $null
            if ($null -ne $val -and [string]$val -ne '') { return [string]$val }
        }
    }
    # 5. Global English fallback
    $enDict = Get-PropVal $script:I18nData.strings 'en-US' $null
    $enVal = Get-PropVal $enDict $Key $null
    if ($null -ne $enVal) { return [string]$enVal }
    return $Key
}

function Get-LocalizedObjText {
    param($Obj)
    if ($null -eq $Obj) { return '' }
    $v = Get-PropVal $Obj $script:CurrentLang $null
    if ($null -ne $v -and [string]$v -ne '') { return [string]$v }
    $lower = $script:CurrentLang.ToLower()
    $meta = $script:LangMetaMap[$lower]
    $fb = if ($meta) { Get-PropVal $meta 'fallback' $null } else { $null }
    if ($fb) {
        $fv = Get-PropVal $Obj $fb $null
        if ($null -ne $fv -and [string]$fv -ne '') { return [string]$fv }
    }
    $primary = ($lower -split '-')[0]
    foreach ($p in $Obj.PSObject.Properties) {
        if ($p.Name.ToLower().StartsWith("$primary-") -and $null -ne $p.Value -and [string]$p.Value -ne '') {
            return [string]$p.Value
        }
    }
    $en = Get-PropVal $Obj 'en-US' $null
    if ($null -ne $en -and [string]$en -ne '') { return [string]$en }
    $tw = Get-PropVal $Obj 'zh-TW' $null
    if ($null -ne $tw -and [string]$tw -ne '') { return [string]$tw }
    return ''
}

function Test-IsRtlLang {
    $lower = $script:CurrentLang.ToLower()
    $meta = $script:LangMetaMap[$lower]
    if ($null -ne $meta) { return [bool]$meta.rtl }
    $primary = ($lower -split '-')[0]
    foreach ($rp in $script:I18nData.rtlPrefixes) {
        if ($rp -eq $primary) { return $true }
    }
    return $false
}

function Get-StartLabel {
    param([int]$Code)
    switch ($Code) {
        0 { return Get-UiText 'start0' }
        1 { return Get-UiText 'start1' }
        2 { return Get-UiText 'start2' }
        3 { return Get-UiText 'start3' }
        4 { return Get-UiText 'start4' }
        default { return [string]$Code }
    }
}

function Get-CategoryLabel {
    param([string]$Cat)
    switch ($Cat) {
        'core'      { return Get-UiText 'catCore' }
        'driver'    { return Get-UiText 'catDriver' }
        'protected' { return Get-UiText 'catProtected' }
        default     { return Get-UiText 'catNormal' }
    }
}

# --- Track B: %ProgramData%\ServiceStudio_Uninstalled.json Helpers ---
function Load-UninstalledRecords {
    if (-not (Test-Path $script:UninstalledLogPath)) { return @() }
    try {
        $raw = Get-Content -Path $script:UninstalledLogPath -Raw -Encoding UTF8
        if ([string]::IsNullOrWhiteSpace($raw)) { return @() }
        $parsed = $raw | ConvertFrom-Json
        if ($parsed -is [System.Array]) { return @($parsed) }
        return @($parsed)
    } catch { return @() }
}

function Save-UninstalledRecords {
    param([array]$Records)
    try {
        $dir = Split-Path -Parent $script:UninstalledLogPath
        if (-not (Test-Path $dir)) { New-Item -Path $dir -ItemType Directory -Force | Out-Null }
        $json = ConvertTo-Json -InputObject @($Records) -Depth 6
        $utf8NoBom = New-Object System.Text.UTF8Encoding($false)
        [System.IO.File]::WriteAllText($script:UninstalledLogPath, $json, $utf8NoBom)
        $script:RemovedRecordsCount = @($Records).Count
    } catch { }
}

function Add-UninstalledRecord {
    param([string]$Kind, [string]$Id, [string]$Name, [string]$PackageFullName, [string]$OriginalPath)
    $list = New-Object System.Collections.ArrayList
    foreach ($r in (Load-UninstalledRecords)) {
        if (-not ($r.kind -eq $Kind -and $r.id -eq $Id)) { [void]$list.Add($r) }
    }
    [void]$list.Add([PSCustomObject]@{
        id              = $Id
        kind            = $Kind
        name            = $Name
        packageFullName = $PackageFullName
        originalPath    = $OriginalPath
        removedAt       = (Get-Date).ToString('o')
    })
    Save-UninstalledRecords -Records $list.ToArray()
}

function Remove-UninstalledRecord {
    param([string]$Kind, [string]$Id)
    $list = @((Load-UninstalledRecords) | Where-Object { -not ($_.kind -eq $Kind -and $_.id -eq $Id) })
    Save-UninstalledRecords -Records $list
}

# --- Fast UI message pump so window stays responsive during live SCM waits ---
function Invoke-UiPump {
    try {
        $frame = New-Object System.Windows.Threading.DispatcherFrame
        $cb = [System.Windows.Threading.DispatcherOperationCallback]{ param($f) $f.Continue = $false; return $null }
        [System.Windows.Threading.Dispatcher]::CurrentDispatcher.BeginInvoke([System.Windows.Threading.DispatcherPriority]::Background, $cb, $frame) | Out-Null
        [System.Windows.Threading.Dispatcher]::PushFrame($frame)
    } catch { }
}

# --- Read actual Start DWORD directly via .NET Registry (50x faster than HKLM:\ provider) ---
function Get-ServiceActualStart {
    param([string]$ServiceName)
    try {
        $rk = [Microsoft.Win32.Registry]::LocalMachine.OpenSubKey("SYSTEM\CurrentControlSet\Services\$ServiceName", $false)
        if ($null -eq $rk) { return $null }
        try {
            $val = $rk.GetValue('Start', $null)
            if ($null -eq $val) { return $null }
            return [int]$val
        } finally {
            $rk.Close()
        }
    } catch {
        return $null
    }
}

# --- Persistent Anti-Restart Lock State & Watchdog Suppression Engine ---
$script:LockStateMap = @{}
$script:CachedTaskNames = $null

$script:ServiceWatchdogs = @{
    'wuauserv' = @{
        tasks    = @('\Microsoft\Windows\WindowsUpdate\', '\Microsoft\Windows\UpdateOrchestrator\', '\Microsoft\Windows\WaaSMedic\', '\Microsoft\Windows\InstallService\')
        policies = @(@{ path = 'SOFTWARE\Policies\Microsoft\Windows\WindowsUpdate\AU'; name = 'NoAutoUpdate'; value = 1 })
    }
    'usosvc' = @{
        tasks    = @('\Microsoft\Windows\UpdateOrchestrator\', '\Microsoft\Windows\WindowsUpdate\', '\Microsoft\Windows\WaaSMedic\')
        policies = @(@{ path = 'SOFTWARE\Policies\Microsoft\Windows\WindowsUpdate\AU'; name = 'NoAutoUpdate'; value = 1 })
    }
    'waasmedicsvc' = @{
        tasks    = @('\Microsoft\Windows\WaaSMedic\', '\Microsoft\Windows\UpdateOrchestrator\')
        policies = @(@{ path = 'SOFTWARE\Policies\Microsoft\Windows\WindowsUpdate\AU'; name = 'NoAutoUpdate'; value = 1 })
    }
    'dosvc' = @{
        tasks    = @('\Microsoft\Windows\UpdateOrchestrator\', '\Microsoft\Windows\WindowsUpdate\')
        policies = @(@{ path = 'SOFTWARE\Policies\Microsoft\Windows\DeliveryOptimization'; name = 'DODownloadMode'; value = 99 })
    }
    'diagtrack' = @{
        tasks    = @('\Microsoft\Windows\Customer Experience Improvement Program\', '\Microsoft\Windows\Application Experience\Microsoft Compatibility Appraiser', '\Microsoft\Windows\Application Experience\ProgramDataUpdater', '\Microsoft\Windows\Autochk\Proxy')
        policies = @(@{ path = 'SOFTWARE\Policies\Microsoft\Windows\DataCollection'; name = 'AllowTelemetry'; value = 0 })
    }
    'dmwappushservice' = @{
        tasks    = @('\Microsoft\Windows\Customer Experience Improvement Program\')
        policies = @(@{ path = 'SOFTWARE\Policies\Microsoft\Windows\DataCollection'; name = 'AllowTelemetry'; value = 0 })
    }
    'edgeupdate' = @{
        tasks    = @('MicrosoftEdgeUpdateTask')
        policies = @(@{ path = 'SOFTWARE\Microsoft\EdgeUpdate'; name = 'DoNotUpdateToEdgeWithChromium'; value = 1 })
    }
    'edgeupdatem' = @{
        tasks    = @('MicrosoftEdgeUpdateTask')
        policies = @(@{ path = 'SOFTWARE\Microsoft\EdgeUpdate'; name = 'DoNotUpdateToEdgeWithChromium'; value = 1 })
    }
    'microsoftedgeelevationservice' = @{
        tasks    = @('MicrosoftEdgeUpdateTask')
        policies = @(@{ path = 'SOFTWARE\Microsoft\EdgeUpdate'; name = 'DoNotUpdateToEdgeWithChromium'; value = 1 })
    }
    'mpssvc' = @{
        tasks    = @()
        policies = @(
            @{ path = 'SYSTEM\CurrentControlSet\Services\SharedAccess\Parameters\FirewallPolicy\DomainProfile'; name = 'EnableFirewall'; value = 0 },
            @{ path = 'SYSTEM\CurrentControlSet\Services\SharedAccess\Parameters\FirewallPolicy\StandardProfile'; name = 'EnableFirewall'; value = 0 },
            @{ path = 'SYSTEM\CurrentControlSet\Services\SharedAccess\Parameters\FirewallPolicy\PublicProfile'; name = 'EnableFirewall'; value = 0 },
            @{ path = 'SOFTWARE\Policies\Microsoft\WindowsFirewall\DomainProfile'; name = 'EnableFirewall'; value = 0 },
            @{ path = 'SOFTWARE\Policies\Microsoft\WindowsFirewall\StandardProfile'; name = 'EnableFirewall'; value = 0 },
            @{ path = 'SOFTWARE\Policies\Microsoft\WindowsFirewall\PublicProfile'; name = 'EnableFirewall'; value = 0 }
        )
    }
    'windefend' = @{
        tasks    = @('\Microsoft\Windows\Windows Defender\')
        policies = @(
            @{ path = 'SOFTWARE\Policies\Microsoft\Windows Defender'; name = 'DisableAntiSpyware'; value = 1 },
            @{ path = 'SOFTWARE\Policies\Microsoft\Windows Defender\Real-Time Protection'; name = 'DisableRealtimeMonitoring'; value = 1 }
        )
    }
    'wdnissvc' = @{
        tasks    = @('\Microsoft\Windows\Windows Defender\')
        policies = @(@{ path = 'SOFTWARE\Policies\Microsoft\Windows Defender\Real-Time Protection'; name = 'DisableRealtimeMonitoring'; value = 1 })
    }
    'wersvc' = @{
        tasks    = @('\Microsoft\Windows\Windows Error Reporting\')
        policies = @(@{ path = 'SOFTWARE\Microsoft\Windows\Windows Error Reporting'; name = 'Disabled'; value = 1 })
    }
    'mapsbroker' = @{
        tasks    = @('\Microsoft\Windows\Maps\')
        policies = @()
    }
    'retaildemo' = @{
        tasks    = @('\Microsoft\Windows\RetailDemo\')
        policies = @()
    }
}

function Load-LockState {
    $script:LockStateMap = @{}
    if (-not (Test-Path $script:LockStatePath)) { return }
    try {
        $raw = Get-Content -Path $script:LockStatePath -Raw -Encoding UTF8
        if ([string]::IsNullOrWhiteSpace($raw)) { return }
        $parsed = $raw | ConvertFrom-Json
        if ($null -eq $parsed) { return }
        $items = if ($parsed -is [System.Array]) { $parsed } else { @($parsed) }
        foreach ($it in $items) {
            if ($it -and $it.name) {
                $script:LockStateMap[$it.name.ToLower()] = $it
            }
        }
    } catch { }
}

function Save-LockState {
    try {
        $dir = Split-Path -Parent $script:LockStatePath
        if (-not (Test-Path $dir)) { New-Item -Path $dir -ItemType Directory -Force | Out-Null }
        $arr = @($script:LockStateMap.Values)
        $json = ConvertTo-Json -InputObject $arr -Depth 6
        $utf8NoBom = New-Object System.Text.UTF8Encoding($false)
        [System.IO.File]::WriteAllText($script:LockStatePath, $json, $utf8NoBom)
    } catch { }
}

function Get-AllScheduledTaskNames {
    param([switch]$ForceRefresh)
    if ($null -ne $script:CachedTaskNames -and -not $ForceRefresh) { return $script:CachedTaskNames }
    $list = New-Object System.Collections.ArrayList
    try {
        $lines = & schtasks.exe /Query /FO CSV /NH 2>$null
        foreach ($ln in $lines) {
            if ($ln -match '^"([^"]+)"') {
                $tn = $matches[1]
                if ($tn -and $tn -ne 'TaskName' -and ($tn.StartsWith('\') -or $tn.Contains('\'))) {
                    [void]$list.Add($tn)
                }
            }
        }
    } catch { }
    $script:CachedTaskNames = @($list | Select-Object -Unique)
    return $script:CachedTaskNames
}

function Get-SafeFileSlug {
    param([string]$Text)
    return ($Text -replace '[^a-zA-Z0-9_\-]', '_')
}

function Set-WatchdogTasksDisabled {
    param([string[]]$Patterns)
    $disabled = New-Object System.Collections.ArrayList
    if ($null -eq $Patterns -or $Patterns.Count -eq 0) { return @() }
    $tasks = Get-AllScheduledTaskNames
    foreach ($tn in $tasks) {
        $hit = $false
        foreach ($pat in $Patterns) {
            if ($pat -and ($tn.IndexOf($pat, [System.StringComparison]::OrdinalIgnoreCase) -ge 0)) {
                $hit = $true
                break
            }
        }
        if ($hit) {
            & schtasks.exe /Change /TN "$tn" /DISABLE >$null 2>&1
            if ($LASTEXITCODE -eq 0) { [void]$disabled.Add($tn) }
        }
    }
    return @($disabled)
}

function Get-ServiceTypeInt {
    param([string]$ServiceName)
    try {
        $rk = [Microsoft.Win32.Registry]::LocalMachine.OpenSubKey("SYSTEM\CurrentControlSet\Services\$ServiceName", $false)
        if ($null -eq $rk) { return 16 }
        try {
            $v = $rk.GetValue('Type', 16)
            return [int]$v
        } finally {
            $rk.Close()
        }
    } catch {
        return 16
    }
}

# --- Suppress ALL Windows Auto-Restart Mechanisms (Recovery, Triggers, StartOverride, DelayedAutostart, Watchdogs, Optional ACL Lock) ---
function Suppress-ServiceRestartMechanisms {
    param([string]$ServiceName, [bool]$ApplyAclLock = $false)
    $lKey = $ServiceName.ToLower()
    $svcSubKey = "SYSTEM\CurrentControlSet\Services\$ServiceName"
    $tokenOk = Ensure-TokenEngine

    if (-not (Test-Path $script:TriggerBackupDir)) {
        try { New-Item -Path $script:TriggerBackupDir -ItemType Directory -Force | Out-Null } catch { }
    }

    # Always unlock first before modifying registry subkeys/values
    if ($tokenOk) {
        [void][ServiceStudio.Security.TokenEngine]::UnlockServiceKey($ServiceName)
    }

    # Preserve clean original metadata only once
    $entry = $script:LockStateMap[$lKey]
    if ($null -eq $entry) {
        $origStart = Get-ServiceActualStart $ServiceName
        $origDelayed = $null
        $origFailFlag = $null
        $hasTrig = $false
        $hasOver = $false
        try {
            $rk = [Microsoft.Win32.Registry]::LocalMachine.OpenSubKey($svcSubKey, $false)
            if ($null -ne $rk) {
                $dVal = $rk.GetValue('DelayedAutostart', $null)
                if ($null -ne $dVal) { $origDelayed = [int]$dVal }
                $fVal = $rk.GetValue('FailureActionsOnNonCrashFailures', $null)
                if ($null -ne $fVal) { $origFailFlag = [int]$fVal }
                $tKey = $rk.OpenSubKey('TriggerInfo', $false)
                if ($null -ne $tKey) { $hasTrig = $true; $tKey.Close() }
                $oKey = $rk.OpenSubKey('StartOverride', $false)
                if ($null -ne $oKey) { $hasOver = $true; $oKey.Close() }
                $rk.Close()
            }
        } catch { }
        $entry = [PSCustomObject]@{
            name             = $ServiceName
            locked           = $false
            suppressed       = $false
            origStart        = $origStart
            origDelayed      = $origDelayed
            origFailureFlag  = $origFailFlag
            hadTriggerInfo   = $hasTrig
            hadStartOverride = $hasOver
            disabledTasks    = @()
            disabledPolicies = @()
        }
    }

    # 1. Clear SCM Failure / Recovery Actions so crashes or stops NEVER trigger auto-restart
    & sc.exe failure "$ServiceName" reset= 0 actions= "" >$null 2>&1
    & sc.exe failureflag "$ServiceName" 0 >$null 2>&1
    if ($tokenOk) {
        [void][ServiceStudio.Security.TokenEngine]::ForceDeleteRegistryValue($svcSubKey, 'FailureActions')
        [void][ServiceStudio.Security.TokenEngine]::ForceSetRegistryDword($svcSubKey, 'FailureActionsOnNonCrashFailures', 0)
        [void][ServiceStudio.Security.TokenEngine]::ForceSetRegistryDword($svcSubKey, 'DelayedAutostart', 0)
    }

    # 2. Backup & delete TriggerInfo (stops ETW/RPC/Network/Device auto-wake)
    $slug = Get-SafeFileSlug $ServiceName
    $trigPath = "$svcSubKey\TriggerInfo"
    $trigFile = Join-Path $script:TriggerBackupDir "$($slug)_TriggerInfo.reg"
    try {
        $chkT = [Microsoft.Win32.Registry]::LocalMachine.OpenSubKey($trigPath, $false)
        if ($null -ne $chkT) {
            $chkT.Close()
            if (-not (Test-Path $trigFile)) {
                & reg.exe export "HKLM\$trigPath" $trigFile /y >$null 2>&1
            }
            if ($tokenOk) {
                [void][ServiceStudio.Security.TokenEngine]::ForceDeleteSubKeyTree($trigPath)
            }
            & reg.exe delete "HKLM\$trigPath" /f >$null 2>&1
        }
    } catch { }

    # 3. Backup & delete StartOverride (stops Windows 10/11 service override resurrection)
    $overPath = "$svcSubKey\StartOverride"
    $overFile = Join-Path $script:TriggerBackupDir "$($slug)_StartOverride.reg"
    try {
        $chkO = [Microsoft.Win32.Registry]::LocalMachine.OpenSubKey($overPath, $false)
        if ($null -ne $chkO) {
            $chkO.Close()
            if (-not (Test-Path $overFile)) {
                & reg.exe export "HKLM\$overPath" $overFile /y >$null 2>&1
            }
            if ($tokenOk) {
                [void][ServiceStudio.Security.TokenEngine]::ForceDeleteSubKeyTree($overPath)
            }
            & reg.exe delete "HKLM\$overPath" /f >$null 2>&1
        }
    } catch { }

    # 4. Disable associated watchdog Scheduled Tasks & Settings Policy Locks
    $wd = $script:ServiceWatchdogs[$lKey]
    if ($null -ne $wd) {
        if ($wd.tasks -and $wd.tasks.Count -gt 0) {
            $newDisabled = @(Set-WatchdogTasksDisabled -Patterns $wd.tasks)
            $mergedTasks = New-Object System.Collections.ArrayList
            foreach ($t in @($entry.disabledTasks)) { if ($t) { [void]$mergedTasks.Add([string]$t) } }
            foreach ($t in $newDisabled) { if ($t -and -not $mergedTasks.Contains([string]$t)) { [void]$mergedTasks.Add([string]$t) } }
            $entry.disabledTasks = @($mergedTasks)
        }
        if ($wd.policies -and $wd.policies.Count -gt 0) {
            $polRecs = New-Object System.Collections.ArrayList
            foreach ($pr in @($entry.disabledPolicies)) { if ($pr) { [void]$polRecs.Add($pr) } }
            foreach ($pol in $wd.policies) {
                $already = @($polRecs | Where-Object { $_.path -eq $pol.path -and $_.name -eq $pol.name }).Count -gt 0
                if (-not $already) {
                    $hadVal = $false
                    $oldVal = $null
                    try {
                        $prk = [Microsoft.Win32.Registry]::LocalMachine.OpenSubKey($pol.path, $false)
                        if ($null -ne $prk) {
                            $pv = $prk.GetValue($pol.name, $null)
                            if ($null -ne $pv) { $hadVal = $true; $oldVal = [int]$pv }
                            $prk.Close()
                        }
                    } catch { }
                    [void]$polRecs.Add([PSCustomObject]@{ path = $pol.path; name = $pol.name; hadValue = $hadVal; oldValue = $oldVal })
                }
                if ($tokenOk) {
                    [void][ServiceStudio.Security.TokenEngine]::ForceSetRegistryDword($pol.path, $pol.name, [int]$pol.value)
                } else {
                    & reg.exe add "HKLM\$($pol.path)" /v $pol.name /t REG_DWORD /d ([int]$pol.value) /f >$null 2>&1
                }
            }
            $entry.disabledPolicies = @($polRecs)
        }
    }

    $entry.suppressed = $true
    if ($ApplyAclLock -and $tokenOk) {
        $lockedOk = [ServiceStudio.Security.TokenEngine]::LockServiceKeyReadOnly($ServiceName)
        $entry.locked = [bool]$lockedOk
    }
    $script:LockStateMap[$lKey] = $entry
    Save-LockState
}

# --- Cleanly Unlock Service Key & Restore Backed-up Triggers / Tasks / Policies ---
function Restore-ServiceRestartMechanisms {
    param([string]$ServiceName)
    $lKey = $ServiceName.ToLower()
    $svcSubKey = "SYSTEM\CurrentControlSet\Services\$ServiceName"
    $entry = $script:LockStateMap[$lKey]

    if ($script:TokenEngineReady -or ($null -ne $entry -and $entry.locked)) {
        if (Ensure-TokenEngine) {
            [void][ServiceStudio.Security.TokenEngine]::UnlockServiceKey($ServiceName)
        }
    }
    if ($null -eq $entry) { return }

    $slug = Get-SafeFileSlug $ServiceName
    $trigFile = Join-Path $script:TriggerBackupDir "$($slug)_TriggerInfo.reg"
    if (Test-Path $trigFile) {
        & reg.exe import $trigFile >$null 2>&1
    }
    $overFile = Join-Path $script:TriggerBackupDir "$($slug)_StartOverride.reg"
    if (Test-Path $overFile) {
        & reg.exe import $overFile >$null 2>&1
    }

    if ($null -ne $entry.origDelayed) {
        if ($script:TokenEngineReady) {
            [void][ServiceStudio.Security.TokenEngine]::ForceSetRegistryDword($svcSubKey, 'DelayedAutostart', [int]$entry.origDelayed)
        } else {
            & reg.exe add "HKLM\$svcSubKey" /v DelayedAutostart /t REG_DWORD /d ([int]$entry.origDelayed) /f >$null 2>&1
        }
    }
    if ($null -ne $entry.origFailureFlag) {
        if ($script:TokenEngineReady) {
            [void][ServiceStudio.Security.TokenEngine]::ForceSetRegistryDword($svcSubKey, 'FailureActionsOnNonCrashFailures', [int]$entry.origFailureFlag)
        } else {
            & reg.exe add "HKLM\$svcSubKey" /v FailureActionsOnNonCrashFailures /t REG_DWORD /d ([int]$entry.origFailureFlag) /f >$null 2>&1
        }
    }

    foreach ($tn in @($entry.disabledTasks)) {
        if ($tn) { & schtasks.exe /Change /TN "$tn" /ENABLE >$null 2>&1 }
    }
    foreach ($pr in @($entry.disabledPolicies)) {
        if ($null -eq $pr -or -not $pr.path -or -not $pr.name) { continue }
        if ($pr.hadValue) {
            if ($script:TokenEngineReady) {
                [void][ServiceStudio.Security.TokenEngine]::ForceSetRegistryDword($pr.path, $pr.name, [int]$pr.oldValue)
            } else {
                & reg.exe add "HKLM\$($pr.path)" /v $pr.name /t REG_DWORD /d ([int]$pr.oldValue) /f >$null 2>&1
            }
        } else {
            if ($script:TokenEngineReady) {
                [void][ServiceStudio.Security.TokenEngine]::ForceDeleteRegistryValue($pr.path, $pr.name)
            } else {
                & reg.exe delete "HKLM\$($pr.path)" /v $pr.name /f >$null 2>&1
            }
        }
    }

    $script:LockStateMap.Remove($lKey)
    Save-LockState
}

# --- Forced Service Start Write with Anti-Restart Takeover & REAL read-back verification ---
function Set-ServiceStartForced {
    param([string]$ServiceName, [int]$StartValue)
    $scMap = @{ 0 = 'boot'; 1 = 'system'; 2 = 'auto'; 3 = 'demand'; 4 = 'disabled' }
    $lastErr = ''
    $prevStart = Get-ServiceActualStart $ServiceName
    $svcTypeInt = Get-ServiceTypeInt $ServiceName
    $isDriver = ($svcTypeInt -in @(1, 2))

    if ($StartValue -eq 4) {
        # Disable mode: Unlock -> Suppress recovery/triggers/overrides/watchdogs -> Write Start=4 -> Stop running process -> Lock key read-only
        Suppress-ServiceRestartMechanisms -ServiceName $ServiceName -ApplyAclLock:$false
    } else {
        # Enable/restore mode: Unlock ACL & restore original triggers/tasks/policies first
        Restore-ServiceRestartMechanisms -ServiceName $ServiceName
    }

    # 1. Fast native sc.exe config
    if ($scMap.ContainsKey($StartValue)) {
        $out = (& sc.exe config "$ServiceName" start= $scMap[$StartValue] 2>&1) | Out-String
        if ($LASTEXITCODE -ne 0) { $lastErr = $out.Trim() }
    }
    $actual = Get-ServiceActualStart $ServiceName
    if ($actual -ne $StartValue) {
        # 2. TrustedInstaller/SYSTEM token take-ownership write
        if (Ensure-TokenEngine) {
            try {
                [ServiceStudio.Security.TokenEngine]::ForceSetServiceStart($ServiceName, $StartValue)
            } catch {
                $lastErr = $_.Exception.Message
            }
        }
        $actual = Get-ServiceActualStart $ServiceName
    }
    if ($actual -ne $StartValue) {
        # 3. Direct reg.exe fallback
        $regOut = (& reg.exe add "HKLM\SYSTEM\CurrentControlSet\Services\$ServiceName" /v Start /t REG_DWORD /d $StartValue /f 2>&1) | Out-String
        if ($LASTEXITCODE -ne 0 -and -not $lastErr) { $lastErr = $regOut.Trim() }
        $actual = Get-ServiceActualStart $ServiceName
    }

    if ($actual -ne $StartValue) {
        return @{ Ok = $false; Actual = $actual; Locked = $false; NeedsReboot = $false; Message = if ($lastErr) { $lastErr } else { "Start value remained $actual" } }
    }

    $needsReboot = $false
    if ($prevStart -ne $StartValue) {
        if ($StartValue -in @(0, 1) -or $prevStart -in @(0, 1) -or $isDriver) {
            $needsReboot = $true
        }
    }

    if ($StartValue -eq 4) {
        # Immediately stop the running service so Disabled really takes effect right now
        $stopRes = Invoke-RealServiceStop -ServiceName $ServiceName -SkipSuppress:$true
        if (-not $stopRes.Ok) {
            $needsReboot = $true
        }
        $lockedOk = $false
        if (Ensure-TokenEngine) {
            $lockedOk = [ServiceStudio.Security.TokenEngine]::LockServiceKeyReadOnly($ServiceName)
        }
        $lKey = $ServiceName.ToLower()
        if ($script:LockStateMap.ContainsKey($lKey)) {
            $script:LockStateMap[$lKey].locked = [bool]$lockedOk
            Save-LockState
        }
        $lockTag = if ($lockedOk) { ' · Anti-Restart LOCKED' } else { '' }
        if ($stopRes.Ok) {
            return @{ Ok = $true; Actual = 4; Locked = $lockedOk; NeedsReboot = $needsReboot; Message = "[$ServiceName] Start=4 (Disabled) · STOPPED$lockTag" }
        }
        return @{ Ok = $true; Actual = 4; Locked = $lockedOk; NeedsReboot = $true; Message = "[$ServiceName] Start=4 (Disabled)$lockTag · Reboot or Kill PID to halt active process" }
    }

    return @{ Ok = $true; Actual = $actual; Locked = $false; NeedsReboot = $needsReboot; Message = '' }
}

# --- Query single service live state + PID via sc.exe queryex ---
function Get-ServiceLiveInfo {
    param([string]$ServiceName)
    $state = 'unknown'
    $pidVal = $null
    $out = & sc.exe queryex "$ServiceName" 2>$null
    foreach ($line in $out) {
        if ($line -match 'STATE\s*:\s*\d+\s+(\w+)') {
            $raw = $matches[1].ToUpper()
            $state = if ($raw -eq 'RUNNING') { 'running' } elseif ($raw -eq 'STOPPED') { 'stopped' } else { $raw.ToLower() }
        } elseif ($line -match 'PID\s*:\s*(\d+)') {
            $p = 0
            if ([int]::TryParse($matches[1], [ref]$p) -and $p -gt 0) { $pidVal = $p }
        }
    }
    return @{ State = $state; Pid = $pidVal }
}

# --- Real Windows Service Start with automatic unlock & live wait verification ---
function Invoke-RealServiceStart {
    param([string]$ServiceName)
    $startVal = Get-ServiceActualStart $ServiceName
    if ($startVal -eq 4) {
        return @{ Ok = $false; Message = "[$ServiceName] Start=4 (Disabled / Locked). Enable it first (Auto/Manual/Boot/System) before starting." }
    }
    Restore-ServiceRestartMechanisms -ServiceName $ServiceName
    $out = (& sc.exe start "$ServiceName" 2>&1) | Out-String
    $code = $LASTEXITCODE
    $deadline = (Get-Date).AddSeconds(8)
    $live = Get-ServiceLiveInfo $ServiceName
    while ($live.State -ne 'running' -and (Get-Date) -lt $deadline) {
        Start-Sleep -Milliseconds 180
        Invoke-UiPump
        $live = Get-ServiceLiveInfo $ServiceName
        if ($code -ne 0 -and $code -ne 1056 -and $live.State -eq 'stopped') { break }
    }
    if ($live.State -eq 'running') {
        $pidInfo = if ($live.Pid) { " (PID $($live.Pid))" } else { '' }
        return @{ Ok = $true; Message = "[$ServiceName] RUNNING$pidInfo" }
    }
    $errMsg = if ($out.Trim()) { ($out.Trim() -replace '\s+', ' ') } else { "sc start failed (exit $code)" }
    return @{ Ok = $false; Message = "[$ServiceName] $errMsg" }
}

# --- Real Hard Service Stop: suppresses Recovery/Triggers/Watchdogs, stops & kills own-process if stubborn, verifies it stays dead ---
function Invoke-RealServiceStop {
    param([string]$ServiceName, [switch]$SkipSuppress)
    if (-not $SkipSuppress) {
        Suppress-ServiceRestartMechanisms -ServiceName $ServiceName -ApplyAclLock:$false
    }
    $pre = Get-ServiceLiveInfo $ServiceName
    if ($pre.State -eq 'stopped') {
        return @{ Ok = $true; Message = "[$ServiceName] STOPPED (Recovery/Triggers/Watchdog blocked)" }
    }

    $out = (& sc.exe stop "$ServiceName" 2>&1) | Out-String
    $code = $LASTEXITCODE
    $deadline = (Get-Date).AddSeconds(8)
    $live = Get-ServiceLiveInfo $ServiceName
    while ($live.State -ne 'stopped' -and (Get-Date) -lt $deadline) {
        Start-Sleep -Milliseconds 180
        Invoke-UiPump
        $live = Get-ServiceLiveInfo $ServiceName
        if ($code -ne 0 -and $live.State -eq 'running') { break }
    }

    # If sc stop failed or timed out AND service runs in its own process (safe to kill without taking down shared svchost!), force-terminate PID
    if ($live.State -ne 'stopped' -and $live.Pid -and $live.Pid -gt 0) {
        $typeNum = Get-ServiceTypeInt $ServiceName
        $isOwnProcess = (($typeNum -band 16) -ne 0) -and (($typeNum -band 32) -eq 0)
        if ($isOwnProcess) {
            [void](Invoke-RealServiceKill -ServiceName $ServiceName -SkipSuppress:$true)
            Start-Sleep -Milliseconds 350
            Invoke-UiPump
            $live = Get-ServiceLiveInfo $ServiceName
        }
    }

    # Verify it stays dead and Windows didn't instantly bounce it back
    if ($live.State -eq 'stopped') {
        Start-Sleep -Milliseconds 450
        Invoke-UiPump
        $verify = Get-ServiceLiveInfo $ServiceName
        if ($verify.State -eq 'stopped') {
            return @{ Ok = $true; Message = "[$ServiceName] STOPPED (Recovery/Triggers/Watchdog blocked)" }
        }
        return @{ Ok = $false; Message = "[$ServiceName] Restarted by Windows watchdog — use Disable (Start=4) to ACL-lock it" }
    }

    $errMsg = if ($out.Trim()) { ($out.Trim() -replace '\s+', ' ') } else { "sc stop failed (exit $code)" }
    return @{ Ok = $false; Message = "[$ServiceName] $errMsg" }
}

# --- Real Forced Process Kill (taskkill + TrustedInstaller/SYSTEM TerminateProcess fallback) ---
function Invoke-RealServiceKill {
    param([string]$ServiceName, [switch]$SkipSuppress)
    if (-not $SkipSuppress) {
        Suppress-ServiceRestartMechanisms -ServiceName $ServiceName -ApplyAclLock:$false
    }
    $live = Get-ServiceLiveInfo $ServiceName
    if (-not $live.Pid -or $live.Pid -le 0) {
        return @{ Ok = $false; Message = "[$ServiceName] No active PID found (service is not running)." }
    }
    $targetPid = $live.Pid
    $out = (& taskkill.exe /F /PID $targetPid 2>&1) | Out-String
    $code = $LASTEXITCODE
    if ($code -ne 0 -and (Ensure-TokenEngine)) {
        $killed = [ServiceStudio.Security.TokenEngine]::ForceKillProcess($targetPid)
        if ($killed) { $code = 0 }
    }
    Start-Sleep -Milliseconds 300
    Invoke-UiPump
    $still = Get-Process -Id $targetPid -ErrorAction SilentlyContinue
    if ($code -eq 0 -or $null -eq $still) {
        return @{ Ok = $true; Message = "[$ServiceName] Terminated PID $targetPid (Recovery blocked)" }
    }
    $errMsg = if ($out.Trim()) { ($out.Trim() -replace '\s+', ' ') } else { "taskkill failed (exit $code)" }
    return @{ Ok = $false; Message = "[$ServiceName] PID $($targetPid): $errMsg" }
}

# --- Dynamic Live System Services Scan: SCM (all + driver + userservice) + ServiceController + Registry ---
function Merge-ScQueryOutput {
    param([string[]]$Lines, [hashtable]$ScmMap)
    if ($null -eq $Lines) { return }
    $curr = $null
    foreach ($line in $Lines) {
        if ($null -eq $line) { continue }
        if ($line -match '^\s*SERVICE_NAME:\s*(.+)$') {
            if ($null -ne $curr) {
                $lk = $curr.Name.ToLowerInvariant()
                if (-not $ScmMap.ContainsKey($lk)) {
                    $ScmMap[$lk] = $curr
                } else {
                    if ($curr.DisplayName -and -not $ScmMap[$lk].DisplayName) { $ScmMap[$lk].DisplayName = $curr.DisplayName }
                    if ($curr.State -eq 'running') { $ScmMap[$lk].State = 'running' }
                    if ($curr.Pid -gt 0) { $ScmMap[$lk].Pid = $curr.Pid }
                    if ($curr.TypeMask -gt 0 -and $ScmMap[$lk].TypeMask -eq 0) { $ScmMap[$lk].TypeMask = $curr.TypeMask }
                }
            }
            $curr = @{
                Name        = $matches[1].Trim()
                DisplayName = ''
                State       = 'stopped'
                Pid         = 0
                TypeMask    = 0
            }
        } elseif ($null -ne $curr) {
            if ($line -match '^\s*DISPLAY_NAME:\s*(.+)$') {
                $curr.DisplayName = $matches[1].Trim()
            } elseif ($line -match '^\s*TYPE\s*:\s*([0-9a-fA-F]+)') {
                $tm = 0
                try { $tm = [Convert]::ToInt32($matches[1], 16) } catch { $tm = 0 }
                $curr.TypeMask = $tm
            } elseif ($line -match '^\s*STATE\s*:\s*\d+\s+(\w+)') {
                $stToken = $matches[1].ToUpperInvariant()
                $curr.State = if ($stToken -eq 'RUNNING') { 'running' } elseif ($stToken -eq 'PAUSED') { 'stopped' } else { 'stopped' }
            } elseif ($line -match '^\s*PID\s*:\s*(\d+)') {
                $pVal = 0
                if ([int]::TryParse($matches[1], [ref]$pVal) -and $pVal -gt 0) {
                    $curr.Pid = $pVal
                }
            }
        }
    }
    if ($null -ne $curr) {
        $lk = $curr.Name.ToLowerInvariant()
        if (-not $ScmMap.ContainsKey($lk)) {
            $ScmMap[$lk] = $curr
        } else {
            if ($curr.DisplayName -and -not $ScmMap[$lk].DisplayName) { $ScmMap[$lk].DisplayName = $curr.DisplayName }
            if ($curr.State -eq 'running') { $ScmMap[$lk].State = 'running' }
            if ($curr.Pid -gt 0) { $ScmMap[$lk].Pid = $curr.Pid }
            if ($curr.TypeMask -gt 0 -and $ScmMap[$lk].TypeMask -eq 0) { $ScmMap[$lk].TypeMask = $curr.TypeMask }
        }
    }
}

function Resolve-ServiceTypeLabel {
    param([int]$TypeNum)
    if (($TypeNum -band 2) -ne 0) { return 'FileSystemDriver' }
    if (($TypeNum -band 1) -ne 0) { return 'KernelDriver' }
    if (($TypeNum -band 64) -ne 0 -or ($TypeNum -band 80) -ne 0 -or ($TypeNum -band 96) -ne 0) { return 'UserService' }
    if (($TypeNum -band 32) -ne 0) { return 'Win32ShareProcess' }
    return 'Win32OwnProcess'
}

function Rebuild-ServiceViewRows {
    $script:ServiceViewRows.Clear()
    if ($script:AllServices.Count -eq 0) { return }

    $runBrush = New-HexBrush '#81C995'
    $stopBrush = New-HexBrush '#9AA0A6'
    $disBrush = New-HexBrush '#F28B82'
    $warnBrush = New-HexBrush '#FDD663'
    $normBrush = New-HexBrush '#C4C7C5'

    $txtRunning = Get-UiText 'stateRunning'
    $txtStopped = Get-UiText 'stateStopped'
    $catLabels = @{
        core      = "· $(Get-CategoryLabel 'core')"
        driver    = "· $(Get-CategoryLabel 'driver')"
        protected = "· $(Get-CategoryLabel 'protected')"
    }
    $startLabels = @{}
    for ($i = 0; $i -le 4; $i++) {
        $startLabels[$i] = Get-StartLabel $i
    }

    foreach ($svc in $script:AllServices) {
        $cat = [string]$svc.Category
        $catTag = if ($catLabels.ContainsKey($cat)) { $catLabels[$cat] } else { '' }
        if ($svc.Locked) { $catTag += ' · [LOCK]' }
        $isRun = ($svc.State -eq 'running')
        $stInt = [int]$svc.StartType
        $stLabel = if ($startLabels.ContainsKey($stInt)) { $startLabels[$stInt] } else { Get-StartLabel $stInt }
        $stBrush = if ($stInt -eq 4) { $disBrush } elseif ($stInt -eq 0 -or $stInt -eq 1) { $warnBrush } else { $normBrush }
        $searchKey = "$($svc.Name) $($svc.DisplayName) $($svc.ServiceType)".ToLowerInvariant()
        $script:ServiceViewRows.Add([PSCustomObject]@{
            Name         = $svc.Name
            CategoryTag  = $catTag
            DisplayName  = $svc.DisplayName
            ServiceType  = $svc.ServiceType
            Category     = $cat
            State        = $svc.State
            StateLabel   = if ($isRun) { $txtRunning } else { $txtStopped }
            StateBrush   = if ($isRun) { $runBrush } else { $stopBrush }
            StartType    = $stInt
            StartLabel   = $stLabel
            StartBrush   = $stBrush
            Pid          = $svc.Pid
            BinaryPath   = $svc.BinaryPath
            DefaultStart = $svc.DefaultStart
            Locked       = [bool]$svc.Locked
            Kb           = $svc.Kb
            SearchKey    = $searchKey
        })
    }
}

function Rebuild-AppViewRows {
    $script:AppViewRows.Clear()
    if ($script:AllApps.Count -eq 0) { return }

    $delBrush = New-HexBrush '#F28B82'
    $keepBrush = New-HexBrush '#81C995'
    $optBrush = New-HexBrush '#FDD663'
    $lblStrong = Get-UiText 'recStrongUninstall'
    $lblKeep = Get-UiText 'recKeepApp'
    $lblOpt = Get-UiText 'recOptionalUninstall'

    foreach ($app in $script:AllApps) {
        $localName = if ($app.Kb) { Get-LocalizedObjText $app.Kb.displayName } else { $app.PackageName }
        $rec = if ($app.Kb) { [string]$app.Kb.recommendation } else { 'optional' }
        $recLabel = if ($rec -eq 'strongly_recommend') { $lblStrong } elseif ($rec -eq 'keep') { $lblKeep } else { $lblOpt }
        $recBrush = if ($rec -eq 'strongly_recommend') { $delBrush } elseif ($rec -eq 'keep') { $keepBrush } else { $optBrush }
        $searchKey = "$($app.PackageName) $localName $($app.Publisher)".ToLowerInvariant()
        $script:AppViewRows.Add([PSCustomObject]@{
            PackageName    = $app.PackageName
            LocalName      = $localName
            Publisher      = $app.Publisher
            RecommendLabel = $recLabel
            RecommendBrush = $recBrush
            SearchKey      = $searchKey
            Raw            = $app
        })
    }
}

$script:IndirectDispCache = @{}
$script:StrResolverState = 0 # 0=unloaded, 1=ready, -1=failed
function Ensure-StringResolver {
    if ($script:StrResolverState -ne 0) { return ($script:StrResolverState -eq 1) }
    try {
        $src = @'
using System;
using System.Runtime.InteropServices;
using System.Text;
namespace ServiceStudio.Util {
    public static class NativeStr {
        [DllImport("shlwapi.dll", CharSet = CharSet.Unicode, ExactSpelling = true)]
        private static extern int SHLoadIndirectString(string pszSource, StringBuilder pszOutBuf, int cchOutBuf, IntPtr ppvReserved);
        public static string LoadIndirect(string source) {
            if (string.IsNullOrEmpty(source)) return string.Empty;
            var sb = new StringBuilder(512);
            int hr = SHLoadIndirectString(source, sb, sb.Capacity, IntPtr.Zero);
            return hr == 0 ? sb.ToString() : string.Empty;
        }
    }
}
'@
        Add-Type -TypeDefinition $src -ErrorAction Stop
        $script:StrResolverState = 1
        return $true
    } catch {
        $script:StrResolverState = -1
        return $false
    }
}

function Format-CleanDisplayName {
    param([string]$Text)
    if ([string]::IsNullOrWhiteSpace($Text)) { return '' }
    $s = ([regex]::Replace($Text, '[\x00-\x1F\x7F]', '')).Trim()
    if (-not $s) { return '' }
    # Reject Unicode replacement character (encoding mojibake)
    if ($s.IndexOf([char]0xFFFD) -ge 0) { return '' }

    if ($s.StartsWith('@')) {
        if ($script:IndirectDispCache.ContainsKey($s)) {
            $s = $script:IndirectDispCache[$s]
        } else {
            $resolved = ''
            if (Ensure-StringResolver) {
                try { $resolved = [ServiceStudio.Util.NativeStr]::LoadIndirect($s) } catch { $resolved = '' }
                if ($resolved) {
                    $resolved = ([regex]::Replace($resolved, '[\x00-\x1F\x7F]', '')).Trim()
                }
            }
            if (-not $resolved -and ($s -match '^@[^;]+;(.+)$')) {
                $resolved = $matches[1].Trim()
            }
            $script:IndirectDispCache[$s] = $resolved
            $s = $resolved
        }
        if (-not $s -or $s.IndexOf([char]0xFFFD) -ge 0) { return '' }
    }

    # Reject unresolved resource syntax, percent tokens, trailing resource IDs, or symbol-only names
    if ($s.StartsWith('@')) { return '' }
    if ($s -match '%[A-Za-z0-9_.\-]+%') { return '' }
    if ($s -match ',\-\d+$') { return '' }
    if ($s -match '^[\s\p{P}\p{S}]+$') { return '' }
    return $s
}

function Scan-AllServices {
    $script:AllServices.Clear()
    $scmMap = @{}
    try { [Console]::OutputEncoding = [System.Text.Encoding]::UTF8 } catch { }

    # Call sc.exe directly (no extra cmd.exe wrappers); query userservice only on Win10+
    Merge-ScQueryOutput -Lines (& sc.exe queryex type= all state= all 2>$null) -ScmMap $scmMap
    Merge-ScQueryOutput -Lines (& sc.exe queryex type= driver state= all 2>$null) -ScmMap $scmMap
    if ([Environment]::OSVersion.Version.Major -ge 10) {
        Merge-ScQueryOutput -Lines (& sc.exe queryex type= userservice state= all 2>$null) -ScmMap $scmMap
    }

    # Resolve pure Unicode localized display names for BOTH Win32 services AND drivers via SCM .NET API
    $ctrlDispMap = @{}
    try {
        $ctrls = [System.ServiceProcess.ServiceController]::GetServices()
        foreach ($sc in $ctrls) {
            $lk = $sc.ServiceName.ToLowerInvariant()
            $cleanCtrl = Format-CleanDisplayName $sc.DisplayName
            if ($cleanCtrl) { $ctrlDispMap[$lk] = $cleanCtrl }
            if (-not $scmMap.ContainsKey($lk)) {
                $scmMap[$lk] = @{
                    Name        = $sc.ServiceName
                    DisplayName = $cleanCtrl
                    State       = if ($sc.Status -eq [System.ServiceProcess.ServiceControllerStatus]::Running) { 'running' } else { 'stopped' }
                    Pid         = 0
                    TypeMask    = [int]$sc.ServiceType
                }
            } elseif (-not $scmMap[$lk].DisplayName -and $cleanCtrl) {
                $scmMap[$lk].DisplayName = $cleanCtrl
            }
        }
    } catch { }
    try {
        $devs = [System.ServiceProcess.ServiceController]::GetDevices()
        foreach ($dv in $devs) {
            $lk = $dv.ServiceName.ToLowerInvariant()
            $cleanDev = Format-CleanDisplayName $dv.DisplayName
            if ($cleanDev -and -not $ctrlDispMap.ContainsKey($lk)) { $ctrlDispMap[$lk] = $cleanDev }
            if (-not $scmMap.ContainsKey($lk)) {
                $scmMap[$lk] = @{
                    Name        = $dv.ServiceName
                    DisplayName = $cleanDev
                    State       = if ($dv.Status -eq [System.ServiceProcess.ServiceControllerStatus]::Running) { 'running' } else { 'stopped' }
                    Pid         = 0
                    TypeMask    = [int]$dv.ServiceType
                }
            }
        }
    } catch { }

    $tempList = New-Object 'System.Collections.Generic.List[object]'
    $seenKeys = @{}
    $rootKey = $null
    try {
        $rootKey = [Microsoft.Win32.Registry]::LocalMachine.OpenSubKey('SYSTEM\CurrentControlSet\Services', $false)
        if ($null -ne $rootKey) {
            foreach ($svcName in $rootKey.GetSubKeyNames()) {
                $lKey = $svcName.ToLowerInvariant()
                $sub = $null
                try {
                    $sub = $rootKey.OpenSubKey($svcName, $false)
                    if ($null -eq $sub) { continue }
                    $startVal = $sub.GetValue('Start', $null)
                    $inScm = $scmMap.ContainsKey($lKey)
                    if ($null -eq $startVal -and -not $inScm) { continue }
                    $rawType = $sub.GetValue('Type', $(if ($inScm -and $scmMap[$lKey].TypeMask -gt 0) { $scmMap[$lKey].TypeMask } else { 16 }))
                    $typeNum = [int]$rawType
                    $startNum = if ($null -ne $startVal) { [int]$startVal } else { 3 }
                    $isDriver = (($typeNum -band 1) -ne 0) -or (($typeNum -band 2) -ne 0)
                    $svcType = Resolve-ServiceTypeLabel -TypeNum $typeNum

                    $kb = $script:ServicesKbMap[$lKey]
                    $category = if ($kb) { [string]$kb.category } elseif ($isDriver) { 'driver' } else { 'normal' }
                    $rawDisp = [string]$sub.GetValue('DisplayName', '')
                    $scmDisp = if ($inScm) { [string]$scmMap[$lKey].DisplayName } else { '' }
                    $ctrlDisp = if ($ctrlDispMap.ContainsKey($lKey)) { [string]$ctrlDispMap[$lKey] } else { '' }
                    $displayName = ''
                    if ($ctrlDisp) { $displayName = $ctrlDisp }
                    if (-not $displayName -and $rawDisp) { $displayName = Format-CleanDisplayName $rawDisp }
                    if (-not $displayName -and $scmDisp) { $displayName = Format-CleanDisplayName $scmDisp }
                    if (-not $displayName -and $kb) { $displayName = [string]$kb.displayName }
                    if (-not $displayName) { $displayName = $svcName }

                    $state = if ($inScm) { $scmMap[$lKey].State } else { 'stopped' }
                    $imgPath = [string]$sub.GetValue('ImagePath', '')
                    $svcPid = if ($inScm -and $scmMap[$lKey].Pid -gt 0) { [int]$scmMap[$lKey].Pid } else { $null }

                    $lockEntry = $script:LockStateMap[$lKey]
                    $isLocked = ($null -ne $lockEntry -and ($lockEntry.locked -or $lockEntry.suppressed))

                    $seenKeys[$lKey] = $true
                    $tempList.Add([PSCustomObject]@{
                        Name         = $svcName
                        DisplayName  = $displayName
                        ServiceType  = $svcType
                        Category     = $category
                        State        = $state
                        StartType    = $startNum
                        Pid          = $svcPid
                        BinaryPath   = $imgPath
                        DefaultStart = if ($kb) { [int]$kb.defaultStart } else { $startNum }
                        Locked       = [bool]$isLocked
                        Kb           = $kb
                    })
                } catch {
                    continue
                } finally {
                    if ($null -ne $sub) { $sub.Close() }
                }
            }
        }
    } finally {
        if ($null -ne $rootKey) { $rootKey.Close() }
    }

    # Include any SCM-reported services (e.g. protected ACL or dynamic per-user instances) missing from registry pass
    foreach ($lKey in $scmMap.Keys) {
        if ($seenKeys.ContainsKey($lKey)) { continue }
        $scInfo = $scmMap[$lKey]
        $typeNum = [int]$scInfo.TypeMask
        $isDriver = (($typeNum -band 1) -ne 0) -or (($typeNum -band 2) -ne 0)
        $svcType = Resolve-ServiceTypeLabel -TypeNum $(if ($typeNum -gt 0) { $typeNum } else { 16 })
        $kb = $script:ServicesKbMap[$lKey]
        $category = if ($kb) { [string]$kb.category } elseif ($isDriver) { 'driver' } else { 'normal' }
        $disp = ''
        if ($ctrlDispMap.ContainsKey($lKey)) { $disp = $ctrlDispMap[$lKey] }
        if (-not $disp -and $scInfo.DisplayName) { $disp = Format-CleanDisplayName $scInfo.DisplayName }
        if (-not $disp -and $kb) { $disp = [string]$kb.displayName }
        if (-not $disp) { $disp = $scInfo.Name }
        $lockEntry = $script:LockStateMap[$lKey]
        $isLocked = ($null -ne $lockEntry -and ($lockEntry.locked -or $lockEntry.suppressed))
        $tempList.Add([PSCustomObject]@{
            Name         = $scInfo.Name
            DisplayName  = $disp
            ServiceType  = $svcType
            Category     = $category
            State        = $scInfo.State
            StartType    = if ($kb) { [int]$kb.defaultStart } else { 3 }
            Pid          = if ($scInfo.Pid -gt 0) { [int]$scInfo.Pid } else { $null }
            BinaryPath   = ''
            DefaultStart = if ($kb) { [int]$kb.defaultStart } else { 3 }
            Locked       = [bool]$isLocked
            Kb           = $kb
        })
    }

    $sorted = @($tempList | Sort-Object Name)
    foreach ($item in $sorted) {
        [void]$script:AllServices.Add($item)
    }
    Rebuild-ServiceViewRows
}

# --- Detect Real Installed State of 4 Core Components ---
function Update-CoreComponentStates {
    $records = @(Load-UninstalledRecords)
    $removedIds = @{}
    foreach ($r in $records) {
        if ($r.kind -eq 'core') { $removedIds[$r.id] = $true }
    }

    # IE legacy check
    $ieRemoved = $removedIds.ContainsKey('ie')
    if (-not $ieRemoved) {
        $ieExe = Join-Path $env:ProgramFiles 'Internet Explorer\iexplore.exe'
        if (-not (Test-Path $ieExe)) { $ieRemoved = $true }
    }
    $script:CoreState['ie'] = $ieRemoved

    # Edge check
    $edgeRemoved = $removedIds.ContainsKey('edge')
    if (-not $edgeRemoved) {
        $pf86 = [System.Environment]::GetEnvironmentVariable('ProgramFiles(x86)')
        if (-not $pf86) { $pf86 = $env:ProgramFiles }
        $edgeExe = Join-Path $pf86 'Microsoft\Edge\Application\msedge.exe'
        $edgeBlock = Get-PropVal (Get-ItemProperty -Path 'HKLM:\SOFTWARE\Microsoft\EdgeUpdate' -ErrorAction SilentlyContinue) 'DoNotUpdateToEdgeWithChromium' 0
        if (-not (Test-Path $edgeExe) -and $edgeBlock -eq 1) { $edgeRemoved = $true }
    }
    $script:CoreState['edge'] = $edgeRemoved

    # OneDrive check
    $odRemoved = $removedIds.ContainsKey('onedrive')
    if (-not $odRemoved) {
        $odPol = Get-PropVal (Get-ItemProperty -Path 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\OneDrive' -ErrorAction SilentlyContinue) 'DisableFileSyncNGSC' 0
        if ($odPol -eq 1) { $odRemoved = $true }
    }
    $script:CoreState['onedrive'] = $odRemoved

    # Firewall check
    $fwRemoved = $removedIds.ContainsKey('firewall')
    if (-not $fwRemoved) {
        $mps = Get-PropVal (Get-ItemProperty -Path 'HKLM:\SYSTEM\CurrentControlSet\Services\mpssvc' -ErrorAction SilentlyContinue) 'Start' 2
        if ([int]$mps -eq 4) { $fwRemoved = $true }
    }
    $script:CoreState['firewall'] = $fwRemoved
}

# --- Track A: Initial Settings Snapshot (Never touches uninstalled apps) ---
function Save-InitialSnapshot {
    try {
        $snap = @($script:AllServices | ForEach-Object {
            [PSCustomObject]@{
                name      = $_.Name
                startType = $_.StartType
                state     = $_.State
            }
        })
        $fwEnabled = $true
        try {
            $fwOut = cmd.exe /c "netsh advfirewall show allprofiles state" 2>$null
            if ($fwOut -match 'OFF') { $fwEnabled = $false }
        } catch { }
        $payload = [PSCustomObject]@{
            createdAt       = (Get-Date).ToString('o')
            firewallEnabled = $fwEnabled
            services        = $snap
        }
        $dir = Split-Path -Parent $script:SnapshotPath
        if (-not (Test-Path $dir)) { New-Item -Path $dir -ItemType Directory -Force | Out-Null }
        $utf8NoBom = New-Object System.Text.UTF8Encoding($false)
        [System.IO.File]::WriteAllText($script:SnapshotPath, ($payload | ConvertTo-Json -Depth 5), $utf8NoBom)
    } catch { }
}

function Restore-AllSettingsOnly {
    if (-not (Test-Path $script:SnapshotPath)) { return }
    try {
        $snap = (Get-Content -Path $script:SnapshotPath -Raw -Encoding UTF8) | ConvertFrom-Json
        foreach ($item in $snap.services) {
            try {
                $r = Set-ServiceStartForced -ServiceName $item.name -StartValue ([int]$item.startType)
                if ($r -is [hashtable] -and $r.NeedsReboot) { $script:PendingReboot = $true }
                if ($item.state -eq 'running') { & sc.exe start $item.name | Out-Null }
            } catch { }
        }
        if ($snap.firewallEnabled) {
            cmd.exe /c "netsh advfirewall set allprofiles state on" | Out-Null
        } else {
            cmd.exe /c "netsh advfirewall set allprofiles state off" | Out-Null
        }
    } catch { }
}

# --- Dynamic UWP / Appx Scan (PowerShell 7+ & Windows 7 graceful support) ---
if ($PSVersionTable.PSEdition -eq 'Core' -and $null -eq (Get-Command Get-AppxPackage -ErrorAction SilentlyContinue)) {
    try { Import-Module Appx -UseWindowsPowerShell -ErrorAction SilentlyContinue | Out-Null } catch { }
}
$script:AppxSupported = $null -ne (Get-Command Get-AppxPackage -ErrorAction SilentlyContinue)
function Scan-AllApps {
    $script:AllApps.Clear()
    if (-not $script:AppxSupported) { return }
    try {
        $pkgs = Get-AppxPackage -AllUsers -ErrorAction SilentlyContinue | Sort-Object Name -Unique
        foreach ($p in $pkgs) {
            if (-not $p -or -not $p.Name) { continue }
            $kb = $script:AppsKbMap[$p.Name.ToLower()]
            $manifest = if ($p.InstallLocation) { Join-Path $p.InstallLocation 'AppxManifest.xml' } else { '' }
            [void]$script:AllApps.Add([PSCustomObject]@{
                PackageName     = $p.Name
                PackageFullName = $p.PackageFullName
                Publisher       = $p.Publisher
                InstallLocation = $p.InstallLocation
                ManifestPath    = $manifest
                Kb              = $kb
            })
        }
    } catch { }
    Rebuild-AppViewRows
}

# --- Four Permanent Core Component Removers and Restorers ---
function Remove-CoreComponent {
    param([string]$ComponentId)
    switch ($ComponentId) {
        'ie' {
            cmd.exe /c "dism /online /Disable-Feature /FeatureName:Internet-Explorer-Optional-amd64 /Remove /NoRestart" | Out-Null
            if ($LASTEXITCODE -eq 3010 -or $LASTEXITCODE -eq 0) { $script:PendingReboot = $true }
            Add-UninstalledRecord -Kind 'core' -Id 'ie' -Name 'Internet Explorer Legacy' -PackageFullName '' -OriginalPath 'Internet-Explorer-Optional-amd64'
        }
        'edge' {
            cmd.exe /c "taskkill /F /IM msedge.exe /IM MicrosoftEdgeUpdate.exe >nul 2>&1"
            $pf86 = [System.Environment]::GetEnvironmentVariable('ProgramFiles(x86)')
            if (-not $pf86) { $pf86 = $env:ProgramFiles }
            $edgeRoot = Join-Path $pf86 'Microsoft\Edge\Application'
            if (Test-Path $edgeRoot) {
                $setup = Get-ChildItem -Path $edgeRoot -Recurse -Filter 'setup.exe' -ErrorAction SilentlyContinue | Select-Object -First 1
                if ($setup) {
                    Start-Process -FilePath $setup.FullName -ArgumentList '--uninstall --system-level --verbose-logging --force-uninstall' -Wait -NoNewWindow
                }
            }
            New-Item -Path 'HKLM:\SOFTWARE\Microsoft\EdgeUpdate' -Force | Out-Null
            Set-ItemProperty -Path 'HKLM:\SOFTWARE\Microsoft\EdgeUpdate' -Name 'DoNotUpdateToEdgeWithChromium' -Value 1 -Type DWord -Force
            [void](Set-WatchdogTasksDisabled -Patterns @('MicrosoftEdgeUpdateTask'))
            $r1 = Set-ServiceStartForced -ServiceName 'edgeupdate' -StartValue 4
            $r2 = Set-ServiceStartForced -ServiceName 'edgeupdatem' -StartValue 4
            $r3 = Set-ServiceStartForced -ServiceName 'MicrosoftEdgeElevationService' -StartValue 4
            if ($r1.NeedsReboot -or $r2.NeedsReboot -or $r3.NeedsReboot) { $script:PendingReboot = $true }
            Add-UninstalledRecord -Kind 'core' -Id 'edge' -Name 'Microsoft Edge' -PackageFullName '' -OriginalPath 'HKLM:\SOFTWARE\Microsoft\EdgeUpdate'
        }
        'onedrive' {
            cmd.exe /c "taskkill /F /IM OneDrive.exe >nul 2>&1"
            $setup64 = Join-Path $env:SystemRoot 'SysWOW64\OneDriveSetup.exe'
            $setup32 = Join-Path $env:SystemRoot 'System32\OneDriveSetup.exe'
            $odSetup = if (Test-Path $setup64) { $setup64 } else { $setup32 }
            if (Test-Path $odSetup) {
                Start-Process -FilePath $odSetup -ArgumentList '/uninstall' -Wait -NoNewWindow
            }
            [void](Set-WatchdogTasksDisabled -Patterns @('OneDrive'))
            Remove-ItemProperty -Path 'HKCU:\SOFTWARE\Microsoft\Windows\CurrentVersion\Run' -Name 'OneDrive' -ErrorAction SilentlyContinue
            Remove-ItemProperty -Path 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Run' -Name 'OneDrive' -ErrorAction SilentlyContinue
            New-Item -Path 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\OneDrive' -Force | Out-Null
            Set-ItemProperty -Path 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\OneDrive' -Name 'DisableFileSyncNGSC' -Value 1 -Type DWord -Force
            $clsidPath = 'Registry::HKEY_CLASSES_ROOT\CLSID\{018D5C66-4533-4307-9B53-224DE2ED1FE6}'
            if (Test-Path $clsidPath) { Set-ItemProperty -Path $clsidPath -Name 'System.IsPinnedToNameSpaceTree' -Value 0 -Type DWord -Force }
            $script:PendingReboot = $true
            Add-UninstalledRecord -Kind 'core' -Id 'onedrive' -Name 'OneDrive' -PackageFullName '' -OriginalPath $odSetup
        }
        'firewall' {
            cmd.exe /c "netsh advfirewall set allprofiles state off" | Out-Null
            foreach ($prof in @('DomainProfile','StandardProfile','PublicProfile')) {
                $saKey = "SYSTEM\CurrentControlSet\Services\SharedAccess\Parameters\FirewallPolicy\$prof"
                $gpKey = "SOFTWARE\Policies\Microsoft\WindowsFirewall\$prof"
                if (Ensure-TokenEngine) {
                    [void][ServiceStudio.Security.TokenEngine]::ForceSetRegistryDword($saKey, 'EnableFirewall', 0)
                    [void][ServiceStudio.Security.TokenEngine]::ForceSetRegistryDword($gpKey, 'EnableFirewall', 0)
                } else {
                    & reg.exe add "HKLM\$saKey" /v EnableFirewall /t REG_DWORD /d 0 /f >$null 2>&1
                    & reg.exe add "HKLM\$gpKey" /v EnableFirewall /t REG_DWORD /d 0 /f >$null 2>&1
                }
            }
            [void](Set-ServiceStartForced -ServiceName 'mpssvc' -StartValue 4)
            $script:PendingReboot = $true
            Add-UninstalledRecord -Kind 'core' -Id 'firewall' -Name 'Windows Defender Firewall' -PackageFullName '' -OriginalPath 'mpssvc'
        }
    }
    Update-CoreComponentStates
    Scan-AllServices
    Refresh-CoreCards
    Update-SidebarCounts
    Refresh-Lists
}

function Restore-CoreComponent {
    param([string]$ComponentId)
    switch ($ComponentId) {
        'ie' {
            cmd.exe /c "dism /online /Enable-Feature /FeatureName:Internet-Explorer-Optional-amd64 /NoRestart" | Out-Null
            if ($LASTEXITCODE -eq 3010 -or $LASTEXITCODE -eq 0) { $script:PendingReboot = $true }
            Remove-UninstalledRecord -Kind 'core' -Id 'ie'
        }
        'edge' {
            Remove-ItemProperty -Path 'HKLM:\SOFTWARE\Microsoft\EdgeUpdate' -Name 'DoNotUpdateToEdgeWithChromium' -ErrorAction SilentlyContinue
            $r1 = Set-ServiceStartForced -ServiceName 'edgeupdate' -StartValue 3
            $r2 = Set-ServiceStartForced -ServiceName 'edgeupdatem' -StartValue 3
            $r3 = Set-ServiceStartForced -ServiceName 'MicrosoftEdgeElevationService' -StartValue 3
            if ($r1.NeedsReboot -or $r2.NeedsReboot -or $r3.NeedsReboot) { $script:PendingReboot = $true }
            if (Get-Command winget -ErrorAction SilentlyContinue) {
                cmd.exe /c "winget install --id Microsoft.Edge -e --accept-package-agreements --accept-source-agreements" | Out-Null
            }
            Remove-UninstalledRecord -Kind 'core' -Id 'edge'
        }
        'onedrive' {
            Remove-ItemProperty -Path 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\OneDrive' -Name 'DisableFileSyncNGSC' -ErrorAction SilentlyContinue
            $clsidPath = 'Registry::HKEY_CLASSES_ROOT\CLSID\{018D5C66-4533-4307-9B53-224DE2ED1FE6}'
            if (Test-Path $clsidPath) { Set-ItemProperty -Path $clsidPath -Name 'System.IsPinnedToNameSpaceTree' -Value 1 -Type DWord -Force }
            $setup64 = Join-Path $env:SystemRoot 'SysWOW64\OneDriveSetup.exe'
            $setup32 = Join-Path $env:SystemRoot 'System32\OneDriveSetup.exe'
            $odSetup = if (Test-Path $setup64) { $setup64 } else { $setup32 }
            if (Test-Path $odSetup) {
                Start-Process -FilePath $odSetup -NoNewWindow
            }
            Remove-UninstalledRecord -Kind 'core' -Id 'onedrive'
        }
        'firewall' {
            foreach ($prof in @('DomainProfile','StandardProfile','PublicProfile')) {
                $saKey = "SYSTEM\CurrentControlSet\Services\SharedAccess\Parameters\FirewallPolicy\$prof"
                $gpKey = "SOFTWARE\Policies\Microsoft\WindowsFirewall\$prof"
                if (Ensure-TokenEngine) {
                    [void][ServiceStudio.Security.TokenEngine]::ForceSetRegistryDword($saKey, 'EnableFirewall', 1)
                    [void][ServiceStudio.Security.TokenEngine]::ForceDeleteRegistryValue($gpKey, 'EnableFirewall')
                } else {
                    & reg.exe add "HKLM\$saKey" /v EnableFirewall /t REG_DWORD /d 1 /f >$null 2>&1
                    & reg.exe delete "HKLM\$gpKey" /v EnableFirewall /f >$null 2>&1
                }
            }
            [void](Set-ServiceStartForced -ServiceName 'mpssvc' -StartValue 2)
            cmd.exe /c "sc start mpssvc >nul 2>&1"
            cmd.exe /c "netsh advfirewall set allprofiles state on" | Out-Null
            $script:PendingReboot = $true
            Remove-UninstalledRecord -Kind 'core' -Id 'firewall'
        }
    }
    Update-CoreComponentStates
}

# --- Custom Google AI Studio Dark Core Service Confirmation Modal ---
function Show-CoreConfirmDialog {
    $dlgXaml = @'
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation"
        xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        Title="Confirm" Width="440" Height="224" WindowStartupLocation="CenterOwner"
        WindowStyle="None" AllowsTransparency="True" Background="Transparent" ResizeMode="NoResize">
    <Window.Resources>
        <Style x:Key="ModalBtn" TargetType="{x:Type Button}">
            <Setter Property="BorderThickness" Value="0"/>
            <Setter Property="Cursor" Value="Hand"/>
            <Setter Property="Template">
                <Setter.Value>
                    <ControlTemplate TargetType="{x:Type Button}">
                        <Border x:Name="Bd" Background="{TemplateBinding Background}" CornerRadius="10" Padding="{TemplateBinding Padding}">
                            <ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/>
                        </Border>
                        <ControlTemplate.Triggers>
                            <Trigger Property="IsMouseOver" Value="True">
                                <Setter TargetName="Bd" Property="Opacity" Value="0.88"/>
                            </Trigger>
                        </ControlTemplate.Triggers>
                    </ControlTemplate>
                </Setter.Value>
            </Setter>
        </Style>
    </Window.Resources>
    <Border Background="#1E1F20" CornerRadius="16" BorderBrush="#3C4043" BorderThickness="1" Padding="28">
        <Grid>
            <Grid.RowDefinitions>
                <RowDefinition Height="*"/>
                <RowDefinition Height="Auto"/>
            </Grid.RowDefinitions>
            <StackPanel Grid.Row="0" VerticalAlignment="Center" HorizontalAlignment="Center">
                <TextBlock x:Name="TxtTitle" FontSize="19" FontWeight="Bold" Foreground="#E3E3E3" TextAlignment="Center" TextWrapping="Wrap"/>
                <TextBlock x:Name="TxtSub" FontSize="13" Foreground="#F28B82" TextAlignment="Center" Margin="0,10,0,0" TextWrapping="Wrap"/>
            </StackPanel>
            <StackPanel Grid.Row="1" Orientation="Horizontal" HorizontalAlignment="Center" Margin="0,22,0,0">
                <Button x:Name="BtnYes" Style="{StaticResource ModalBtn}" Width="116" Height="36" Margin="0,0,10,0" FontWeight="SemiBold"/>
                <Button x:Name="BtnNo" Style="{StaticResource ModalBtn}" Width="116" Height="36" FontWeight="SemiBold"/>
            </StackPanel>
        </Grid>
    </Border>
</Window>
'@
    $sr = New-Object System.IO.StringReader($dlgXaml)
    $reader = [System.Xml.XmlReader]::Create($sr)
    $dlg = [Windows.Markup.XamlReader]::Load($reader)
    $dlg.Owner = $window
    $dlg.FlowDirection = if (Test-IsRtlLang) { 'RightToLeft' } else { 'LeftToRight' }

    $txtTitle = $dlg.FindName('TxtTitle')
    $txtSub = $dlg.FindName('TxtSub')
    $btnYes = $dlg.FindName('BtnYes')
    $btnNo = $dlg.FindName('BtnNo')

    $txtTitle.Text = Get-UiText 'modalCoreTitle'
    $txtSub.Text = Get-UiText 'modalCoreSubtitle'
    $btnYes.Content = Get-UiText 'btnYes'
    $btnNo.Content = Get-UiText 'btnNo'

    $btnYes.Background = New-HexBrush '#F28B82'
    $btnYes.Foreground = New-HexBrush '#131314'
    $btnNo.Background = New-HexBrush '#282A2C'
    $btnNo.Foreground = New-HexBrush '#E3E3E3'

    $script:DialogResultFlag = $false
    $btnYes.Add_Click({ $script:DialogResultFlag = $true; $dlg.Close() })
    $btnNo.Add_Click({ $script:DialogResultFlag = $false; $dlg.Close() })
    [void]$dlg.ShowDialog()
    return $script:DialogResultFlag
}

# --- Reboot Confirmation Modal (for One-Click Restart Computer button) ---
function Show-RebootConfirmDialog {
    $rcXaml = @'
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation"
        xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        Title="Restart Computer" Width="440" Height="224" WindowStartupLocation="CenterOwner"
        WindowStyle="None" AllowsTransparency="True" Background="Transparent" ResizeMode="NoResize">
    <Window.Resources>
        <Style x:Key="ModalBtn" TargetType="{x:Type Button}">
            <Setter Property="BorderThickness" Value="0"/>
            <Setter Property="Cursor" Value="Hand"/>
            <Setter Property="Template">
                <Setter.Value>
                    <ControlTemplate TargetType="{x:Type Button}">
                        <Border x:Name="Bd" Background="{TemplateBinding Background}" CornerRadius="10" Padding="{TemplateBinding Padding}">
                            <ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/>
                        </Border>
                        <ControlTemplate.Triggers>
                            <Trigger Property="IsMouseOver" Value="True">
                                <Setter TargetName="Bd" Property="Opacity" Value="0.88"/>
                            </Trigger>
                        </ControlTemplate.Triggers>
                    </ControlTemplate>
                </Setter.Value>
            </Setter>
        </Style>
    </Window.Resources>
    <Border Background="#1E1F20" CornerRadius="16" BorderBrush="#3C4043" BorderThickness="1" Padding="28">
        <Grid>
            <Grid.RowDefinitions>
                <RowDefinition Height="*"/>
                <RowDefinition Height="Auto"/>
            </Grid.RowDefinitions>
            <StackPanel Grid.Row="0" VerticalAlignment="Center" HorizontalAlignment="Center">
                <TextBlock x:Name="TxtTitle" FontSize="19" FontWeight="Bold" Foreground="#E3E3E3" TextAlignment="Center" TextWrapping="Wrap"/>
            </StackPanel>
            <StackPanel Grid.Row="1" Orientation="Horizontal" HorizontalAlignment="Center" Margin="0,22,0,0">
                <Button x:Name="BtnYes" Style="{StaticResource ModalBtn}" Width="116" Height="36" Margin="0,0,10,0" FontWeight="SemiBold"/>
                <Button x:Name="BtnNo" Style="{StaticResource ModalBtn}" Width="116" Height="36" FontWeight="SemiBold"/>
            </StackPanel>
        </Grid>
    </Border>
</Window>
'@
    $sr = New-Object System.IO.StringReader($rcXaml)
    $reader = [System.Xml.XmlReader]::Create($sr)
    $dlg = [Windows.Markup.XamlReader]::Load($reader)
    $dlg.Owner = $window
    $dlg.FlowDirection = if (Test-IsRtlLang) { 'RightToLeft' } else { 'LeftToRight' }

    $txtTitle = $dlg.FindName('TxtTitle')
    $btnYes = $dlg.FindName('BtnYes')
    $btnNo = $dlg.FindName('BtnNo')

    $txtTitle.Text = Get-UiText 'modalRebootTitle'
    $btnYes.Content = Get-UiText 'btnYes'
    $btnNo.Content = Get-UiText 'btnNo'

    $btnYes.Background = New-HexBrush '#F28B82'
    $btnYes.Foreground = New-HexBrush '#131314'
    $btnNo.Background = New-HexBrush '#282A2C'
    $btnNo.Foreground = New-HexBrush '#E3E3E3'

    $script:RebootConfirmFlag = $false
    $btnYes.Add_Click({ $script:RebootConfirmFlag = $true; $dlg.Close() })
    $btnNo.Add_Click({ $script:RebootConfirmFlag = $false; $dlg.Close() })
    [void]$dlg.ShowDialog()
    return $script:RebootConfirmFlag
}

# --- Reboot Required Prompt Modal (Restart Now: Yes / No) ---
function Show-RebootRequiredDialog {
    $rbXaml = @'
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation"
        xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        Title="Restart Required" Width="480" Height="224" WindowStartupLocation="CenterOwner"
        WindowStyle="None" AllowsTransparency="True" Background="Transparent" ResizeMode="NoResize">
    <Window.Resources>
        <Style x:Key="ModalBtn" TargetType="{x:Type Button}">
            <Setter Property="BorderThickness" Value="0"/>
            <Setter Property="Cursor" Value="Hand"/>
            <Setter Property="Template">
                <Setter.Value>
                    <ControlTemplate TargetType="{x:Type Button}">
                        <Border x:Name="Bd" Background="{TemplateBinding Background}" CornerRadius="10" Padding="{TemplateBinding Padding}">
                            <ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/>
                        </Border>
                        <ControlTemplate.Triggers>
                            <Trigger Property="IsMouseOver" Value="True">
                                <Setter TargetName="Bd" Property="Opacity" Value="0.88"/>
                            </Trigger>
                        </ControlTemplate.Triggers>
                    </ControlTemplate>
                </Setter.Value>
            </Setter>
        </Style>
    </Window.Resources>
    <Border Background="#1E1F20" CornerRadius="16" BorderBrush="#3C4043" BorderThickness="1" Padding="28">
        <Grid>
            <Grid.RowDefinitions>
                <RowDefinition Height="*"/>
                <RowDefinition Height="Auto"/>
            </Grid.RowDefinitions>
            <TextBlock x:Name="TxtMsg" Grid.Row="0" FontSize="14.5" FontWeight="Medium" Foreground="#E3E3E3" TextAlignment="Center" TextWrapping="Wrap" VerticalAlignment="Center" LineHeight="24"/>
            <StackPanel Grid.Row="1" Orientation="Horizontal" HorizontalAlignment="Center" Margin="0,22,0,0">
                <Button x:Name="BtnYes" Style="{StaticResource ModalBtn}" Width="116" Height="38" Margin="0,0,12,0" FontWeight="SemiBold" FontSize="13.5"/>
                <Button x:Name="BtnNo" Style="{StaticResource ModalBtn}" Width="116" Height="38" FontWeight="SemiBold" FontSize="13.5"/>
            </StackPanel>
        </Grid>
    </Border>
</Window>
'@
    $sr = New-Object System.IO.StringReader($rbXaml)
    $reader = [System.Xml.XmlReader]::Create($sr)
    $dlg = [Windows.Markup.XamlReader]::Load($reader)
    $dlg.Owner = $window
    $dlg.FlowDirection = if (Test-IsRtlLang) { 'RightToLeft' } else { 'LeftToRight' }

    $txtMsg = $dlg.FindName('TxtMsg')
    $btnYes = $dlg.FindName('BtnYes')
    $btnNo = $dlg.FindName('BtnNo')

    $txtMsg.Text = Get-UiText 'modalRebootRequiredMessage'
    $btnYes.Content = Get-UiText 'btnYes'
    $btnNo.Content = Get-UiText 'btnNo'

    $btnYes.Background = New-HexBrush '#8AB4F8'
    $btnYes.Foreground = New-HexBrush '#131314'
    $btnNo.Background = New-HexBrush '#282A2C'
    $btnNo.Foreground = New-HexBrush '#E3E3E3'

    $script:RebootNowFlag = $false
    $btnYes.Add_Click({ $script:RebootNowFlag = $true; $dlg.Close() })
    $btnNo.Add_Click({ $script:RebootNowFlag = $false; $dlg.Close() })
    [void]$dlg.ShowDialog()
    if ($script:RebootNowFlag) {
        cmd.exe /c "shutdown /r /t 0"
    }
}

# --- Google AI Dark Update Check & Progress Bar Modal ---
function Show-UpdateCheckDialog {
    $updXaml = @'
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation"
        xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        Title="Check Update" Width="460" Height="232" WindowStartupLocation="CenterOwner"
        WindowStyle="None" AllowsTransparency="True" Background="Transparent" ResizeMode="NoResize">
    <Window.Resources>
        <Style x:Key="ModalBtn" TargetType="{x:Type Button}">
            <Setter Property="BorderThickness" Value="0"/>
            <Setter Property="Cursor" Value="Hand"/>
            <Setter Property="Template">
                <Setter.Value>
                    <ControlTemplate TargetType="{x:Type Button}">
                        <Border x:Name="Bd" Background="{TemplateBinding Background}" CornerRadius="10" Padding="{TemplateBinding Padding}">
                            <ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/>
                        </Border>
                        <ControlTemplate.Triggers>
                            <Trigger Property="IsMouseOver" Value="True">
                                <Setter TargetName="Bd" Property="Opacity" Value="0.88"/>
                            </Trigger>
                            <Trigger Property="IsEnabled" Value="False">
                                <Setter TargetName="Bd" Property="Opacity" Value="0.4"/>
                            </Trigger>
                        </ControlTemplate.Triggers>
                    </ControlTemplate>
                </Setter.Value>
            </Setter>
        </Style>
        <Style x:Key="DarkProgressBar" TargetType="{x:Type ProgressBar}">
            <Setter Property="Height" Value="10"/>
            <Setter Property="Minimum" Value="0"/>
            <Setter Property="Maximum" Value="100"/>
            <Setter Property="Background" Value="#282A2C"/>
            <Setter Property="Foreground" Value="#8AB4F8"/>
            <Setter Property="Template">
                <Setter.Value>
                    <ControlTemplate TargetType="{x:Type ProgressBar}">
                        <Grid x:Name="TemplateRoot" SnapsToDevicePixels="True">
                            <Border x:Name="PART_Track" Background="{TemplateBinding Background}" CornerRadius="5"/>
                            <Border x:Name="PART_Indicator" HorizontalAlignment="Left" Background="{TemplateBinding Foreground}" CornerRadius="5"/>
                        </Grid>
                    </ControlTemplate>
                </Setter.Value>
            </Setter>
        </Style>
    </Window.Resources>
    <Border Background="#1E1F20" CornerRadius="16" BorderBrush="#3C4043" BorderThickness="1" Padding="26">
        <Grid>
            <Grid.RowDefinitions>
                <RowDefinition Height="Auto"/>
                <RowDefinition Height="*"/>
                <RowDefinition Height="Auto"/>
                <RowDefinition Height="Auto"/>
            </Grid.RowDefinitions>
            <TextBlock x:Name="TxtTitle" Grid.Row="0" FontSize="17" FontWeight="Bold" Foreground="#E3E3E3" TextAlignment="Center"/>
            <TextBlock x:Name="TxtStatus" Grid.Row="1" FontSize="13" Foreground="#9AA0A6" TextAlignment="Center" TextWrapping="Wrap" VerticalAlignment="Center" Margin="0,10,0,10"/>
            <Grid Grid.Row="2" Margin="0,2,0,18">
                <Grid.ColumnDefinitions>
                    <ColumnDefinition Width="*"/>
                    <ColumnDefinition Width="48"/>
                </Grid.ColumnDefinitions>
                <ProgressBar x:Name="PbUpdate" Grid.Column="0" Style="{StaticResource DarkProgressBar}" Value="0" VerticalAlignment="Center"/>
                <TextBlock x:Name="TxtPct" Grid.Column="1" Text="0%" FontFamily="Consolas" FontSize="12" Foreground="#8AB4F8" HorizontalAlignment="Right" VerticalAlignment="Center"/>
            </Grid>
            <Button x:Name="BtnClose" Grid.Row="3" Style="{StaticResource ModalBtn}" Width="116" Height="36" HorizontalAlignment="Center" FontWeight="SemiBold" IsEnabled="False"/>
        </Grid>
    </Border>
</Window>
'@
    $sr = New-Object System.IO.StringReader($updXaml)
    $reader = [System.Xml.XmlReader]::Create($sr)
    $dlg = [Windows.Markup.XamlReader]::Load($reader)
    $dlg.Owner = $window
    $dlg.FlowDirection = if (Test-IsRtlLang) { 'RightToLeft' } else { 'LeftToRight' }

    $txtTitle = $dlg.FindName('TxtTitle')
    $txtStatus = $dlg.FindName('TxtStatus')
    $pb = $dlg.FindName('PbUpdate')
    $txtPct = $dlg.FindName('TxtPct')
    $btnClose = $dlg.FindName('BtnClose')

    $txtTitle.Text = "$(Get-UiText 'updateDialogTitle') (v$($script:CurrentVersion))"
    $txtStatus.Text = Get-UiText 'updateChecking'
    $txtStatus.Foreground = New-HexBrush '#9AA0A6'
    $btnClose.Content = Get-UiText 'btnClose'
    $btnClose.Background = New-HexBrush '#282A2C'
    $btnClose.Foreground = New-HexBrush '#E3E3E3'
    $pb.Background = New-HexBrush '#282A2C'
    $pb.Foreground = New-HexBrush '#8AB4F8'

    $btnClose.Add_Click({ $dlg.Close() })

    $dlg.Add_ContentRendered({
        $dlg.Dispatcher.BeginInvoke([System.Windows.Threading.DispatcherPriority]::Background, [Action]{
            $tempFile = Join-Path $env:TEMP 'ServiceStudio_new.exe'
            try {
                # Force TLS 1.2 for GitHub HTTPS API and downloads (Windows 7/10/11)
                try {
                    [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
                } catch {
                    [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor 3072
                }

                # Resolve real running target: EXE mode takes priority over BAT mode (Launcher.cs passes SERVICESTUDIO_EXE_PATH)
                $CurrentExePath = if (-not [string]::IsNullOrWhiteSpace($env:SERVICESTUDIO_EXE_PATH) -and (Test-Path $env:SERVICESTUDIO_EXE_PATH)) {
                    $env:SERVICESTUDIO_EXE_PATH
                } else {
                    [System.Diagnostics.Process]::GetCurrentProcess().MainModule.FileName
                }

                $isRealExe = (-not [string]::IsNullOrWhiteSpace($CurrentExePath)) -and
                             (Test-Path $CurrentExePath) -and
                             $CurrentExePath.EndsWith('.exe', [StringComparison]::OrdinalIgnoreCase) -and
                             ($CurrentExePath -notmatch '\\(powershell|pwsh)\.exe$')

                $CurrentBatPath = if (-not [string]::IsNullOrWhiteSpace($env:BAT_SELF) -and (Test-Path $env:BAT_SELF) -and $env:BAT_SELF.EndsWith('.bat', [StringComparison]::OrdinalIgnoreCase)) {
                    $env:BAT_SELF
                } else {
                    ''
                }
                $isBatMode = (-not $isRealExe) -and (-not [string]::IsNullOrWhiteSpace($CurrentBatPath))
                $targetPath = if ($isRealExe) { $CurrentExePath } elseif ($isBatMode) { $CurrentBatPath } else { '' }
                $tempFile = Join-Path $env:TEMP $(if ($isBatMode) { 'ServiceStudio_new.bat' } else { 'ServiceStudio_new.exe' })

                if (Test-Path $tempFile) { Remove-Item -Path $tempFile -Force -ErrorAction SilentlyContinue }

                # Stage 1: Query GitHub Releases latest API with cache-busting timestamp
                $txtStatus.Text = Get-UiText 'updateChecking'
                $txtStatus.Foreground = New-HexBrush '#9AA0A6'
                $pb.Value = 10
                $txtPct.Text = '10%'
                Invoke-UiPump

                $ts = try { [DateTimeOffset]::UtcNow.ToUnixTimeSeconds() } catch { Get-Date -UFormat %s }
                $sep = if ($Script:GithubApiUrl.Contains('?')) { '&' } else { '?' }
                $apiUrl = "$($Script:GithubApiUrl)$($sep)t=$ts"

                $apiReq = [System.Net.HttpWebRequest]::Create($apiUrl)
                $apiReq.Method = 'GET'
                $apiReq.Timeout = 20000
                $apiReq.ReadWriteTimeout = 20000
                $apiReq.UserAgent = 'ServiceStudio-Universal-Updater/1.0'
                $apiReq.Accept = 'application/vnd.github+json'
                try { $apiReq.CachePolicy = New-Object System.Net.Cache.RequestCachePolicy([System.Net.Cache.RequestCacheLevel]::NoCacheNoStore) } catch { }

                $apiResp = $apiReq.GetResponse()
                $jsonText = ''
                try {
                    $srApi = New-Object System.IO.StreamReader($apiResp.GetResponseStream(), [System.Text.Encoding]::UTF8)
                    try { $jsonText = $srApi.ReadToEnd() } finally { $srApi.Dispose() }
                } finally {
                    $apiResp.Close()
                }

                $release = $jsonText | ConvertFrom-Json
                if ($null -eq $release) {
                    throw 'Empty release response from GitHub API.'
                }

                # Stage 1b: Strictly compare GitHub Release tag_name against local CurrentVersion
                $remoteTagRaw = [string]$release.tag_name
                $remoteVersion = Get-NormalizedAppVersion $remoteTagRaw
                if ([string]::IsNullOrWhiteSpace($remoteVersion)) {
                    throw "Invalid or missing GitHub release tag_name: $remoteTagRaw"
                }

                if ((Compare-AppVersions -LocalVer $script:CurrentVersion -RemoteVer $remoteVersion) -le 0) {
                    $pb.Value = 100
                    $txtPct.Text = '100%'
                    $txtStatus.Text = Get-UiText 'updateUpToDate'
                    $txtStatus.Foreground = New-HexBrush '#81C995'
                    $btnClose.IsEnabled = $true
                    return
                }

                if ([string]::IsNullOrWhiteSpace($targetPath)) {
                    $txtStatus.Text = (Get-UiText 'updateFailed').Replace('{error}', 'Cannot determine running .exe or .bat file path.')
                    $txtStatus.Foreground = New-HexBrush '#FDD663'
                    $pb.Value = 0
                    $txtPct.Text = '0%'
                    $btnClose.IsEnabled = $true
                    return
                }

                $targetAsset = $null
                $preferredAssetName = if ($isBatMode) { 'ServiceStudio_Universal.bat' } else { 'ServiceStudio_Universal.exe' }
                if ($null -ne $release.assets) {
                    foreach ($a in $release.assets) {
                        if ([string]$a.name -eq $preferredAssetName) {
                            $targetAsset = $a
                            break
                        }
                    }
                    # For .bat mode, fall back to any .bat asset uploaded to the release
                    if ($null -eq $targetAsset -and $isBatMode) {
                        foreach ($a in $release.assets) {
                            if (([string]$a.name).EndsWith('.bat', [StringComparison]::OrdinalIgnoreCase)) {
                                $targetAsset = $a
                                break
                            }
                        }
                    }
                }
                if ($null -eq $targetAsset -or [string]::IsNullOrWhiteSpace([string]$targetAsset.browser_download_url)) {
                    if ($isBatMode) {
                        throw "Release v$remoteVersion does not include a .bat asset. Please upload ServiceStudio_Universal.bat to the GitHub Release."
                    }
                    throw 'Release asset ServiceStudio_Universal.exe not found.'
                }

                $downloadUrl = [string]$targetAsset.browser_download_url
                $cloudSize = [int64]0
                try { $cloudSize = [int64]$targetAsset.size } catch { $cloudSize = 0 }

                # Stage 2: Download newer release asset with live 0% -> 100% progress bar
                $txtStatus.Text = Get-UiText 'updateDownloading'
                $txtStatus.Foreground = New-HexBrush '#8AB4F8'
                $pb.Value = 0
                $txtPct.Text = '0%'
                Invoke-UiPump

                $dlReq = [System.Net.HttpWebRequest]::Create($downloadUrl)
                $dlReq.Method = 'GET'
                $dlReq.AllowAutoRedirect = $true
                $dlReq.Timeout = 60000
                $dlReq.ReadWriteTimeout = 60000
                $dlReq.UserAgent = 'ServiceStudio-Universal-Updater/1.0'
                try { $dlReq.CachePolicy = New-Object System.Net.Cache.RequestCachePolicy([System.Net.Cache.RequestCacheLevel]::NoCacheNoStore) } catch { }

                $dlResp = $dlReq.GetResponse()
                $totalBytes = if ($dlResp.ContentLength -gt 0) { [int64]$dlResp.ContentLength } else { $cloudSize }
                $inStream = $dlResp.GetResponseStream()
                $outStream = [System.IO.File]::Create($tempFile)
                try {
                    $buffer = New-Object byte[] 16384
                    $readTotal = 0L
                    $lastPct = -1
                    while ($true) {
                        $read = $inStream.Read($buffer, 0, $buffer.Length)
                        if ($read -le 0) { break }
                        $outStream.Write($buffer, 0, $read)
                        $readTotal += $read
                        if ($totalBytes -gt 0) {
                            $pct = [int][Math]::Min(100, [Math]::Round(($readTotal * 100.0) / $totalBytes))
                        } else {
                            $pct = [int][Math]::Min(95, 5 + [Math]::Floor($readTotal / 32768))
                        }
                        if ($pct -ne $lastPct) {
                            $lastPct = $pct
                            $pb.Value = $pct
                            $txtPct.Text = "$pct%"
                            Invoke-UiPump
                        }
                    }
                } finally {
                    $outStream.Dispose()
                    $inStream.Dispose()
                    $dlResp.Close()
                }

                $pb.Value = 100
                $txtPct.Text = '100%'
                Invoke-UiPump

                # Sanity check: verify downloaded asset is a valid PE executable (.exe) or ServiceStudio script (.bat) & size matches
                $dlInfo = Get-Item -Path $tempFile -ErrorAction SilentlyContinue
                $isValidFile = $false
                if ($null -ne $dlInfo -and $dlInfo.Length -ge 4096) {
                    if ($cloudSize -le 0 -or $dlInfo.Length -eq $cloudSize) {
                        if ($isBatMode) {
                            $batContent = [System.IO.File]::ReadAllText($tempFile, [System.Text.Encoding]::UTF8)
                            $expectedMarker = '::#__PS_' + 'PAYLOAD_START__'
                            if ($batContent.Contains($expectedMarker)) { $isValidFile = $true }
                        } else {
                            $hdr = New-Object byte[] 2
                            $fsChk = [System.IO.File]::OpenRead($tempFile)
                            try {
                                [void]$fsChk.Read($hdr, 0, 2)
                                if ($hdr[0] -eq 0x4D -and $hdr[1] -eq 0x5A) { $isValidFile = $true }
                            } finally {
                                $fsChk.Dispose()
                            }
                        }
                    }
                }
                if (-not $isValidFile) {
                    Remove-Item -Path $tempFile -Force -ErrorAction SilentlyContinue
                    $txtStatus.Text = Get-UiText 'updateInvalidFile'
                    $txtStatus.Foreground = New-HexBrush '#F28B82'
                    $btnClose.IsEnabled = $true
                    return
                }

                # Record exact GitHub release version so relaunched app applies the real tag version (no blind +1 loop)
                Set-AppPendingVersion -Ver $remoteVersion

                # Stage 3: Replacing file, then immediately close & relaunch with --updated
                $txtStatus.Text = Get-UiText 'updateApplying'
                $txtStatus.Foreground = New-HexBrush '#81C995'
                Invoke-UiPump
                Start-Sleep -Milliseconds 350

                $q = [string][char]34
                $cmdLine = '/c ' + $q + 'ping 127.0.0.1 -n 2 >nul & move /y ' + $q + $tempFile + $q + ' ' + $q + $targetPath + $q + ' & start ' + $q + $q + ' ' + $q + $targetPath + $q + ' --updated' + $q
                Start-Process -FilePath 'cmd.exe' -ArgumentList $cmdLine -WindowStyle Hidden
                [Environment]::Exit(0)
            } catch {
                if (Test-Path $tempFile) { Remove-Item -Path $tempFile -Force -ErrorAction SilentlyContinue }
                $txtStatus.Text = (Get-UiText 'updateFailed').Replace('{error}', $_.Exception.Message)
                $txtStatus.Foreground = New-HexBrush '#F28B82'
                $btnClose.IsEnabled = $true
            }
        }) | Out-Null
    })

    [void]$dlg.ShowDialog()
}

# --- One-Time Update Complete Notification Modal (shown after --updated relaunch) ---
function Show-UpdateCompleteDialog {
    param([string]$Version)
    $doneXaml = @'
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation"
        xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        Title="Update Complete" Width="460" Height="212" WindowStartupLocation="CenterOwner"
        WindowStyle="None" AllowsTransparency="True" Background="Transparent" ResizeMode="NoResize">
    <Window.Resources>
        <Style x:Key="ModalBtn" TargetType="{x:Type Button}">
            <Setter Property="BorderThickness" Value="0"/>
            <Setter Property="Cursor" Value="Hand"/>
            <Setter Property="Template">
                <Setter.Value>
                    <ControlTemplate TargetType="{x:Type Button}">
                        <Border x:Name="Bd" Background="{TemplateBinding Background}" CornerRadius="10" Padding="{TemplateBinding Padding}">
                            <ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/>
                        </Border>
                        <ControlTemplate.Triggers>
                            <Trigger Property="IsMouseOver" Value="True">
                                <Setter TargetName="Bd" Property="Opacity" Value="0.88"/>
                            </Trigger>
                        </ControlTemplate.Triggers>
                    </ControlTemplate>
                </Setter.Value>
            </Setter>
        </Style>
    </Window.Resources>
    <Border Background="#1E1F20" CornerRadius="16" BorderBrush="#3C4043" BorderThickness="1" Padding="28">
        <Grid>
            <Grid.RowDefinitions>
                <RowDefinition Height="*"/>
                <RowDefinition Height="Auto"/>
            </Grid.RowDefinitions>
            <TextBlock x:Name="TxtTitle" Grid.Row="0" FontSize="17" FontWeight="Bold" Foreground="#E3E3E3" TextAlignment="Center" TextWrapping="Wrap" VerticalAlignment="Center"/>
            <Button x:Name="BtnOk" Grid.Row="1" Style="{StaticResource ModalBtn}" Width="124" Height="38" HorizontalAlignment="Center" Margin="0,20,0,0" FontWeight="SemiBold" FontSize="13.5"/>
        </Grid>
    </Border>
</Window>
'@
    $sr = New-Object System.IO.StringReader($doneXaml)
    $reader = [System.Xml.XmlReader]::Create($sr)
    $dlg = [Windows.Markup.XamlReader]::Load($reader)
    $dlg.Owner = $window
    $dlg.FlowDirection = if (Test-IsRtlLang) { 'RightToLeft' } else { 'LeftToRight' }

    $txtTitle = $dlg.FindName('TxtTitle')
    $btnOk = $dlg.FindName('BtnOk')

    $txtTitle.Text = (Get-UiText 'updateDoneTitle').Replace('{version}', $Version)
    $btnOk.Content = Get-UiText 'btnOk'
    $btnOk.Background = New-HexBrush '#8AB4F8'
    $btnOk.Foreground = New-HexBrush '#131314'

    $btnOk.Add_Click({
        Set-AppNotifiedVersion -Ver $Version
        $dlg.Close()
    })
    [void]$dlg.ShowDialog()
}

# --- Custom Google AI Studio Dark Selective Restore Modal (Track B) ---
function Show-SelectiveRestoreDialog {
    $records = @(Load-UninstalledRecords)
    $resXaml = @'
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation"
        xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        Title="Selective Restore" Width="560" Height="460" WindowStartupLocation="CenterOwner"
        WindowStyle="None" AllowsTransparency="True" Background="Transparent" ResizeMode="NoResize">
    <Window.Resources>
        <Style x:Key="ModalBtn" TargetType="{x:Type Button}">
            <Setter Property="BorderThickness" Value="0"/>
            <Setter Property="Cursor" Value="Hand"/>
            <Setter Property="Template">
                <Setter.Value>
                    <ControlTemplate TargetType="{x:Type Button}">
                        <Border x:Name="Bd" Background="{TemplateBinding Background}" CornerRadius="10" Padding="{TemplateBinding Padding}">
                            <ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/>
                        </Border>
                        <ControlTemplate.Triggers>
                            <Trigger Property="IsMouseOver" Value="True">
                                <Setter TargetName="Bd" Property="Opacity" Value="0.88"/>
                            </Trigger>
                        </ControlTemplate.Triggers>
                    </ControlTemplate>
                </Setter.Value>
            </Setter>
        </Style>
        <Style x:Key="DarkCheck" TargetType="{x:Type CheckBox}">
            <Setter Property="Foreground" Value="#E3E3E3"/>
            <Setter Property="Cursor" Value="Hand"/>
            <Setter Property="Template">
                <Setter.Value>
                    <ControlTemplate TargetType="{x:Type CheckBox}">
                        <StackPanel Orientation="Horizontal" VerticalAlignment="Center">
                            <Border x:Name="Box" Width="17" Height="17" CornerRadius="4" Background="#1E1F20" BorderBrush="#5F6368" BorderThickness="1.2" Margin="0,0,10,0">
                                <Path x:Name="Mark" Data="M 3,8.5 L 6.5,12 L 13.5,4.5" Stroke="#131314" StrokeThickness="2" Visibility="Collapsed"/>
                            </Border>
                            <ContentPresenter VerticalAlignment="Center"/>
                        </StackPanel>
                        <ControlTemplate.Triggers>
                            <Trigger Property="IsChecked" Value="True">
                                <Setter TargetName="Box" Property="Background" Value="#8AB4F8"/>
                                <Setter TargetName="Box" Property="BorderBrush" Value="#8AB4F8"/>
                                <Setter TargetName="Mark" Property="Visibility" Value="Visible"/>
                            </Trigger>
                        </ControlTemplate.Triggers>
                    </ControlTemplate>
                </Setter.Value>
            </Setter>
        </Style>
    </Window.Resources>
    <Border Background="#1E1F20" CornerRadius="16" BorderBrush="#3C4043" BorderThickness="1" Padding="24">
        <Grid>
            <Grid.RowDefinitions>
                <RowDefinition Height="Auto"/>
                <RowDefinition Height="Auto"/>
                <RowDefinition Height="*"/>
                <RowDefinition Height="Auto"/>
            </Grid.RowDefinitions>
            <StackPanel Grid.Row="0">
                <TextBlock x:Name="TxtHeading" FontSize="17" FontWeight="Bold" Foreground="#E3E3E3"/>
                <TextBlock x:Name="TxtDesc" FontSize="12" Foreground="#9AA0A6" Margin="0,6,0,0" TextWrapping="Wrap"/>
            </StackPanel>
            <StackPanel Grid.Row="1" Orientation="Horizontal" Margin="0,14,0,10">
                <Button x:Name="BtnAll" Style="{StaticResource ModalBtn}" Padding="14,7" Margin="0,0,8,0"/>
                <Button x:Name="BtnNone" Style="{StaticResource ModalBtn}" Padding="14,7"/>
            </StackPanel>
            <Border Grid.Row="2" Background="#131314" CornerRadius="12" Padding="12">
                <ScrollViewer VerticalScrollBarVisibility="Auto">
                    <StackPanel x:Name="ListPanel"/>
                </ScrollViewer>
            </Border>
            <StackPanel Grid.Row="3" Orientation="Horizontal" HorizontalAlignment="Right" Margin="0,16,0,0">
                <Button x:Name="BtnCancel" Style="{StaticResource ModalBtn}" Padding="16,8" Margin="0,0,10,0"/>
                <Button x:Name="BtnConfirm" Style="{StaticResource ModalBtn}" Padding="18,8" FontWeight="SemiBold"/>
            </StackPanel>
        </Grid>
    </Border>
</Window>
'@
    $sr = New-Object System.IO.StringReader($resXaml)
    $reader = [System.Xml.XmlReader]::Create($sr)
    $dlg = [Windows.Markup.XamlReader]::Load($reader)
    $dlg.Owner = $window
    $dlg.FlowDirection = if (Test-IsRtlLang) { 'RightToLeft' } else { 'LeftToRight' }

    $dlg.FindName('TxtHeading').Text = Get-UiText 'modalRestoreTitle'
    $dlg.FindName('TxtDesc').Text = Get-UiText 'modalRestoreDesc'

    $btnAll = $dlg.FindName('BtnAll')
    $btnNone = $dlg.FindName('BtnNone')
    $btnCancel = $dlg.FindName('BtnCancel')
    $btnConfirm = $dlg.FindName('BtnConfirm')

    $btnAll.Content = Get-UiText 'btnSelectAll'
    $btnNone.Content = Get-UiText 'btnDeselectAll'
    $btnCancel.Content = Get-UiText 'btnCancel'
    $btnConfirm.Content = Get-UiText 'btnConfirmRestoreSelected'

    $btnAll.Background = New-HexBrush '#282A2C'
    $btnAll.Foreground = New-HexBrush '#E3E3E3'
    $btnNone.Background = New-HexBrush '#282A2C'
    $btnNone.Foreground = New-HexBrush '#E3E3E3'
    $btnCancel.Background = New-HexBrush '#282A2C'
    $btnCancel.Foreground = New-HexBrush '#E3E3E3'
    $btnConfirm.Background = New-HexBrush '#8AB4F8'
    $btnConfirm.Foreground = New-HexBrush '#131314'

    $panel = $dlg.FindName('ListPanel')
    $cbStyle = $dlg.FindResource('DarkCheck')
    $boxes = New-Object System.Collections.ArrayList

    if ($records.Count -eq 0) {
        $empty = New-Object System.Windows.Controls.TextBlock
        $empty.Text = Get-UiText 'modalRestoreEmpty'
        $empty.Foreground = New-HexBrush '#9AA0A6'
        $empty.Margin = New-Object System.Windows.Thickness(6)
        [void]$panel.Children.Add($empty)
    } else {
        foreach ($r in $records) {
            $cb = New-Object System.Windows.Controls.CheckBox
            $cb.Style = $cbStyle
            $cb.IsChecked = $true
            $cb.Tag = $r
            $cb.Margin = New-Object System.Windows.Thickness(4, 7, 4, 7)
            $kindLabel = if ($r.kind -eq 'core') { Get-UiText 'kindCoreComponent' } else { Get-UiText 'kindUwpApp' }
            $cb.Content = "[$kindLabel] $($r.name)"
            [void]$panel.Children.Add($cb)
            [void]$boxes.Add($cb)
        }
    }

    $btnAll.Add_Click({ foreach ($b in $boxes) { $b.IsChecked = $true } })
    $btnNone.Add_Click({ foreach ($b in $boxes) { $b.IsChecked = $false } })
    $btnCancel.Add_Click({ $dlg.Close() })
    $btnConfirm.Add_Click({
        $script:PendingReboot = $false
        foreach ($b in $boxes) {
            if ($b.IsChecked -eq $true) {
                $rec = $b.Tag
                if ($rec.kind -eq 'core') {
                    Restore-CoreComponent -ComponentId $rec.id
                } elseif ($rec.kind -eq 'appx') {
                    if ($rec.originalPath -and (Test-Path $rec.originalPath)) {
                        Add-AppxPackage -DisableDevelopmentMode -Register $rec.originalPath -ErrorAction SilentlyContinue
                    } elseif (Get-Command winget -ErrorAction SilentlyContinue) {
                        & winget.exe install --name $rec.name --accept-package-agreements --accept-source-agreements | Out-Null
                    }
                    Remove-UninstalledRecord -Kind 'appx' -Id $rec.id
                }
            }
        }
        Update-CoreComponentStates
        Scan-AllServices
        Scan-AllApps
        Refresh-CoreCards
        Update-SidebarCounts
        Refresh-Lists
        $dlg.Close()
        if ($script:PendingReboot) {
            $script:PendingReboot = $false
            Show-RebootRequiredDialog
        }
    })

    [void]$dlg.ShowDialog()
}

# --- Main Google AI Studio Dark 3-Column WPF Window (Pixel-Matched to Web UI) ---
# Note: No subtitle below ServiceStudio, and NO "Export Single .bat" button inside .bat!
$mainXaml = @'
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation"
        xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        Title="ServiceStudio Universal" Width="1380" Height="860" MinWidth="1120" MinHeight="680"
        WindowStartupLocation="CenterScreen" Background="#131314" Foreground="#E3E3E3"
        FontFamily="Segoe UI, Microsoft JhengHei UI, sans-serif">
    <Window.Resources>
        <!-- Slim Dark ScrollBar -->
        <Style TargetType="{x:Type ScrollBar}">
            <Setter Property="Background" Value="Transparent"/>
            <Setter Property="Width" Value="8"/>
            <Setter Property="MinWidth" Value="8"/>
            <Setter Property="Template">
                <Setter.Value>
                    <ControlTemplate TargetType="{x:Type ScrollBar}">
                        <Grid Background="Transparent">
                            <Track x:Name="PART_Track" IsDirectionReversed="True">
                                <Track.Thumb>
                                    <Thumb>
                                        <Thumb.Template>
                                            <ControlTemplate TargetType="{x:Type Thumb}">
                                                <Border x:Name="ThumbBd" Background="#3C4043" CornerRadius="4" Margin="1"/>
                                                <ControlTemplate.Triggers>
                                                    <Trigger Property="IsMouseOver" Value="True">
                                                        <Setter TargetName="ThumbBd" Property="Background" Value="#5F6368"/>
                                                    </Trigger>
                                                </ControlTemplate.Triggers>
                                            </ControlTemplate>
                                        </Thumb.Template>
                                    </Thumb>
                                </Track.Thumb>
                            </Track>
                        </Grid>
                    </ControlTemplate>
                </Setter.Value>
            </Setter>
            <Style.Triggers>
                <Trigger Property="Orientation" Value="Horizontal">
                    <Setter Property="Width" Value="Auto"/>
                    <Setter Property="MinWidth" Value="0"/>
                    <Setter Property="Height" Value="8"/>
                    <Setter Property="MinHeight" Value="8"/>
                    <Setter Property="Template">
                        <Setter.Value>
                            <ControlTemplate TargetType="{x:Type ScrollBar}">
                                <Grid Background="Transparent">
                                    <Track x:Name="PART_Track" IsDirectionReversed="False">
                                        <Track.Thumb>
                                            <Thumb>
                                                <Thumb.Template>
                                                    <ControlTemplate TargetType="{x:Type Thumb}">
                                                        <Border x:Name="ThumbBd" Background="#3C4043" CornerRadius="4" Margin="1"/>
                                                        <ControlTemplate.Triggers>
                                                            <Trigger Property="IsMouseOver" Value="True">
                                                                <Setter TargetName="ThumbBd" Property="Background" Value="#5F6368"/>
                                                            </Trigger>
                                                        </ControlTemplate.Triggers>
                                                    </ControlTemplate>
                                                </Thumb.Template>
                                            </Thumb>
                                        </Track.Thumb>
                                    </Track>
                                </Grid>
                            </ControlTemplate>
                        </Setter.Value>
                    </Setter>
                </Trigger>
            </Style.Triggers>
        </Style>

        <!-- Rounded Flat Dark Button -->
        <Style x:Key="DarkBtn" TargetType="{x:Type Button}">
            <Setter Property="Background" Value="#282A2C"/>
            <Setter Property="Foreground" Value="#E3E3E3"/>
            <Setter Property="BorderThickness" Value="0"/>
            <Setter Property="FontSize" Value="12"/>
            <Setter Property="FontWeight" Value="Medium"/>
            <Setter Property="Padding" Value="12,8"/>
            <Setter Property="Cursor" Value="Hand"/>
            <Setter Property="Template">
                <Setter.Value>
                    <ControlTemplate TargetType="{x:Type Button}">
                        <Border x:Name="Bd" Background="{TemplateBinding Background}" CornerRadius="10" Padding="{TemplateBinding Padding}">
                            <ContentPresenter HorizontalAlignment="{TemplateBinding HorizontalContentAlignment}" VerticalAlignment="Center"/>
                        </Border>
                        <ControlTemplate.Triggers>
                            <Trigger Property="IsMouseOver" Value="True">
                                <Setter TargetName="Bd" Property="Opacity" Value="0.86"/>
                            </Trigger>
                            <Trigger Property="IsPressed" Value="True">
                                <Setter TargetName="Bd" Property="Opacity" Value="0.72"/>
                            </Trigger>
                            <Trigger Property="IsEnabled" Value="False">
                                <Setter TargetName="Bd" Property="Opacity" Value="0.38"/>
                                <Setter Property="Cursor" Value="Arrow"/>
                            </Trigger>
                        </ControlTemplate.Triggers>
                    </ControlTemplate>
                </Setter.Value>
            </Setter>
        </Style>

        <!-- Pill Toolbar Button (Rescan) -->
        <Style x:Key="PillBtn" TargetType="{x:Type Button}">
            <Setter Property="Background" Value="#1E1F20"/>
            <Setter Property="Foreground" Value="#E3E3E3"/>
            <Setter Property="BorderBrush" Value="#2F3134"/>
            <Setter Property="BorderThickness" Value="1"/>
            <Setter Property="FontSize" Value="12.5"/>
            <Setter Property="FontWeight" Value="Medium"/>
            <Setter Property="Padding" Value="16,0"/>
            <Setter Property="Cursor" Value="Hand"/>
            <Setter Property="Template">
                <Setter.Value>
                    <ControlTemplate TargetType="{x:Type Button}">
                        <Border x:Name="Bd" Background="{TemplateBinding Background}" BorderBrush="{TemplateBinding BorderBrush}" BorderThickness="{TemplateBinding BorderThickness}" CornerRadius="18" Padding="{TemplateBinding Padding}">
                            <ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/>
                        </Border>
                        <ControlTemplate.Triggers>
                            <Trigger Property="IsMouseOver" Value="True">
                                <Setter TargetName="Bd" Property="Background" Value="#282A2C"/>
                            </Trigger>
                        </ControlTemplate.Triggers>
                    </ControlTemplate>
                </Setter.Value>
            </Setter>
        </Style>

        <!-- Sidebar Navigation Button -->
        <Style x:Key="NavBtn" TargetType="{x:Type Button}">
            <Setter Property="Background" Value="Transparent"/>
            <Setter Property="Foreground" Value="#C4C7C5"/>
            <Setter Property="BorderThickness" Value="0"/>
            <Setter Property="HorizontalContentAlignment" Value="Stretch"/>
            <Setter Property="Padding" Value="12,10"/>
            <Setter Property="Margin" Value="0,1.5"/>
            <Setter Property="Cursor" Value="Hand"/>
            <Setter Property="Template">
                <Setter.Value>
                    <ControlTemplate TargetType="{x:Type Button}">
                        <Border x:Name="Bd" Background="{TemplateBinding Background}" CornerRadius="12">
                            <Grid>
                                <Border x:Name="HoverBd" Background="#FFFFFF" Opacity="0" CornerRadius="12" IsHitTestVisible="False"/>
                                <Border Padding="{TemplateBinding Padding}">
                                    <ContentPresenter HorizontalAlignment="Stretch" VerticalAlignment="Center"/>
                                </Border>
                            </Grid>
                        </Border>
                        <ControlTemplate.Triggers>
                            <Trigger Property="IsMouseOver" Value="True">
                                <Setter TargetName="HoverBd" Property="Opacity" Value="0.06"/>
                            </Trigger>
                            <Trigger Property="IsPressed" Value="True">
                                <Setter TargetName="HoverBd" Property="Opacity" Value="0.11"/>
                            </Trigger>
                        </ControlTemplate.Triggers>
                    </ControlTemplate>
                </Setter.Value>
            </Setter>
        </Style>

        <!-- Dark Global Language ComboBox -->
        <Style x:Key="DarkComboItem" TargetType="{x:Type ComboBoxItem}">
            <Setter Property="Foreground" Value="#E3E3E3"/>
            <Setter Property="Background" Value="Transparent"/>
            <Setter Property="Padding" Value="12,8"/>
            <Setter Property="FontSize" Value="12.5"/>
            <Setter Property="Cursor" Value="Hand"/>
            <Setter Property="Template">
                <Setter.Value>
                    <ControlTemplate TargetType="{x:Type ComboBoxItem}">
                        <Border x:Name="Bd" Background="{TemplateBinding Background}" CornerRadius="8" Margin="4,1" Padding="{TemplateBinding Padding}">
                            <ContentPresenter VerticalAlignment="Center"/>
                        </Border>
                        <ControlTemplate.Triggers>
                            <Trigger Property="IsHighlighted" Value="True">
                                <Setter TargetName="Bd" Property="Background" Value="#282A2C"/>
                            </Trigger>
                            <Trigger Property="IsSelected" Value="True">
                                <Setter TargetName="Bd" Property="Background" Value="#23334B"/>
                                <Setter Property="Foreground" Value="#8AB4F8"/>
                            </Trigger>
                        </ControlTemplate.Triggers>
                    </ControlTemplate>
                </Setter.Value>
            </Setter>
        </Style>

        <Style x:Key="DarkCombo" TargetType="{x:Type ComboBox}">
            <Setter Property="Foreground" Value="#E3E3E3"/>
            <Setter Property="Background" Value="#1E1F20"/>
            <Setter Property="BorderBrush" Value="#2F3134"/>
            <Setter Property="ItemContainerStyle" Value="{StaticResource DarkComboItem}"/>
            <Setter Property="FontSize" Value="12.5"/>
            <Setter Property="FontWeight" Value="Medium"/>
            <Setter Property="Cursor" Value="Hand"/>
            <Setter Property="Template">
                <Setter.Value>
                    <ControlTemplate TargetType="{x:Type ComboBox}">
                        <Grid>
                            <ToggleButton x:Name="ToggleBtn" Focusable="False" ClickMode="Press"
                                          IsChecked="{Binding IsDropDownOpen, Mode=TwoWay, RelativeSource={RelativeSource TemplatedParent}}">
                                <ToggleButton.Template>
                                    <ControlTemplate TargetType="{x:Type ToggleButton}">
                                        <Border x:Name="Bd" Background="#1E1F20" BorderBrush="#2F3134" BorderThickness="1" CornerRadius="18" Padding="14,0,12,0">
                                            <Grid>
                                                <Grid.ColumnDefinitions>
                                                    <ColumnDefinition Width="Auto"/>
                                                    <ColumnDefinition Width="*"/>
                                                    <ColumnDefinition Width="Auto"/>
                                                </Grid.ColumnDefinitions>
                                                <Viewbox Grid.Column="0" Width="14" Height="14" Margin="0,0,7,0" VerticalAlignment="Center" IsHitTestVisible="False">
                                                    <Canvas Width="24" Height="24">
                                                        <Ellipse Canvas.Left="2" Canvas.Top="2" Width="20" Height="20" Stroke="#8AB4F8" StrokeThickness="2"/>
                                                        <Path Data="M2,12 H22 M12,2 A15.3,15.3 0 0,1 16,12 A15.3,15.3 0 0,1 12,22 A15.3,15.3 0 0,1 8,12 A15.3,15.3 0 0,1 12,2 Z" Stroke="#8AB4F8" StrokeThickness="1.8" StrokeStartLineCap="Round" StrokeEndLineCap="Round"/>
                                                    </Canvas>
                                                </Viewbox>
                                                <Path Grid.Column="2" Data="M 0,0 L 4,4 L 8,0" Stroke="#9AA0A6" StrokeThickness="1.5" VerticalAlignment="Center" Margin="8,1,0,0" IsHitTestVisible="False"/>
                                            </Grid>
                                        </Border>
                                        <ControlTemplate.Triggers>
                                            <Trigger Property="IsMouseOver" Value="True">
                                                <Setter TargetName="Bd" Property="Background" Value="#282A2C"/>
                                            </Trigger>
                                        </ControlTemplate.Triggers>
                                    </ControlTemplate>
                                </ToggleButton.Template>
                            </ToggleButton>
                            <ContentPresenter x:Name="ContentSite" IsHitTestVisible="False" Margin="34,0,28,0"
                                              VerticalAlignment="Center" HorizontalAlignment="Left"
                                              Content="{TemplateBinding SelectionBoxItem}"
                                              ContentTemplate="{TemplateBinding SelectionBoxItemTemplate}"/>
                            <Popup x:Name="Popup" Placement="Bottom" IsOpen="{TemplateBinding IsDropDownOpen}" AllowsTransparency="True" Focusable="False" PopupAnimation="Fade">
                                <Border Background="#1E1F20" BorderBrush="#3C4043" BorderThickness="1" CornerRadius="12" Margin="0,4,0,0" Padding="2,4"
                                        MinWidth="{Binding ActualWidth, RelativeSource={RelativeSource TemplatedParent}}" MaxHeight="420">
                                    <ScrollViewer VerticalScrollBarVisibility="Auto">
                                        <StackPanel IsItemsHost="True"/>
                                    </ScrollViewer>
                                </Border>
                            </Popup>
                        </Grid>
                    </ControlTemplate>
                </Setter.Value>
            </Setter>
        </Style>

        <!-- Dark DataGrid Styling (Matches Web Table, Zero Aero2 White Chrome) -->
        <Style x:Key="DarkGridHeader" TargetType="{x:Type DataGridColumnHeader}">
            <Setter Property="Background" Value="#1E1F20"/>
            <Setter Property="Foreground" Value="#9AA0A6"/>
            <Setter Property="FontSize" Value="11.5"/>
            <Setter Property="FontWeight" Value="Medium"/>
            <Setter Property="Padding" Value="12,10"/>
            <Setter Property="BorderBrush" Value="#2D2F31"/>
            <Setter Property="BorderThickness" Value="0,0,0,1"/>
            <Setter Property="HorizontalContentAlignment" Value="Left"/>
            <Setter Property="Template">
                <Setter.Value>
                    <ControlTemplate TargetType="{x:Type DataGridColumnHeader}">
                        <Border x:Name="HdrBd" Background="{TemplateBinding Background}" BorderBrush="{TemplateBinding BorderBrush}" BorderThickness="{TemplateBinding BorderThickness}" Padding="{TemplateBinding Padding}">
                            <ContentPresenter HorizontalAlignment="{TemplateBinding HorizontalContentAlignment}" VerticalAlignment="Center"/>
                        </Border>
                        <ControlTemplate.Triggers>
                            <Trigger Property="IsMouseOver" Value="True">
                                <Setter TargetName="HdrBd" Property="Background" Value="#252729"/>
                            </Trigger>
                        </ControlTemplate.Triggers>
                    </ControlTemplate>
                </Setter.Value>
            </Setter>
        </Style>

        <Style x:Key="DarkGridCell" TargetType="{x:Type DataGridCell}">
            <Setter Property="Background" Value="Transparent"/>
            <Setter Property="BorderThickness" Value="0"/>
            <Setter Property="Padding" Value="12,9"/>
            <Setter Property="FocusVisualStyle" Value="{x:Null}"/>
            <Setter Property="Template">
                <Setter.Value>
                    <ControlTemplate TargetType="{x:Type DataGridCell}">
                        <Border Background="{TemplateBinding Background}" Padding="{TemplateBinding Padding}">
                            <ContentPresenter VerticalAlignment="Center"/>
                        </Border>
                    </ControlTemplate>
                </Setter.Value>
            </Setter>
        </Style>

        <Style x:Key="DarkGridRow" TargetType="{x:Type DataGridRow}">
            <Setter Property="Background" Value="#1E1F20"/>
            <Setter Property="Foreground" Value="#E3E3E3"/>
            <Setter Property="FontSize" Value="12.5"/>
            <Setter Property="BorderBrush" Value="#27292B"/>
            <Setter Property="BorderThickness" Value="0,0,0,1"/>
            <Setter Property="Cursor" Value="Hand"/>
            <Style.Triggers>
                <Trigger Property="IsMouseOver" Value="True">
                    <Setter Property="Background" Value="#272B33"/>
                </Trigger>
                <Trigger Property="IsSelected" Value="True">
                    <Setter Property="Background" Value="#20344F"/>
                    <Setter Property="BorderBrush" Value="#355783"/>
                    <Setter Property="Foreground" Value="#F1F5FF"/>
                </Trigger>
                <MultiTrigger>
                    <MultiTrigger.Conditions>
                        <Condition Property="IsSelected" Value="True"/>
                        <Condition Property="IsMouseOver" Value="True"/>
                    </MultiTrigger.Conditions>
                    <Setter Property="Background" Value="#274162"/>
                    <Setter Property="BorderBrush" Value="#466FA3"/>
                </MultiTrigger>
            </Style.Triggers>
        </Style>
    </Window.Resources>

    <Grid>
        <Grid.ColumnDefinitions>
            <ColumnDefinition Width="268"/>
            <ColumnDefinition Width="*"/>
            <ColumnDefinition Width="292"/>
        </Grid.ColumnDefinitions>

        <!-- LEFT SIDEBAR (Matches Web Sidebar Exactly - No Subtitle, No Export .bat Button) -->
        <Border Grid.Column="0" Background="#1E1F20" BorderBrush="#2D2F31" BorderThickness="0,0,1,0" Padding="14">
            <DockPanel LastChildFill="True">
                <!-- Bold App Title with Oval Outlined Version Badge on the Right (Subtitle Removed) -->
                <StackPanel Orientation="Horizontal" DockPanel.Dock="Top" Margin="8,4,8,20">
                    <TextBlock Text="ServiceStudio" FontSize="19" FontWeight="Bold" Foreground="#E3E3E3" VerticalAlignment="Center"/>
                    <Border Background="Transparent" BorderBrush="#998AB4F8" BorderThickness="1" CornerRadius="10" Padding="7,2" Margin="8,1,0,0" VerticalAlignment="Center" FlowDirection="LeftToRight">
                        <TextBlock x:Name="TxtAppVersion" Text="v1.0.0" FontSize="11" FontWeight="Medium" Foreground="#8AB4F8" VerticalAlignment="Center" FlowDirection="LeftToRight"/>
                    </Border>
                </StackPanel>

                <!-- Bottom 5 Protection and Restore Quick Actions -->
                <StackPanel DockPanel.Dock="Bottom" Margin="0,12,0,0">
                    <Border Height="1" Background="#2D2F31" Margin="0,0,0,10"/>
                    <TextBlock x:Name="TxtProtectHeader" FontSize="11.5" FontWeight="Medium" Foreground="#80868B" Margin="8,0,8,6"/>
                    <Button x:Name="BtnExportReg" Style="{StaticResource NavBtn}" Padding="10,8" Margin="0,1">
                        <StackPanel Orientation="Horizontal">
                            <Viewbox Width="15" Height="15" Margin="0,0,9,0" VerticalAlignment="Center">
                                <Canvas Width="24" Height="24">
                                    <Path Data="M21,15 V19 A2,2 0 0,1 19,21 H5 A2,2 0 0,1 3,19 V15 M7,10 L12,15 L17,10 M12,15 V3" Stroke="#8AB4F8" StrokeThickness="2" StrokeStartLineCap="Round" StrokeEndLineCap="Round" StrokeLineJoin="Round"/>
                                </Canvas>
                            </Viewbox>
                            <TextBlock x:Name="LblExportReg" FontSize="12.5" Foreground="#C4C7C5" TextTrimming="CharacterEllipsis" VerticalAlignment="Center"/>
                        </StackPanel>
                    </Button>
                    <Button x:Name="BtnImportReg" Style="{StaticResource NavBtn}" Padding="10,8" Margin="0,1">
                        <StackPanel Orientation="Horizontal">
                            <Viewbox Width="15" Height="15" Margin="0,0,9,0" VerticalAlignment="Center">
                                <Canvas Width="24" Height="24">
                                    <Path Data="M21,15 V19 A2,2 0 0,1 19,21 H5 A2,2 0 0,1 3,19 V15 M17,8 L12,3 L7,8 M12,3 V15" Stroke="#8AB4F8" StrokeThickness="2" StrokeStartLineCap="Round" StrokeEndLineCap="Round" StrokeLineJoin="Round"/>
                                </Canvas>
                            </Viewbox>
                            <TextBlock x:Name="LblImportReg" FontSize="12.5" Foreground="#C4C7C5" TextTrimming="CharacterEllipsis" VerticalAlignment="Center"/>
                        </StackPanel>
                    </Button>
                    <Button x:Name="BtnRestoreSettings" Style="{StaticResource NavBtn}" Padding="10,8" Margin="0,1">
                        <StackPanel Orientation="Horizontal">
                            <Viewbox Width="15" Height="15" Margin="0,0,9,0" VerticalAlignment="Center">
                                <Canvas Width="24" Height="24">
                                    <Path Data="M3,12 A9,9 0 1,0 12,3 A9.75,9.75 0 0,0 5.26,5.74 L3,8 M3,3 V8 H8" Stroke="#81C995" StrokeThickness="2" StrokeStartLineCap="Round" StrokeEndLineCap="Round" StrokeLineJoin="Round"/>
                                </Canvas>
                            </Viewbox>
                            <TextBlock x:Name="LblRestoreSettings" FontSize="12.5" Foreground="#C4C7C5" TextTrimming="CharacterEllipsis" VerticalAlignment="Center"/>
                        </StackPanel>
                    </Button>
                    <Button x:Name="BtnRestoreCore" Style="{StaticResource NavBtn}" Padding="10,8" Margin="0,1">
                        <StackPanel Orientation="Horizontal">
                            <Viewbox Width="15" Height="15" Margin="0,0,9,0" VerticalAlignment="Center">
                                <Canvas Width="24" Height="24">
                                    <Path Data="M14.7,6.3 A1,1 0 0,0 14.7,7.7 L16.3,9.3 A1,1 0 0,0 17.7,9.3 L21.47,5.53 A6,6 0 0,1 13.53,13.47 L6.62,20.38 A2.12,2.12 0 0,1 3.62,17.38 L10.53,10.47 A6,6 0 0,1 18.47,2.53 Z" Stroke="#FDD663" StrokeThickness="2" StrokeStartLineCap="Round" StrokeEndLineCap="Round" StrokeLineJoin="Round"/>
                                </Canvas>
                            </Viewbox>
                            <TextBlock x:Name="LblRestoreCore" FontSize="12.5" Foreground="#C4C7C5" TextTrimming="CharacterEllipsis" VerticalAlignment="Center"/>
                        </StackPanel>
                    </Button>
                    <Button x:Name="BtnReboot" Style="{StaticResource DarkBtn}" Background="#322121" Foreground="#F28B82" HorizontalContentAlignment="Left" Padding="12,9" Margin="0,6,0,0">
                        <StackPanel Orientation="Horizontal">
                            <Viewbox Width="15" Height="15" Margin="0,0,9,0" VerticalAlignment="Center">
                                <Canvas Width="24" Height="24">
                                    <Path Data="M12,2 V12 M18.4,6.6 A9,9 0 1,1 5.63,6.64" Stroke="#F28B82" StrokeThickness="2" StrokeStartLineCap="Round" StrokeEndLineCap="Round"/>
                                </Canvas>
                            </Viewbox>
                            <TextBlock x:Name="LblBtnReboot" FontSize="12.5" FontWeight="Medium" Foreground="#F28B82" VerticalAlignment="Center" TextTrimming="CharacterEllipsis"/>
                        </StackPanel>
                    </Button>
                    <TextBlock Text="Publisher: Zerdinand" FontSize="11" Foreground="#80868B" HorizontalAlignment="Center" Margin="0,10,0,0"/>
                </StackPanel>

                <!-- Top 6 Service Filters + Divider + Highlighted Apps Uninstaller -->
                <ScrollViewer VerticalScrollBarVisibility="Auto">
                    <StackPanel>
                        <Button x:Name="NavAll" Style="{StaticResource NavBtn}">
                            <Grid>
                                <Grid.ColumnDefinitions><ColumnDefinition Width="Auto"/><ColumnDefinition Width="*"/><ColumnDefinition Width="Auto"/></Grid.ColumnDefinitions>
                                <Viewbox Grid.Column="0" Width="15" Height="15" Margin="0,0,10,0" VerticalAlignment="Center">
                                    <Canvas Width="24" Height="24">
                                        <Path x:Name="IcoNavAll" Data="M12,2 L2,7 L12,12 L22,7 Z M2,17 L12,22 L22,17 M2,12 L12,17 L22,12" Stroke="#9AA0A6" StrokeThickness="2" StrokeStartLineCap="Round" StrokeEndLineCap="Round" StrokeLineJoin="Round"/>
                                    </Canvas>
                                </Viewbox>
                                <TextBlock x:Name="LblNavAll" Grid.Column="1" FontSize="13" FontWeight="Medium" TextTrimming="CharacterEllipsis" VerticalAlignment="Center"/>
                                <TextBlock x:Name="CntNavAll" Grid.Column="2" FontFamily="Consolas" FontSize="11" Foreground="#80868B" Margin="8,0,0,0" VerticalAlignment="Center"/>
                            </Grid>
                        </Button>
                        <Button x:Name="NavNormal" Style="{StaticResource NavBtn}">
                            <Grid>
                                <Grid.ColumnDefinitions><ColumnDefinition Width="Auto"/><ColumnDefinition Width="*"/><ColumnDefinition Width="Auto"/></Grid.ColumnDefinitions>
                                <Viewbox Grid.Column="0" Width="15" Height="15" Margin="0,0,10,0" VerticalAlignment="Center">
                                    <Canvas Width="24" Height="24">
                                        <Path x:Name="IcoNavNormal" Data="M21,4 H14 M10,4 H3 M21,12 H12 M8,12 H3 M21,20 H16 M12,20 H3 M14,2 V6 M8,10 V14 M16,18 V22" Stroke="#9AA0A6" StrokeThickness="2" StrokeStartLineCap="Round" StrokeEndLineCap="Round" StrokeLineJoin="Round"/>
                                    </Canvas>
                                </Viewbox>
                                <TextBlock x:Name="LblNavNormal" Grid.Column="1" FontSize="13" FontWeight="Medium" TextTrimming="CharacterEllipsis" VerticalAlignment="Center"/>
                                <TextBlock x:Name="CntNavNormal" Grid.Column="2" FontFamily="Consolas" FontSize="11" Foreground="#80868B" Margin="8,0,0,0" VerticalAlignment="Center"/>
                            </Grid>
                        </Button>
                        <Button x:Name="NavRunning" Style="{StaticResource NavBtn}">
                            <Grid>
                                <Grid.ColumnDefinitions><ColumnDefinition Width="Auto"/><ColumnDefinition Width="*"/><ColumnDefinition Width="Auto"/></Grid.ColumnDefinitions>
                                <Viewbox Grid.Column="0" Width="15" Height="15" Margin="0,0,10,0" VerticalAlignment="Center">
                                    <Canvas Width="24" Height="24">
                                        <Path x:Name="IcoNavRunning" Data="M6,3 L20,12 L6,21 Z" Stroke="#9AA0A6" StrokeThickness="2" StrokeStartLineCap="Round" StrokeEndLineCap="Round" StrokeLineJoin="Round"/>
                                    </Canvas>
                                </Viewbox>
                                <TextBlock x:Name="LblNavRunning" Grid.Column="1" FontSize="13" FontWeight="Medium" TextTrimming="CharacterEllipsis" VerticalAlignment="Center"/>
                                <TextBlock x:Name="CntNavRunning" Grid.Column="2" FontFamily="Consolas" FontSize="11" Foreground="#80868B" Margin="8,0,0,0" VerticalAlignment="Center"/>
                            </Grid>
                        </Button>
                        <Button x:Name="NavDisabled" Style="{StaticResource NavBtn}">
                            <Grid>
                                <Grid.ColumnDefinitions><ColumnDefinition Width="Auto"/><ColumnDefinition Width="*"/><ColumnDefinition Width="Auto"/></Grid.ColumnDefinitions>
                                <Viewbox Grid.Column="0" Width="15" Height="15" Margin="0,0,10,0" VerticalAlignment="Center">
                                    <Canvas Width="24" Height="24">
                                        <Path x:Name="IcoNavDisabled" Data="M20,13 C20,18 16.5,20.5 12.34,21.95 A1,1 0 0,1 11.66,21.95 C7.5,20.5 4,18 4,13 V6 A1,1 0 0,1 5,5 C7,5 9.5,3.8 11.24,2.28 A1.17,1.17 0 0,1 12.76,2.28 C14.51,3.81 17,5 19,5 A1,1 0 0,1 20,6 Z M2,2 L22,22" Stroke="#9AA0A6" StrokeThickness="2" StrokeStartLineCap="Round" StrokeEndLineCap="Round" StrokeLineJoin="Round"/>
                                    </Canvas>
                                </Viewbox>
                                <TextBlock x:Name="LblNavDisabled" Grid.Column="1" FontSize="13" FontWeight="Medium" TextTrimming="CharacterEllipsis" VerticalAlignment="Center"/>
                                <TextBlock x:Name="CntNavDisabled" Grid.Column="2" FontFamily="Consolas" FontSize="11" Foreground="#80868B" Margin="8,0,0,0" VerticalAlignment="Center"/>
                            </Grid>
                        </Button>
                        <Button x:Name="NavCore" Style="{StaticResource NavBtn}">
                            <Grid>
                                <Grid.ColumnDefinitions><ColumnDefinition Width="Auto"/><ColumnDefinition Width="*"/><ColumnDefinition Width="Auto"/></Grid.ColumnDefinitions>
                                <Viewbox Grid.Column="0" Width="15" Height="15" Margin="0,0,10,0" VerticalAlignment="Center">
                                    <Canvas Width="24" Height="24">
                                        <Path x:Name="IcoNavCore" Data="M20,13 C20,18 16.5,20.5 12.34,21.95 A1,1 0 0,1 11.66,21.95 C7.5,20.5 4,18 4,13 V6 A1,1 0 0,1 5,5 C7,5 9.5,3.8 11.24,2.28 A1.17,1.17 0 0,1 12.76,2.28 C14.51,3.81 17,5 19,5 A1,1 0 0,1 20,6 Z M12,8 V12" Stroke="#9AA0A6" StrokeThickness="2" StrokeStartLineCap="Round" StrokeEndLineCap="Round" StrokeLineJoin="Round"/>
                                        <Ellipse x:Name="IcoNavCoreDot" Canvas.Left="11" Canvas.Top="15" Width="2" Height="2" Fill="#9AA0A6"/>
                                    </Canvas>
                                </Viewbox>
                                <TextBlock x:Name="LblNavCore" Grid.Column="1" FontSize="13" FontWeight="Medium" TextTrimming="CharacterEllipsis" VerticalAlignment="Center"/>
                                <TextBlock x:Name="CntNavCore" Grid.Column="2" FontFamily="Consolas" FontSize="11" Foreground="#80868B" Margin="8,0,0,0" VerticalAlignment="Center"/>
                            </Grid>
                        </Button>
                        <Button x:Name="NavDriver" Style="{StaticResource NavBtn}">
                            <Grid>
                                <Grid.ColumnDefinitions><ColumnDefinition Width="Auto"/><ColumnDefinition Width="*"/><ColumnDefinition Width="Auto"/></Grid.ColumnDefinitions>
                                <Viewbox Grid.Column="0" Width="15" Height="15" Margin="0,0,10,0" VerticalAlignment="Center">
                                    <Canvas Width="24" Height="24">
                                        <Path x:Name="IcoNavDriver" Data="M22,12 H2 M5.45,5.11 L2,12 V18 A2,2 0 0,0 4,20 H20 A2,2 0 0,0 22,18 V12 L18.55,5.11 A2,2 0 0,0 16.76,4 H7.24 A2,2 0 0,0 5.45,5.11 Z" Stroke="#9AA0A6" StrokeThickness="2" StrokeStartLineCap="Round" StrokeEndLineCap="Round" StrokeLineJoin="Round"/>
                                        <Ellipse x:Name="IcoNavDriverDot1" Canvas.Left="5.5" Canvas.Top="15" Width="2" Height="2" Fill="#9AA0A6"/>
                                        <Ellipse x:Name="IcoNavDriverDot2" Canvas.Left="9.5" Canvas.Top="15" Width="2" Height="2" Fill="#9AA0A6"/>
                                    </Canvas>
                                </Viewbox>
                                <TextBlock x:Name="LblNavDriver" Grid.Column="1" FontSize="13" FontWeight="Medium" TextTrimming="CharacterEllipsis" VerticalAlignment="Center"/>
                                <TextBlock x:Name="CntNavDriver" Grid.Column="2" FontFamily="Consolas" FontSize="11" Foreground="#80868B" Margin="8,0,0,0" VerticalAlignment="Center"/>
                            </Grid>
                        </Button>

                        <Border Height="1" Background="#2D2F31" Margin="0,12"/>

                        <Button x:Name="NavApps" Style="{StaticResource NavBtn}">
                            <Grid>
                                <Grid.ColumnDefinitions><ColumnDefinition Width="Auto"/><ColumnDefinition Width="*"/><ColumnDefinition Width="Auto"/></Grid.ColumnDefinitions>
                                <Viewbox Grid.Column="0" Width="15" Height="15" Margin="0,0,10,0" VerticalAlignment="Center">
                                    <Canvas Width="24" Height="24">
                                        <Path x:Name="IcoNavApps" Data="M21,10 V8 A2,2 0 0,0 20,6.27 L13,2.27 A2,2 0 0,0 11,2.27 L4,6.27 A2,2 0 0,0 3,8 V16 A2,2 0 0,0 4,17.73 L11,21.73 A2,2 0 0,0 13,21.73 L15,20.59 M3.3,7 L12,12 L20.7,7 M12,22 V12 M17,15 L22,20 M22,15 L17,20" Stroke="#8AB4F8" StrokeThickness="2" StrokeStartLineCap="Round" StrokeEndLineCap="Round" StrokeLineJoin="Round"/>
                                    </Canvas>
                                </Viewbox>
                                <TextBlock x:Name="LblNavApps" Grid.Column="1" FontSize="13" FontWeight="SemiBold" TextTrimming="CharacterEllipsis" VerticalAlignment="Center"/>
                                <TextBlock x:Name="CntNavApps" Grid.Column="2" FontFamily="Consolas" FontSize="11" Margin="8,0,0,0" VerticalAlignment="Center"/>
                            </Grid>
                        </Button>
                    </StackPanel>
                </ScrollViewer>
            </DockPanel>
        </Border>

        <!-- CENTER WORKSPACE -->
        <Grid Grid.Column="1" Margin="18">
            <Grid.RowDefinitions>
                <RowDefinition Height="Auto"/>
                <RowDefinition Height="*"/>
            </Grid.RowDefinitions>

            <!-- Top Toolbar: Capsule Search, Rescan, Check Update, Language Selector -->
            <Grid Grid.Row="0" Margin="0,0,0,14">
                <Grid.ColumnDefinitions>
                    <ColumnDefinition Width="*"/>
                    <ColumnDefinition Width="Auto"/>
                    <ColumnDefinition Width="Auto"/>
                    <ColumnDefinition Width="Auto"/>
                </Grid.ColumnDefinitions>
                <Border Grid.Column="0" Background="#1E1F20" BorderBrush="#2F3134" BorderThickness="1" CornerRadius="19" Height="38" Padding="14,0" Margin="0,0,10,0">
                    <Grid>
                        <Grid.ColumnDefinitions><ColumnDefinition Width="Auto"/><ColumnDefinition Width="*"/></Grid.ColumnDefinitions>
                        <Viewbox Grid.Column="0" Width="14" Height="14" Margin="0,0,8,0" VerticalAlignment="Center" IsHitTestVisible="False">
                            <Canvas Width="24" Height="24">
                                <Ellipse Canvas.Left="3" Canvas.Top="3" Width="16" Height="16" Stroke="#80868B" StrokeThickness="2.2"/>
                                <Path Data="M21,21 L16.65,16.65" Stroke="#80868B" StrokeThickness="2.2" StrokeStartLineCap="Round"/>
                            </Canvas>
                        </Viewbox>
                        <TextBlock x:Name="TxtSearchHint" Grid.Column="1" Foreground="#80868B" FontSize="13" VerticalAlignment="Center" Margin="2,0,0,0" IsHitTestVisible="False"/>
                        <TextBox x:Name="SearchBox" Grid.Column="1" Background="Transparent" Foreground="#E3E3E3" CaretBrush="#8AB4F8" BorderThickness="0" VerticalContentAlignment="Center" FontSize="13"/>
                    </Grid>
                </Border>
                <Button x:Name="BtnRescan" Grid.Column="1" Style="{StaticResource PillBtn}" Height="38" Margin="0,0,10,0">
                    <StackPanel Orientation="Horizontal">
                        <Viewbox Width="13" Height="13" Margin="0,0,7,0" VerticalAlignment="Center">
                            <Canvas Width="24" Height="24">
                                <Path Data="M3,12 A9,9 0 0,1 18,5.3 L21,8 M21,3 V8 H16 M21,12 A9,9 0 0,1 6,18.7 L3,16 M8,16 H3 V21" Stroke="#8AB4F8" StrokeThickness="2.2" StrokeStartLineCap="Round" StrokeEndLineCap="Round" StrokeLineJoin="Round"/>
                            </Canvas>
                        </Viewbox>
                        <TextBlock x:Name="LblBtnRescan" FontSize="12.5" FontWeight="Medium" Foreground="#E3E3E3" VerticalAlignment="Center"/>
                    </StackPanel>
                </Button>
                <Button x:Name="BtnCheckUpdate" Grid.Column="2" Style="{StaticResource PillBtn}" Background="#282A2C" Foreground="#8AB4F8" BorderBrush="#3C4043" Height="38" Margin="0,0,10,0">
                    <StackPanel Orientation="Horizontal">
                        <Viewbox Width="13" Height="13" Margin="0,0,7,0" VerticalAlignment="Center">
                            <Canvas Width="24" Height="24">
                                <Path Data="M21,12 A9,9 0 1,1 18.3,5.6 L21,8 M21,3 V8 H16" Stroke="#8AB4F8" StrokeThickness="2.2" StrokeStartLineCap="Round" StrokeEndLineCap="Round" StrokeLineJoin="Round"/>
                            </Canvas>
                        </Viewbox>
                        <TextBlock x:Name="LblBtnCheckUpdate" FontSize="12.5" FontWeight="Medium" Foreground="#8AB4F8" VerticalAlignment="Center"/>
                    </StackPanel>
                </Button>
                <ComboBox x:Name="LangCombo" Grid.Column="3" Style="{StaticResource DarkCombo}" MinWidth="188" MaxWidth="260" Height="38" IsTextSearchEnabled="True" TextSearch.TextPath="Content"/>
            </Grid>

            <!-- SERVICES MODE PANEL -->
            <Grid x:Name="ServicesPanel" Grid.Row="1">
                <Grid.RowDefinitions>
                    <RowDefinition Height="*"/>
                    <RowDefinition Height="Auto"/>
                </Grid.RowDefinitions>
                <Border Grid.Row="0" Background="#1E1F20" CornerRadius="16" Padding="2,4,2,2" ClipToBounds="True">
                    <DataGrid x:Name="ServicesGrid" AutoGenerateColumns="False" IsReadOnly="True"
                              Background="#1E1F20" RowBackground="#1E1F20" AlternatingRowBackground="#1E1F20"
                              Foreground="#E3E3E3" BorderThickness="0"
                              GridLinesVisibility="None" SelectionMode="Extended" SelectionUnit="FullRow" HeadersVisibility="Column"
                              RowHeaderWidth="0" CanUserResizeRows="False"
                              EnableRowVirtualization="True" EnableColumnVirtualization="True"
                              VirtualizingStackPanel.IsVirtualizing="True"
                              VirtualizingStackPanel.VirtualizationMode="Recycling"
                              ScrollViewer.CanContentScroll="True"
                              VerticalScrollBarVisibility="Auto" HorizontalScrollBarVisibility="Auto"
                              ColumnHeaderStyle="{StaticResource DarkGridHeader}"
                              RowStyle="{StaticResource DarkGridRow}"
                              CellStyle="{StaticResource DarkGridCell}">
                        <DataGrid.Columns>
                            <DataGridTemplateColumn x:Name="ColSvcCode" Width="210">
                                <DataGridTemplateColumn.CellTemplate>
                                    <DataTemplate>
                                        <StackPanel Orientation="Horizontal">
                                            <TextBlock Text="{Binding Name}" FontFamily="Consolas" FontSize="12" Foreground="#E3E3E3"/>
                                            <TextBlock Text="{Binding CategoryTag}" FontSize="10.5" Foreground="#FDD663" Margin="5,1,0,0"/>
                                        </StackPanel>
                                    </DataTemplate>
                                </DataGridTemplateColumn.CellTemplate>
                            </DataGridTemplateColumn>
                            <DataGridTextColumn x:Name="ColSvcDisplay" Binding="{Binding DisplayName}" Width="*"/>
                            <DataGridTemplateColumn x:Name="ColSvcType" Width="130">
                                <DataGridTemplateColumn.CellTemplate>
                                    <DataTemplate>
                                        <TextBlock Text="{Binding ServiceType}" FontFamily="Consolas" FontSize="11" Foreground="#9AA0A6"/>
                                    </DataTemplate>
                                </DataGridTemplateColumn.CellTemplate>
                            </DataGridTemplateColumn>
                            <DataGridTemplateColumn x:Name="ColSvcState" Width="88">
                                <DataGridTemplateColumn.CellTemplate>
                                    <DataTemplate>
                                        <TextBlock Text="{Binding StateLabel}" FontSize="12" Foreground="{Binding StateBrush}"/>
                                    </DataTemplate>
                                </DataGridTemplateColumn.CellTemplate>
                            </DataGridTemplateColumn>
                            <DataGridTemplateColumn x:Name="ColSvcStart" Width="105">
                                <DataGridTemplateColumn.CellTemplate>
                                    <DataTemplate>
                                        <TextBlock Text="{Binding StartLabel}" FontFamily="Consolas" FontSize="11.5" Foreground="{Binding StartBrush}"/>
                                    </DataTemplate>
                                </DataGridTemplateColumn.CellTemplate>
                            </DataGridTemplateColumn>
                        </DataGrid.Columns>
                    </DataGrid>
                </Border>

                <!-- Bottom 8-Button Service Control Bar -->
                <Border Grid.Row="1" Background="#1E1F20" CornerRadius="16" Padding="10" Margin="0,12,0,0">
                    <WrapPanel VerticalAlignment="Center">
                        <Button x:Name="BtnStart" Style="{StaticResource DarkBtn}" Margin="0,0,6,0">
                            <StackPanel Orientation="Horizontal">
                                <Viewbox Width="13" Height="13" Margin="0,0,6,0" VerticalAlignment="Center">
                                    <Canvas Width="24" Height="24">
                                        <Path Data="M6,3 L20,12 L6,21 Z" Stroke="#81C995" StrokeThickness="2.2" StrokeStartLineCap="Round" StrokeEndLineCap="Round" StrokeLineJoin="Round"/>
                                    </Canvas>
                                </Viewbox>
                                <TextBlock x:Name="LblBtnStart" Foreground="#81C995" FontSize="12" FontWeight="Medium" VerticalAlignment="Center"/>
                            </StackPanel>
                        </Button>
                        <Button x:Name="BtnStop" Style="{StaticResource DarkBtn}" Margin="0,0,6,0">
                            <StackPanel Orientation="Horizontal">
                                <Viewbox Width="12" Height="12" Margin="0,0,6,0" VerticalAlignment="Center">
                                    <Canvas Width="24" Height="24">
                                        <Path Data="M5,5 H19 V19 H5 Z" Stroke="#E3E3E3" StrokeThickness="2.2" StrokeLineJoin="Round"/>
                                    </Canvas>
                                </Viewbox>
                                <TextBlock x:Name="LblBtnStop" Foreground="#E3E3E3" FontSize="12" FontWeight="Medium" VerticalAlignment="Center"/>
                            </StackPanel>
                        </Button>
                        <Button x:Name="BtnKill" Style="{StaticResource DarkBtn}" Margin="0,0,8,0">
                            <StackPanel Orientation="Horizontal">
                                <Viewbox Width="13" Height="13" Margin="0,0,6,0" VerticalAlignment="Center">
                                    <Canvas Width="24" Height="24">
                                        <Path Data="M8,20 V18 A8,8 0 1,1 16,18 V20 Z M12,17 V20" Stroke="#F28B82" StrokeThickness="2" StrokeStartLineCap="Round" StrokeEndLineCap="Round" StrokeLineJoin="Round"/>
                                        <Ellipse Canvas.Left="7.8" Canvas.Top="10.8" Width="2.4" Height="2.4" Fill="#F28B82"/>
                                        <Ellipse Canvas.Left="13.8" Canvas.Top="10.8" Width="2.4" Height="2.4" Fill="#F28B82"/>
                                    </Canvas>
                                </Viewbox>
                                <TextBlock x:Name="LblBtnKill" Foreground="#F28B82" FontSize="12" FontWeight="Medium" VerticalAlignment="Center"/>
                            </StackPanel>
                        </Button>
                        <Border Width="1" Height="20" Background="#3C4043" Margin="0,0,8,0" VerticalAlignment="Center"/>
                        <Button x:Name="BtnSetBoot" Style="{StaticResource DarkBtn}" Margin="0,0,6,0"/>
                        <Button x:Name="BtnSetSystem" Style="{StaticResource DarkBtn}" Margin="0,0,6,0"/>
                        <Button x:Name="BtnSetAuto" Style="{StaticResource DarkBtn}" Margin="0,0,6,0"/>
                        <Button x:Name="BtnSetManual" Style="{StaticResource DarkBtn}" Margin="0,0,6,0"/>
                        <Button x:Name="BtnSetDisable" Style="{StaticResource DarkBtn}">
                            <StackPanel Orientation="Horizontal">
                                <Viewbox Width="13" Height="13" Margin="0,0,6,0" VerticalAlignment="Center">
                                    <Canvas Width="24" Height="24">
                                        <Ellipse Canvas.Left="2" Canvas.Top="2" Width="20" Height="20" Stroke="#F28B82" StrokeThickness="2.2"/>
                                        <Path Data="M4.93,4.93 L19.07,19.07" Stroke="#F28B82" StrokeThickness="2.2" StrokeStartLineCap="Round"/>
                                    </Canvas>
                                </Viewbox>
                                <TextBlock x:Name="LblBtnSetDisable" Foreground="#F28B82" FontSize="12" FontWeight="Medium" VerticalAlignment="Center"/>
                            </StackPanel>
                        </Button>
                    </WrapPanel>
                </Border>
            </Grid>

            <!-- APPS UNINSTALL PANEL -->
            <Grid x:Name="AppsPanel" Grid.Row="1" Visibility="Collapsed">
                <Grid.RowDefinitions>
                    <RowDefinition Height="Auto"/>
                    <RowDefinition Height="*"/>
                    <RowDefinition Height="Auto"/>
                </Grid.RowDefinitions>

                <!-- Top 2x2 Permanent Core Component Removal Cards -->
                <Border Grid.Row="0" Background="#1E1F20" CornerRadius="16" Padding="16" Margin="0,0,0,12">
                    <StackPanel>
                        <TextBlock x:Name="TxtCoreRemoveTitle" FontSize="14.5" FontWeight="SemiBold" Foreground="#E3E3E3"/>
                        <TextBlock x:Name="TxtCoreRemoveSub" FontSize="12" Foreground="#9AA0A6" Margin="0,2,0,12" TextWrapping="Wrap"/>
                        <UniformGrid Columns="2">
                            <!-- Card 1: IE -->
                            <Border x:Name="CardIE" Background="#161718" BorderBrush="#2A2C2E" BorderThickness="1" CornerRadius="12" Padding="12" Margin="0,0,5,8" Cursor="Hand">
                                <StackPanel>
                                    <Grid Margin="0,0,0,10">
                                        <TextBlock x:Name="LblCardIE" FontSize="13" FontWeight="SemiBold" Foreground="#E3E3E3"/>
                                        <TextBlock x:Name="StsCardIE" FontSize="11" HorizontalAlignment="Right" VerticalAlignment="Center"/>
                                    </Grid>
                                    <Button x:Name="BtnRemoveIE" Style="{StaticResource DarkBtn}" HorizontalContentAlignment="Center" Padding="10,7">
                                        <StackPanel Orientation="Horizontal">
                                            <Viewbox Width="13" Height="13" Margin="0,0,6,0" VerticalAlignment="Center">
                                                <Canvas Width="24" Height="24">
                                                    <Path x:Name="IcoBtnRemoveIE" Data="M3,6 H21 M19,6 V20 A2,2 0 0,1 17,22 H7 A2,2 0 0,1 5,20 V6 M8,6 V4 A2,2 0 0,1 10,2 H14 A2,2 0 0,1 16,4 V6 M10,11 V17 M14,11 V17" Stroke="#F28B82" StrokeThickness="2" StrokeStartLineCap="Round" StrokeEndLineCap="Round" StrokeLineJoin="Round"/>
                                                </Canvas>
                                            </Viewbox>
                                            <TextBlock x:Name="LblBtnRemoveIE" FontSize="12" FontWeight="Medium" Foreground="#F28B82" VerticalAlignment="Center" TextTrimming="CharacterEllipsis"/>
                                        </StackPanel>
                                    </Button>
                                </StackPanel>
                            </Border>
                            <!-- Card 2: Edge -->
                            <Border x:Name="CardEdge" Background="#161718" BorderBrush="#2A2C2E" BorderThickness="1" CornerRadius="12" Padding="12" Margin="5,0,0,8" Cursor="Hand">
                                <StackPanel>
                                    <Grid Margin="0,0,0,10">
                                        <TextBlock x:Name="LblCardEdge" FontSize="13" FontWeight="SemiBold" Foreground="#E3E3E3"/>
                                        <TextBlock x:Name="StsCardEdge" FontSize="11" HorizontalAlignment="Right" VerticalAlignment="Center"/>
                                    </Grid>
                                    <Button x:Name="BtnRemoveEdge" Style="{StaticResource DarkBtn}" HorizontalContentAlignment="Center" Padding="10,7">
                                        <StackPanel Orientation="Horizontal">
                                            <Viewbox Width="13" Height="13" Margin="0,0,6,0" VerticalAlignment="Center">
                                                <Canvas Width="24" Height="24">
                                                    <Path x:Name="IcoBtnRemoveEdge" Data="M3,6 H21 M19,6 V20 A2,2 0 0,1 17,22 H7 A2,2 0 0,1 5,20 V6 M8,6 V4 A2,2 0 0,1 10,2 H14 A2,2 0 0,1 16,4 V6 M10,11 V17 M14,11 V17" Stroke="#F28B82" StrokeThickness="2" StrokeStartLineCap="Round" StrokeEndLineCap="Round" StrokeLineJoin="Round"/>
                                                </Canvas>
                                            </Viewbox>
                                            <TextBlock x:Name="LblBtnRemoveEdge" FontSize="12" FontWeight="Medium" Foreground="#F28B82" VerticalAlignment="Center" TextTrimming="CharacterEllipsis"/>
                                        </StackPanel>
                                    </Button>
                                </StackPanel>
                            </Border>
                            <!-- Card 3: OneDrive -->
                            <Border x:Name="CardOneDrive" Background="#161718" BorderBrush="#2A2C2E" BorderThickness="1" CornerRadius="12" Padding="12" Margin="0,0,5,0" Cursor="Hand">
                                <StackPanel>
                                    <Grid Margin="0,0,0,10">
                                        <TextBlock x:Name="LblCardOneDrive" FontSize="13" FontWeight="SemiBold" Foreground="#E3E3E3"/>
                                        <TextBlock x:Name="StsCardOneDrive" FontSize="11" HorizontalAlignment="Right" VerticalAlignment="Center"/>
                                    </Grid>
                                    <Button x:Name="BtnRemoveOneDrive" Style="{StaticResource DarkBtn}" HorizontalContentAlignment="Center" Padding="10,7">
                                        <StackPanel Orientation="Horizontal">
                                            <Viewbox Width="13" Height="13" Margin="0,0,6,0" VerticalAlignment="Center">
                                                <Canvas Width="24" Height="24">
                                                    <Path x:Name="IcoBtnRemoveOneDrive" Data="M3,6 H21 M19,6 V20 A2,2 0 0,1 17,22 H7 A2,2 0 0,1 5,20 V6 M8,6 V4 A2,2 0 0,1 10,2 H14 A2,2 0 0,1 16,4 V6 M10,11 V17 M14,11 V17" Stroke="#F28B82" StrokeThickness="2" StrokeStartLineCap="Round" StrokeEndLineCap="Round" StrokeLineJoin="Round"/>
                                                </Canvas>
                                            </Viewbox>
                                            <TextBlock x:Name="LblBtnRemoveOneDrive" FontSize="12" FontWeight="Medium" Foreground="#F28B82" VerticalAlignment="Center" TextTrimming="CharacterEllipsis"/>
                                        </StackPanel>
                                    </Button>
                                </StackPanel>
                            </Border>
                            <!-- Card 4: Firewall -->
                            <Border x:Name="CardFirewall" Background="#161718" BorderBrush="#2A2C2E" BorderThickness="1" CornerRadius="12" Padding="12" Margin="5,0,0,0" Cursor="Hand">
                                <StackPanel>
                                    <Grid Margin="0,0,0,10">
                                        <TextBlock x:Name="LblCardFirewall" FontSize="13" FontWeight="SemiBold" Foreground="#E3E3E3"/>
                                        <TextBlock x:Name="StsCardFirewall" FontSize="11" HorizontalAlignment="Right" VerticalAlignment="Center"/>
                                    </Grid>
                                    <Button x:Name="BtnRemoveFirewall" Style="{StaticResource DarkBtn}" HorizontalContentAlignment="Center" Padding="10,7">
                                        <StackPanel Orientation="Horizontal">
                                            <Viewbox Width="13" Height="13" Margin="0,0,6,0" VerticalAlignment="Center">
                                                <Canvas Width="24" Height="24">
                                                    <Path x:Name="IcoBtnRemoveFirewall" Data="M3,6 H21 M19,6 V20 A2,2 0 0,1 17,22 H7 A2,2 0 0,1 5,20 V6 M8,6 V4 A2,2 0 0,1 10,2 H14 A2,2 0 0,1 16,4 V6 M10,11 V17 M14,11 V17" Stroke="#F28B82" StrokeThickness="2" StrokeStartLineCap="Round" StrokeEndLineCap="Round" StrokeLineJoin="Round"/>
                                                </Canvas>
                                            </Viewbox>
                                            <TextBlock x:Name="LblBtnRemoveFirewall" FontSize="12" FontWeight="Medium" Foreground="#F28B82" VerticalAlignment="Center" TextTrimming="CharacterEllipsis"/>
                                        </StackPanel>
                                    </Button>
                                </StackPanel>
                            </Border>
                        </UniformGrid>
                    </StackPanel>
                </Border>

                <!-- Middle UWP / Appx List -->
                <Border Grid.Row="1" Background="#1E1F20" CornerRadius="16" Padding="2,4,2,2" ClipToBounds="True">
                    <DataGrid x:Name="AppsGrid" AutoGenerateColumns="False" IsReadOnly="True"
                              Background="#1E1F20" RowBackground="#1E1F20" AlternatingRowBackground="#1E1F20"
                              Foreground="#E3E3E3" BorderThickness="0"
                              GridLinesVisibility="None" SelectionMode="Extended" SelectionUnit="FullRow" HeadersVisibility="Column"
                              RowHeaderWidth="0" CanUserResizeRows="False"
                              EnableRowVirtualization="True" EnableColumnVirtualization="True"
                              VirtualizingStackPanel.IsVirtualizing="True"
                              VirtualizingStackPanel.VirtualizationMode="Recycling"
                              ScrollViewer.CanContentScroll="True"
                              VerticalScrollBarVisibility="Auto" HorizontalScrollBarVisibility="Auto"
                              ColumnHeaderStyle="{StaticResource DarkGridHeader}"
                              RowStyle="{StaticResource DarkGridRow}"
                              CellStyle="{StaticResource DarkGridCell}">
                        <DataGrid.Columns>
                            <DataGridTemplateColumn x:Name="ColAppPkg" Width="*">
                                <DataGridTemplateColumn.CellTemplate>
                                    <DataTemplate>
                                        <TextBlock Text="{Binding PackageName}" FontFamily="Consolas" FontSize="12" Foreground="#E3E3E3" TextTrimming="CharacterEllipsis"/>
                                    </DataTemplate>
                                </DataGridTemplateColumn.CellTemplate>
                            </DataGridTemplateColumn>
                            <DataGridTextColumn x:Name="ColAppName" Binding="{Binding LocalName}" Width="165"/>
                            <DataGridTemplateColumn x:Name="ColAppPub" Width="155">
                                <DataGridTemplateColumn.CellTemplate>
                                    <DataTemplate>
                                        <TextBlock Text="{Binding Publisher}" FontSize="11.5" Foreground="#9AA0A6" TextTrimming="CharacterEllipsis"/>
                                    </DataTemplate>
                                </DataGridTemplateColumn.CellTemplate>
                            </DataGridTemplateColumn>
                            <DataGridTemplateColumn x:Name="ColAppRec" Width="135">
                                <DataGridTemplateColumn.CellTemplate>
                                    <DataTemplate>
                                        <TextBlock Text="{Binding RecommendLabel}" FontSize="12" FontWeight="Medium" Foreground="{Binding RecommendBrush}"/>
                                    </DataTemplate>
                                </DataGridTemplateColumn.CellTemplate>
                            </DataGridTemplateColumn>
                        </DataGrid.Columns>
                    </DataGrid>
                </Border>

                <!-- Bottom 4-Button Uninstall and Restore Bar -->
                <Border Grid.Row="2" Background="#1E1F20" CornerRadius="16" Padding="10" Margin="0,12,0,0">
                    <WrapPanel>
                        <Button x:Name="BtnUninstallApp" Style="{StaticResource DarkBtn}" Margin="0,0,8,0">
                            <StackPanel Orientation="Horizontal">
                                <Viewbox Width="13" Height="13" Margin="0,0,6,0" VerticalAlignment="Center">
                                    <Canvas Width="24" Height="24">
                                        <Path Data="M3,6 H21 M19,6 V20 A2,2 0 0,1 17,22 H7 A2,2 0 0,1 5,20 V6 M8,6 V4 A2,2 0 0,1 10,2 H14 A2,2 0 0,1 16,4 V6 M10,11 V17 M14,11 V17" Stroke="#F28B82" StrokeThickness="2" StrokeStartLineCap="Round" StrokeEndLineCap="Round" StrokeLineJoin="Round"/>
                                    </Canvas>
                                </Viewbox>
                                <TextBlock x:Name="LblBtnUninstallApp" Foreground="#F28B82" FontSize="12" FontWeight="Medium" VerticalAlignment="Center"/>
                            </StackPanel>
                        </Button>
                        <Button x:Name="BtnSelectiveRestore" Style="{StaticResource DarkBtn}" FontWeight="SemiBold" Margin="0,0,8,0">
                            <StackPanel Orientation="Horizontal">
                                <Viewbox Width="13" Height="13" Margin="0,0,6,0" VerticalAlignment="Center">
                                    <Canvas Width="24" Height="24">
                                        <Path Data="M3,12 A9,9 0 1,0 12,3 A9.75,9.75 0 0,0 5.26,5.74 L3,8 M3,3 V8 H8" Stroke="#131314" StrokeThickness="2.2" StrokeStartLineCap="Round" StrokeEndLineCap="Round" StrokeLineJoin="Round"/>
                                    </Canvas>
                                </Viewbox>
                                <TextBlock x:Name="LblBtnSelectiveRestore" Foreground="#131314" FontSize="12" FontWeight="SemiBold" VerticalAlignment="Center"/>
                            </StackPanel>
                        </Button>
                        <Button x:Name="BtnUninstallBloat" Style="{StaticResource DarkBtn}" Margin="0,0,8,0">
                            <StackPanel Orientation="Horizontal">
                                <Viewbox Width="13" Height="13" Margin="0,0,6,0" VerticalAlignment="Center">
                                    <Canvas Width="24" Height="24">
                                        <Path Data="M7,21 L2.7,16.7 A2.4,2.4 0 0,1 2.7,13.3 L12.3,3.7 A2.4,2.4 0 0,1 15.7,3.7 L20.3,8.3 A2.4,2.4 0 0,1 20.3,11.7 L11,21 H21 M5.1,10.9 L13.1,18.9" Stroke="#FDD663" StrokeThickness="2" StrokeStartLineCap="Round" StrokeEndLineCap="Round" StrokeLineJoin="Round"/>
                                    </Canvas>
                                </Viewbox>
                                <TextBlock x:Name="LblBtnUninstallBloat" Foreground="#FDD663" FontSize="12" FontWeight="Medium" VerticalAlignment="Center"/>
                            </StackPanel>
                        </Button>
                        <Button x:Name="BtnRestoreAllApps" Style="{StaticResource DarkBtn}">
                            <StackPanel Orientation="Horizontal">
                                <Viewbox Width="13" Height="13" Margin="0,0,6,0" VerticalAlignment="Center">
                                    <Canvas Width="24" Height="24">
                                        <Path Data="M3,12 A9,9 0 1,0 12,3 A9.75,9.75 0 0,0 5.26,5.74 L3,8 M3,3 V8 H8" Stroke="#C4C7C5" StrokeThickness="2" StrokeStartLineCap="Round" StrokeEndLineCap="Round" StrokeLineJoin="Round"/>
                                    </Canvas>
                                </Viewbox>
                                <TextBlock x:Name="LblBtnRestoreAllApps" Foreground="#E3E3E3" FontSize="12" FontWeight="Medium" VerticalAlignment="Center"/>
                            </StackPanel>
                        </Button>
                    </WrapPanel>
                </Border>
            </Grid>

            <!-- Live Action Result Toast (Shows Real Windows Success / Error Codes) -->
            <Border x:Name="StatusToastBorder" Grid.Row="1" VerticalAlignment="Bottom" HorizontalAlignment="Center"
                    Margin="0,0,0,66" Padding="16,9" CornerRadius="20" Background="#282A2C"
                    BorderBrush="#3C4043" BorderThickness="1" Visibility="Collapsed" IsHitTestVisible="False" MaxWidth="720">
                <TextBlock x:Name="TxtStatusToast" FontSize="12.5" FontWeight="Medium" Foreground="#E3E3E3" TextWrapping="Wrap"/>
            </Border>
        </Grid>

        <!-- RIGHT INSPECTOR PANEL -->
        <Border Grid.Column="2" Background="#1E1F20" BorderBrush="#2D2F31" BorderThickness="1,0,0,0" Padding="18">
            <ScrollViewer VerticalScrollBarVisibility="Auto">
                <StackPanel>
                    <StackPanel Orientation="Horizontal" Margin="0,0,0,12">
                        <Viewbox Width="16" Height="16" Margin="0,0,8,0" VerticalAlignment="Center">
                            <Canvas Width="24" Height="24">
                                <Ellipse Canvas.Left="2" Canvas.Top="2" Width="20" Height="20" Stroke="#8AB4F8" StrokeThickness="2"/>
                                <Path Data="M12,16 V12" Stroke="#8AB4F8" StrokeThickness="2.2" StrokeStartLineCap="Round"/>
                                <Ellipse Canvas.Left="10.9" Canvas.Top="6.9" Width="2.2" Height="2.2" Fill="#8AB4F8"/>
                            </Canvas>
                        </Viewbox>
                        <TextBlock x:Name="TxtInspectorHeader" FontSize="14.5" FontWeight="SemiBold" Foreground="#E3E3E3" VerticalAlignment="Center"/>
                    </StackPanel>
                    <Border Height="1" Background="#2D2F31" Margin="0,0,0,16"/>
                    <TextBlock x:Name="TxtInspectorTitle" FontFamily="Consolas" FontSize="16" FontWeight="SemiBold" Foreground="#8AB4F8" TextWrapping="Wrap"/>
                    <TextBlock x:Name="TxtInspectorSub" FontSize="13" Foreground="#C4C7C5" Margin="0,4,0,0" TextWrapping="Wrap"/>
                    <TextBlock x:Name="TxtInspectorMeta" FontFamily="Consolas" FontSize="11.5" Foreground="#9AA0A6" Margin="0,6,0,0" TextWrapping="Wrap"/>
                    <Border x:Name="SepPurpose" Height="1" Background="#2A2C2E" Margin="0,16"/>
                    <TextBlock x:Name="TxtPurposeLabel" FontSize="11.5" Foreground="#9AA0A6" Margin="0,0,0,5"/>
                    <TextBlock x:Name="TxtPurposeVal" FontSize="13" Foreground="#E3E3E3" TextWrapping="Wrap" LineHeight="20"/>
                    <Border x:Name="SepAdvice" Height="1" Background="#2A2C2E" Margin="0,16"/>
                    <TextBlock x:Name="TxtAdviceLabel" FontSize="11.5" Foreground="#9AA0A6" Margin="0,0,0,5"/>
                    <TextBlock x:Name="TxtAdviceBadge" FontSize="13" FontWeight="SemiBold" Margin="0,0,0,4" TextWrapping="Wrap"/>
                    <TextBlock x:Name="TxtAdviceVal" FontSize="12.5" Foreground="#C4C7C5" TextWrapping="Wrap" LineHeight="19"/>
                    <Border x:Name="SepPath" Height="1" Background="#2A2C2E" Margin="0,16"/>
                    <TextBlock x:Name="TxtDefaultLabel" FontSize="11.5" Foreground="#9AA0A6" Margin="0,0,0,4"/>
                    <TextBlock x:Name="TxtDefaultVal" FontFamily="Consolas" FontSize="12.5" Foreground="#E3E3E3" Margin="0,0,0,12" TextWrapping="Wrap"/>
                    <TextBlock x:Name="TxtPathLabel" FontSize="11.5" Foreground="#9AA0A6" Margin="0,0,0,5"/>
                    <Border x:Name="PathBox" Background="#131314" CornerRadius="8" Padding="10">
                        <TextBlock x:Name="TxtPathVal" FontFamily="Consolas" FontSize="11" Foreground="#C4C7C5" TextWrapping="Wrap" LineHeight="17"/>
                    </Border>
                </StackPanel>
            </ScrollViewer>
        </Border>
    </Grid>
</Window>
'@

$srMain = New-Object System.IO.StringReader($mainXaml)
$xmlReader = [System.Xml.XmlReader]::Create($srMain)
$window = [Windows.Markup.XamlReader]::Load($xmlReader)

# --- Populate Language Dropdown (All World Countries' Languages) ---
$langCombo = $window.FindName('LangCombo')
foreach ($l in $script:I18nData.languages) {
    $cbi = New-Object System.Windows.Controls.ComboBoxItem
    $cbi.Content = "$($l.nativeName) ($($l.code))"
    $cbi.Tag = $l.code
    [void]$langCombo.Items.Add($cbi)
    if ($l.code -eq $script:CurrentLang) { $langCombo.SelectedItem = $cbi }
}

function Apply-DarkButtonStyles {
    # Neutral control bar buttons
    foreach ($name in @('BtnStop','BtnSetAuto','BtnSetManual','BtnRestoreAllApps')) {
        $btn = $window.FindName($name)
        if ($null -ne $btn) {
            $btn.Background = New-HexBrush '#282A2C'
            $btn.Foreground = New-HexBrush '#E3E3E3'
        }
    }
    $btnStart = $window.FindName('BtnStart')
    $btnStart.Background = New-HexBrush '#282A2C'
    $btnStart.Foreground = New-HexBrush '#81C995'

    foreach ($name in @('BtnSetBoot','BtnSetSystem','BtnUninstallBloat')) {
        $btn = $window.FindName($name)
        $btn.Background = New-HexBrush '#282A2C'
        $btn.Foreground = New-HexBrush '#FDD663'
    }

    $btnSelRestore = $window.FindName('BtnSelectiveRestore')
    $btnSelRestore.Background = New-HexBrush '#8AB4F8'
    $btnSelRestore.Foreground = New-HexBrush '#131314'

    foreach ($name in @('BtnReboot','BtnKill','BtnSetDisable','BtnUninstallApp')) {
        $btn = $window.FindName($name)
        $btn.Background = New-HexBrush '#352222'
        $btn.Foreground = New-HexBrush '#F28B82'
    }

    $btnUpd = $window.FindName('BtnCheckUpdate')
    if ($null -ne $btnUpd) {
        $btnUpd.Background = New-HexBrush '#282A2C'
        $btnUpd.Foreground = New-HexBrush '#8AB4F8'
    }
}

function Update-ActiveNavStyles {
    $navPairs = @(
        @{ id='all';      btn='NavAll';      lbl='LblNavAll';      cnt='CntNavAll';      ico='IcoNavAll' },
        @{ id='normal';   btn='NavNormal';   lbl='LblNavNormal';   cnt='CntNavNormal';   ico='IcoNavNormal' },
        @{ id='running';  btn='NavRunning';  lbl='LblNavRunning';  cnt='CntNavRunning';  ico='IcoNavRunning' },
        @{ id='disabled'; btn='NavDisabled'; lbl='LblNavDisabled'; cnt='CntNavDisabled'; ico='IcoNavDisabled' },
        @{ id='core';     btn='NavCore';     lbl='LblNavCore';     cnt='CntNavCore';     ico='IcoNavCore' },
        @{ id='driver';   btn='NavDriver';   lbl='LblNavDriver';   cnt='CntNavDriver';   ico='IcoNavDriver' }
    )
    $activeBrush = New-HexBrush '#8AB4F8'
    $inactiveIcoBrush = New-HexBrush '#9AA0A6'
    foreach ($p in $navPairs) {
        $btn = $window.FindName($p.btn)
        $lbl = $window.FindName($p.lbl)
        $cnt = $window.FindName($p.cnt)
        $ico = $window.FindName($p.ico)
        if ($script:CurrentMode -eq $p.id) {
            $btn.Background = New-HexBrush '#223047'
            $lbl.Foreground = $activeBrush
            $cnt.Foreground = $activeBrush
            if ($null -ne $ico) { $ico.Stroke = $activeBrush }
        } else {
            $btn.Background = New-HexBrush 'Transparent'
            $lbl.Foreground = New-HexBrush '#C4C7C5'
            $cnt.Foreground = New-HexBrush '#80868B'
            if ($null -ne $ico) { $ico.Stroke = $inactiveIcoBrush }
        }
    }
    $coreDot = $window.FindName('IcoNavCoreDot')
    if ($null -ne $coreDot) { $coreDot.Fill = if ($script:CurrentMode -eq 'core') { $activeBrush } else { $inactiveIcoBrush } }
    $drvFill = if ($script:CurrentMode -eq 'driver') { $activeBrush } else { $inactiveIcoBrush }
    $drvDot1 = $window.FindName('IcoNavDriverDot1')
    $drvDot2 = $window.FindName('IcoNavDriverDot2')
    if ($null -ne $drvDot1) { $drvDot1.Fill = $drvFill }
    if ($null -ne $drvDot2) { $drvDot2.Fill = $drvFill }

    $appsBtn = $window.FindName('NavApps')
    $appsLbl = $window.FindName('LblNavApps')
    $appsCnt = $window.FindName('CntNavApps')
    $appsIco = $window.FindName('IcoNavApps')
    if ($script:CurrentMode -eq 'apps') {
        $appsBtn.Background = $activeBrush
        $appsLbl.Foreground = New-HexBrush '#131314'
        $appsCnt.Foreground = New-HexBrush '#1F2A3A'
        if ($null -ne $appsIco) { $appsIco.Stroke = New-HexBrush '#131314' }
    } else {
        $appsBtn.Background = New-HexBrush '#1F2B3D'
        $appsLbl.Foreground = $activeBrush
        $appsCnt.Foreground = $activeBrush
        if ($null -ne $appsIco) { $appsIco.Stroke = $activeBrush }
    }
}

function Update-SidebarCounts {
    $allCnt = $script:AllServices.Count
    $normalCnt = 0
    $runningCnt = 0
    $disabledCnt = 0
    $coreCnt = 0
    $driverCnt = 0
    foreach ($s in $script:AllServices) {
        if ($s.State -eq 'running') { $runningCnt++ }
        if ($s.StartType -eq 4) { $disabledCnt++ }
        if ($s.Category -eq 'normal') { $normalCnt++ }
        elseif ($s.Category -eq 'driver') { $driverCnt++ }
        elseif ($s.Category -eq 'core' -or $s.Category -eq 'protected') { $coreCnt++ }
    }
    $appsCnt = $script:AllApps.Count
    if ($script:RemovedRecordsCount -lt 0) {
        $script:RemovedRecordsCount = @(Load-UninstalledRecords).Count
    }
    $removedCnt = $script:RemovedRecordsCount

    $window.FindName('CntNavAll').Text = [string]$allCnt
    $window.FindName('CntNavNormal').Text = [string]$normalCnt
    $window.FindName('CntNavRunning').Text = [string]$runningCnt
    $window.FindName('CntNavDisabled').Text = [string]$disabledCnt
    $window.FindName('CntNavCore').Text = [string]$coreCnt
    $window.FindName('CntNavDriver').Text = [string]$driverCnt
    $window.FindName('CntNavApps').Text = if ($removedCnt -gt 0) { "$appsCnt · -$removedCnt" } else { [string]$appsCnt }

    $selBase = Get-UiText 'btnSelectiveRestore'
    $window.FindName('LblBtnSelectiveRestore').Text = if ($removedCnt -gt 0) { "$selBase ($removedCnt)" } else { $selBase }
}

function Update-CoreCardBorders {
    $map = @{
        ie       = 'CardIE'
        edge     = 'CardEdge'
        onedrive = 'CardOneDrive'
        firewall = 'CardFirewall'
    }
    foreach ($k in $map.Keys) {
        $card = $window.FindName($map[$k])
        if ($null -ne $card) {
            if ($script:SelectedCoreId -eq $k) {
                $card.BorderBrush = New-HexBrush '#8AB4F8'
                $card.Background = New-HexBrush '#1A222E'
            } else {
                $card.BorderBrush = New-HexBrush '#2A2C2E'
                $card.Background = New-HexBrush '#161718'
            }
        }
    }
}

function Refresh-CoreCards {
    $cards = @(
        @{ id='ie';       lbl='LblCardIE';       sts='StsCardIE';       btn='BtnRemoveIE';       btnLbl='LblBtnRemoveIE';       btnIco='IcoBtnRemoveIE';       btnKey='btnRemoveIE' },
        @{ id='edge';     lbl='LblCardEdge';     sts='StsCardEdge';     btn='BtnRemoveEdge';     btnLbl='LblBtnRemoveEdge';     btnIco='IcoBtnRemoveEdge';     btnKey='btnRemoveEdge' },
        @{ id='onedrive'; lbl='LblCardOneDrive'; sts='StsCardOneDrive'; btn='BtnRemoveOneDrive'; btnLbl='LblBtnRemoveOneDrive'; btnIco='IcoBtnRemoveOneDrive'; btnKey='btnRemoveOneDrive' },
        @{ id='firewall'; lbl='LblCardFirewall'; sts='StsCardFirewall'; btn='BtnRemoveFirewall'; btnLbl='LblBtnRemoveFirewall'; btnIco='IcoBtnRemoveFirewall'; btnKey='btnRemoveFirewall' }
    )
    foreach ($c in $cards) {
        $kb = $script:CoreKbMap[$c.id]
        $removed = [bool]$script:CoreState[$c.id]
        $window.FindName($c.lbl).Text = if ($kb) { Get-LocalizedObjText $kb.label } else { $c.id }
        $stsEl = $window.FindName($c.sts)
        $stsEl.Text = if ($removed) { Get-UiText 'stateRemoved' } else { Get-UiText 'stateInstalled' }
        $stsEl.Foreground = if ($removed) { New-HexBrush '#80868B' } else { New-HexBrush '#81C995' }

        $btn = $window.FindName($c.btn)
        $btnLblEl = $window.FindName($c.btnLbl)
        $btnIcoEl = $window.FindName($c.btnIco)
        $btnLblEl.Text = Get-UiText $c.btnKey
        $btn.IsEnabled = -not $removed
        if ($removed) {
            $fgBrush = New-HexBrush '#80868B'
            $btn.Background = New-HexBrush '#252628'
            $btn.Foreground = $fgBrush
            $btnLblEl.Foreground = $fgBrush
            if ($null -ne $btnIcoEl) { $btnIcoEl.Stroke = $fgBrush }
        } else {
            $fgBrush = New-HexBrush '#F28B82'
            $btn.Background = New-HexBrush '#352222'
            $btn.Foreground = $fgBrush
            $btnLblEl.Foreground = $fgBrush
            if ($null -ne $btnIcoEl) { $btnIcoEl.Stroke = $fgBrush }
        }
    }
    Update-CoreCardBorders
}

function Show-InspectorEmpty {
    $window.FindName('TxtInspectorTitle').Text = ''
    $window.FindName('TxtInspectorSub').Text = ''
    $window.FindName('TxtInspectorMeta').Text = ''
    $window.FindName('TxtPurposeLabel').Text = ''
    $window.FindName('TxtPurposeVal').Text = Get-UiText 'inspectorEmpty'
    $window.FindName('TxtPurposeVal').Foreground = New-HexBrush '#9AA0A6'
    $window.FindName('TxtAdviceLabel').Text = ''
    $window.FindName('TxtAdviceBadge').Text = ''
    $window.FindName('TxtAdviceVal').Text = ''
    $window.FindName('TxtDefaultLabel').Text = ''
    $window.FindName('TxtDefaultVal').Text = ''
    $window.FindName('TxtPathLabel').Text = ''
    $window.FindName('TxtPathVal').Text = ''
    $window.FindName('SepPurpose').Visibility = 'Collapsed'
    $window.FindName('SepAdvice').Visibility = 'Collapsed'
    $window.FindName('SepPath').Visibility = 'Collapsed'
    $window.FindName('PathBox').Visibility = 'Collapsed'
}

function Show-ServiceInspector {
    param($sel)
    if ($null -eq $sel) { Show-InspectorEmpty; return }
    $window.FindName('SepPurpose').Visibility = 'Visible'
    $window.FindName('SepAdvice').Visibility = 'Visible'
    $window.FindName('SepPath').Visibility = 'Visible'
    $window.FindName('PathBox').Visibility = 'Visible'

    $window.FindName('TxtInspectorTitle').Text = [string]$sel.Name
    $window.FindName('TxtInspectorSub').Text = [string]$sel.DisplayName
    $pidTxt = if ($null -ne $sel.Pid -and $sel.Pid -gt 0) { " · PID $($sel.Pid)" } else { '' }
    $lockTxt = if ($sel.Locked) { ' · [LOCKED: Anti-Restart]' } else { '' }
    $window.FindName('TxtInspectorMeta').Text = "$($sel.ServiceType) · Start=$($sel.StartType)$pidTxt$lockTxt"

    $window.FindName('TxtPurposeLabel').Text = Get-UiText 'inspectorPurpose'
    $window.FindName('TxtPurposeVal').Foreground = New-HexBrush '#E3E3E3'
    $window.FindName('TxtPurposeVal').Text = if ($sel.Kb) { Get-LocalizedObjText $sel.Kb.description } else { [string]$sel.DisplayName }

    $window.FindName('TxtAdviceLabel').Text = Get-UiText 'inspectorAdvice'
    $rec = if ($sel.Kb) { [string]$sel.Kb.recommendation } else { 'caution' }
    $badgeEl = $window.FindName('TxtAdviceBadge')
    if ($rec -eq 'safe') {
        $badgeEl.Text = Get-UiText 'recSafe'
        $badgeEl.Foreground = New-HexBrush '#81C995'
    } elseif ($rec -eq 'do_not_disable') {
        $badgeEl.Text = Get-UiText 'recKeepService'
        $badgeEl.Foreground = New-HexBrush '#F28B82'
    } else {
        $badgeEl.Text = Get-UiText 'recCaution'
        $badgeEl.Foreground = New-HexBrush '#FDD663'
    }
    $window.FindName('TxtAdviceVal').Text = if ($sel.Kb) { Get-LocalizedObjText $sel.Kb.advice } else { Get-UiText 'recCaution' }

    $window.FindName('TxtDefaultLabel').Text = Get-UiText 'inspectorDefaultStart'
    $window.FindName('TxtDefaultVal').Text = [string]$sel.DefaultStart
    $window.FindName('TxtPathLabel').Text = Get-UiText 'inspectorBinary'
    $window.FindName('TxtPathVal').Text = [string]$sel.BinaryPath
}

function Show-AppInspector {
    param($row)
    if ($null -eq $row) { Show-InspectorEmpty; return }
    $app = $row.Raw
    $window.FindName('SepPurpose').Visibility = 'Visible'
    $window.FindName('SepAdvice').Visibility = 'Visible'
    $window.FindName('SepPath').Visibility = 'Visible'
    $window.FindName('PathBox').Visibility = 'Visible'

    $window.FindName('TxtInspectorTitle').Text = [string]$row.LocalName
    $window.FindName('TxtInspectorSub').Text = [string]$app.PackageName
    $window.FindName('TxtInspectorMeta').Text = "$($app.Publisher) · $($row.RecommendLabel)"

    $window.FindName('TxtPurposeLabel').Text = Get-UiText 'inspectorPurpose'
    $window.FindName('TxtPurposeVal').Foreground = New-HexBrush '#E3E3E3'
    $window.FindName('TxtPurposeVal').Text = if ($app.Kb) { Get-LocalizedObjText $app.Kb.description } else { [string]$app.PackageName }

    $window.FindName('TxtAdviceLabel').Text = Get-UiText 'inspectorImpact'
    $badgeEl = $window.FindName('TxtAdviceBadge')
    $badgeEl.Text = [string]$row.RecommendLabel
    $badgeEl.Foreground = $row.RecommendBrush
    $window.FindName('TxtAdviceVal').Text = if ($app.Kb) { Get-LocalizedObjText $app.Kb.impact } else { '' }

    $window.FindName('TxtDefaultLabel').Text = Get-UiText 'inspectorResource'
    $ram = if ($app.Kb -and $app.Kb.ramImpactMb) { "~$($app.Kb.ramImpactMb) MB" } else { '—' }
    $window.FindName('TxtDefaultVal').Text = $ram
    $window.FindName('TxtPathLabel').Text = Get-UiText 'inspectorPackage'
    $window.FindName('TxtPathVal').Text = [string]$app.PackageFullName
}

function Show-CoreInspector {
    param([string]$ComponentId)
    $kb = $script:CoreKbMap[$ComponentId]
    if ($null -eq $kb) { Show-InspectorEmpty; return }
    $removed = [bool]$script:CoreState[$ComponentId]
    $window.FindName('SepPurpose').Visibility = 'Visible'
    $window.FindName('SepAdvice').Visibility = 'Visible'
    $window.FindName('SepPath').Visibility = 'Visible'
    $window.FindName('PathBox').Visibility = 'Visible'

    $window.FindName('TxtInspectorTitle').Text = Get-LocalizedObjText $kb.label
    $window.FindName('TxtInspectorSub').Text = Get-UiText 'kindCoreComponent'
    $window.FindName('TxtInspectorMeta').Text = if ($removed) { Get-UiText 'stateRemoved' } else { Get-UiText 'stateInstalled' }

    $window.FindName('TxtPurposeLabel').Text = Get-UiText 'inspectorPurpose'
    $window.FindName('TxtPurposeVal').Foreground = New-HexBrush '#E3E3E3'
    $window.FindName('TxtPurposeVal').Text = Get-LocalizedObjText $kb.description

    $window.FindName('TxtAdviceLabel').Text = Get-UiText 'inspectorImpact'
    $window.FindName('TxtAdviceBadge').Text = ''
    $window.FindName('TxtAdviceVal').Text = Get-LocalizedObjText $kb.impact

    $window.FindName('TxtDefaultLabel').Text = Get-UiText 'inspectorBlockKey'
    $window.FindName('TxtDefaultVal').Text = [string]$kb.registryBlock
    $window.FindName('TxtPathLabel').Text = Get-UiText 'inspectorUninstallCmd'
    $window.FindName('TxtPathVal').Text = [string]$kb.uninstallCommand
}

function Update-SearchHint {
    $q = $window.FindName('SearchBox').Text
    $hint = $window.FindName('TxtSearchHint')
    if ([string]::IsNullOrEmpty($q)) {
        $hint.Text = if ($script:CurrentMode -eq 'apps') { Get-UiText 'searchAppsPlaceholder' } else { Get-UiText 'searchServicesPlaceholder' }
        $hint.Visibility = 'Visible'
    } else {
        $hint.Visibility = 'Collapsed'
    }
}

function Update-AppSelectionCount {
    $selCnt = @($window.FindName('AppsGrid').SelectedItems).Count
    $base = Get-UiText 'btnUninstallApp'
    $window.FindName('LblBtnUninstallApp').Text = if ($selCnt -gt 1) { "$base ($selCnt)" } else { $base }
}

function Update-ServiceInspectorFromSelection {
    $selList = @($window.FindName('ServicesGrid').SelectedItems)
    if ($selList.Count -eq 0) {
        Show-InspectorEmpty
    } elseif ($selList.Count -eq 1) {
        Show-ServiceInspector $selList[0]
    } else {
        $runCnt = @($selList | Where-Object { $_.State -eq 'running' }).Count
        $coreCnt = @($selList | Where-Object { $_.Category -in @('core','driver','protected') }).Count
        $names = @($selList | Select-Object -First 8 | ForEach-Object { [string]$_.Name })
        $preview = $names -join ', '
        if ($selList.Count -gt 8) { $preview += ", +$($selList.Count - 8)" }
        $window.FindName('SepPurpose').Visibility = 'Visible'
        $window.FindName('SepAdvice').Visibility = 'Collapsed'
        $window.FindName('SepPath').Visibility = 'Collapsed'
        $window.FindName('PathBox').Visibility = 'Collapsed'
        $window.FindName('TxtInspectorTitle').Text = "$($selList.Count) selected"
        $window.FindName('TxtInspectorSub').Text = "$(Get-UiText 'stateRunning'): $runCnt · $(Get-UiText 'stateStopped'): $($selList.Count - $runCnt)"
        $window.FindName('TxtInspectorMeta').Text = if ($coreCnt -gt 0) { "Core / Driver: $coreCnt" } else { 'Ctrl / Shift / Ctrl+A' }
        $window.FindName('TxtPurposeLabel').Text = Get-UiText 'colServiceCode'
        $window.FindName('TxtPurposeVal').Foreground = New-HexBrush '#E3E3E3'
        $window.FindName('TxtPurposeVal').Text = $preview
        $window.FindName('TxtAdviceLabel').Text = ''
        $window.FindName('TxtAdviceBadge').Text = ''
        $window.FindName('TxtAdviceVal').Text = ''
        $window.FindName('TxtDefaultLabel').Text = ''
        $window.FindName('TxtDefaultVal').Text = ''
        $window.FindName('TxtPathLabel').Text = ''
        $window.FindName('TxtPathVal').Text = ''
    }
}

function Update-AppInspectorFromSelection {
    $selList = @($window.FindName('AppsGrid').SelectedItems)
    Update-AppSelectionCount
    if ($selList.Count -eq 0) {
        if ($script:SelectedCoreId) { Show-CoreInspector $script:SelectedCoreId } else { Show-InspectorEmpty }
    } elseif ($selList.Count -eq 1) {
        $script:SelectedCoreId = $null
        Update-CoreCardBorders
        Show-AppInspector $selList[0]
    } else {
        $script:SelectedCoreId = $null
        Update-CoreCardBorders
        $names = @($selList | Select-Object -First 8 | ForEach-Object { [string]$_.LocalName })
        $preview = $names -join ', '
        if ($selList.Count -gt 8) { $preview += ", +$($selList.Count - 8)" }
        $window.FindName('SepPurpose').Visibility = 'Visible'
        $window.FindName('SepAdvice').Visibility = 'Collapsed'
        $window.FindName('SepPath').Visibility = 'Collapsed'
        $window.FindName('PathBox').Visibility = 'Collapsed'
        $window.FindName('TxtInspectorTitle').Text = "$($selList.Count) selected"
        $window.FindName('TxtInspectorSub').Text = Get-UiText 'navApps'
        $window.FindName('TxtInspectorMeta').Text = 'Ctrl / Shift / Ctrl+A'
        $window.FindName('TxtPurposeLabel').Text = Get-UiText 'colLocalName'
        $window.FindName('TxtPurposeVal').Foreground = New-HexBrush '#E3E3E3'
        $window.FindName('TxtPurposeVal').Text = $preview
        $window.FindName('TxtAdviceLabel').Text = ''
        $window.FindName('TxtAdviceBadge').Text = ''
        $window.FindName('TxtAdviceVal').Text = ''
        $window.FindName('TxtDefaultLabel').Text = ''
        $window.FindName('TxtDefaultVal').Text = ''
        $window.FindName('TxtPathLabel').Text = ''
        $window.FindName('TxtPathVal').Text = ''
    }
}

function Update-Localization {
    $window.FlowDirection = if (Test-IsRtlLang) { 'RightToLeft' } else { 'LeftToRight' }
    $window.FindName('TxtProtectHeader').Text = Get-UiText 'sectionProtection'
    $window.FindName('LblNavAll').Text = Get-UiText 'navAll'
    $window.FindName('LblNavNormal').Text = Get-UiText 'navNormal'
    $window.FindName('LblNavRunning').Text = Get-UiText 'navRunning'
    $window.FindName('LblNavDisabled').Text = Get-UiText 'navDisabled'
    $window.FindName('LblNavCore').Text = Get-UiText 'navCore'
    $window.FindName('LblNavDriver').Text = Get-UiText 'navDriver'
    $window.FindName('LblNavApps').Text = Get-UiText 'navApps'
    $window.FindName('LblExportReg').Text = Get-UiText 'btnExportReg'
    $window.FindName('LblImportReg').Text = Get-UiText 'btnImportReg'
    $window.FindName('LblRestoreSettings').Text = Get-UiText 'btnRestoreSettings'
    $window.FindName('LblRestoreCore').Text = Get-UiText 'btnRestoreCore'
    $window.FindName('LblBtnReboot').Text = Get-UiText 'btnReboot'
    $window.FindName('LblBtnRescan').Text = Get-UiText 'btnRescan'
    $lblUpd = $window.FindName('LblBtnCheckUpdate')
    if ($null -ne $lblUpd) {
        $lblUpd.Text = Get-UiText 'btnCheckUpdate'
    }
    $txtVer = $window.FindName('TxtAppVersion')
    if ($null -ne $txtVer) {
        $txtVer.Text = "v$($script:CurrentVersion)"
    }
    $window.FindName('ColSvcCode').Header = Get-UiText 'colServiceCode'
    $window.FindName('ColSvcDisplay').Header = Get-UiText 'colDisplayName'
    $window.FindName('ColSvcType').Header = Get-UiText 'colServiceType'
    $window.FindName('ColSvcState').Header = Get-UiText 'colRunState'
    $window.FindName('ColSvcStart').Header = Get-UiText 'colStartType'
    $window.FindName('ColAppPkg').Header = Get-UiText 'colPackageName'
    $window.FindName('ColAppName').Header = Get-UiText 'colLocalName'
    $window.FindName('ColAppPub').Header = Get-UiText 'colPublisher'
    $window.FindName('ColAppRec').Header = Get-UiText 'colRecommend'
    $window.FindName('LblBtnStart').Text = Get-UiText 'btnStart'
    $window.FindName('LblBtnStop').Text = Get-UiText 'btnStop'
    $window.FindName('LblBtnKill').Text = Get-UiText 'btnKill'
    $window.FindName('BtnSetBoot').Content = Get-UiText 'btnSetBoot'
    $window.FindName('BtnSetSystem').Content = Get-UiText 'btnSetSystem'
    $window.FindName('BtnSetAuto').Content = Get-UiText 'btnSetAuto'
    $window.FindName('BtnSetManual').Content = Get-UiText 'btnSetManual'
    $window.FindName('LblBtnSetDisable').Text = Get-UiText 'btnSetDisable'
    $window.FindName('TxtCoreRemoveTitle').Text = Get-UiText 'coreRemoveHeading'
    $window.FindName('TxtCoreRemoveSub').Text = Get-UiText 'coreRemoveSub'
    $window.FindName('LblBtnUninstallBloat').Text = Get-UiText 'btnUninstallBloat'
    $window.FindName('LblBtnRestoreAllApps').Text = Get-UiText 'btnRestoreAllApps'
    $window.FindName('TxtInspectorHeader').Text = Get-UiText 'inspectorTitle'
    Update-AppSelectionCount
    Apply-DarkButtonStyles
    Update-ActiveNavStyles
    Refresh-CoreCards
    Update-SidebarCounts
    Rebuild-ServiceViewRows
    Rebuild-AppViewRows
    Update-SearchHint
    Refresh-Lists
}

function Refresh-Lists {
    $q = $window.FindName('SearchBox').Text
    if ($null -eq $q) { $q = '' }
    $ql = $q.ToLowerInvariant()

    Update-ActiveNavStyles
    Update-SearchHint

    $script:SuppressSelectionEvent = $true
    try {
        if ($script:CurrentMode -eq 'apps') {
            $window.FindName('ServicesPanel').Visibility = 'Collapsed'
            $window.FindName('AppsPanel').Visibility = 'Visible'
            $filteredApps = New-Object 'System.Collections.Generic.List[object]'
            foreach ($row in $script:AppViewRows) {
                if (-not $ql -or $row.SearchKey.Contains($ql)) {
                    $filteredApps.Add($row)
                }
            }
            $window.FindName('AppsGrid').ItemsSource = $filteredApps
            Update-AppInspectorFromSelection
        } else {
            $window.FindName('AppsPanel').Visibility = 'Collapsed'
            $window.FindName('ServicesPanel').Visibility = 'Visible'
            $m = $script:CurrentMode
            $filteredSvcs = New-Object 'System.Collections.Generic.List[object]'
            foreach ($row in $script:ServiceViewRows) {
                $ok = ($m -eq 'all') -or
                      ($m -eq 'normal' -and $row.Category -eq 'normal') -or
                      ($m -eq 'running' -and $row.State -eq 'running') -or
                      ($m -eq 'disabled' -and $row.StartType -eq 4) -or
                      ($m -eq 'core' -and ($row.Category -eq 'core' -or $row.Category -eq 'protected')) -or
                      ($m -eq 'driver' -and $row.Category -eq 'driver')
                if (-not $ok) { continue }
                if ($ql -and -not $row.SearchKey.Contains($ql)) { continue }
                $filteredSvcs.Add($row)
            }
            $svcGrid = $window.FindName('ServicesGrid')
            $svcGrid.ItemsSource = $filteredSvcs
            if ($filteredSvcs.Count -gt 0) {
                $svcGrid.SelectedIndex = 0
                Update-ServiceInspectorFromSelection
            } else {
                Show-InspectorEmpty
            }
        }
    } finally {
        $script:SuppressSelectionEvent = $false
    }
}

# --- Real Status Toast Timer ---
$script:ToastTimer = New-Object System.Windows.Threading.DispatcherTimer
$script:ToastTimer.Interval = [TimeSpan]::FromSeconds(4.5)
$script:ToastTimer.Add_Tick({
    $script:ToastTimer.Stop()
    $tb = $window.FindName('StatusToastBorder')
    if ($null -ne $tb) { $tb.Visibility = 'Collapsed' }
})

function Show-StatusToast {
    param([string]$Message, [string]$Level = 'info')
    $tb = $window.FindName('StatusToastBorder')
    $txt = $window.FindName('TxtStatusToast')
    if ($null -eq $tb -or $null -eq $txt) { return }
    $txt.Text = $Message
    if ($Level -eq 'ok') {
        $tb.Background = New-HexBrush '#1B2E22'
        $tb.BorderBrush = New-HexBrush '#2E6340'
        $txt.Foreground = New-HexBrush '#81C995'
    } elseif ($Level -eq 'err') {
        $tb.Background = New-HexBrush '#352020'
        $tb.BorderBrush = New-HexBrush '#7A3232'
        $txt.Foreground = New-HexBrush '#F28B82'
    } else {
        $tb.Background = New-HexBrush '#282A2C'
        $tb.BorderBrush = New-HexBrush '#3C4043'
        $txt.Foreground = New-HexBrush '#E3E3E3'
    }
    $tb.Visibility = 'Visible'
    $script:ToastTimer.Stop()
    $script:ToastTimer.Start()
}

$script:AppsLoaded = $false
function Ensure-AppsLoaded {
    if ($script:AppsLoaded) { return }
    $script:AppsLoaded = $true
    Show-StatusToast 'Scanning installed UWP / Appx packages...' 'info'
    Invoke-UiPump
    Scan-AllApps
    Update-SidebarCounts
}

function Select-ServicesByNames {
    param([string[]]$ServiceNames)
    if ($null -eq $ServiceNames -or $ServiceNames.Count -eq 0) { return }
    $nameSet = @{}
    foreach ($n in $ServiceNames) {
        if ($n) { $nameSet[$n.ToLower()] = $true }
    }
    $grid = $window.FindName('ServicesGrid')
    $grid.UnselectAll()
    $firstMatch = $null
    foreach ($item in @($grid.ItemsSource)) {
        $key = ([string]$item.Name).ToLower()
        if ($nameSet.ContainsKey($key)) {
            [void]$grid.SelectedItems.Add($item)
            if ($null -eq $firstMatch) { $firstMatch = $item }
        }
    }
    if ($null -ne $firstMatch) {
        $grid.ScrollIntoView($firstMatch)
    }
    Update-ServiceInspectorFromSelection
}

function Invoke-ServiceModification {
    param([scriptblock]$Action)
    $targets = @($window.FindName('ServicesGrid').SelectedItems)
    if ($targets.Count -eq 0) {
        Show-StatusToast (Get-UiText 'toastSelectItemFirst') 'info'
        return
    }
    $hasCore = @($targets | Where-Object { $_.Category -in @('core','driver','protected') }).Count -gt 0
    if ($hasCore) {
        if (-not (Show-CoreConfirmDialog)) { return }
    }
    $targetNames = @($targets | ForEach-Object { [string]$_.Name })
    $window.Cursor = [System.Windows.Input.Cursors]::Wait
    $okCnt = 0
    $failCnt = 0
    $lastMsg = ''
    $lastErr = ''
    $needsReboot = $false
    $script:PendingReboot = $false
    try {
        Invoke-UiPump
        foreach ($sel in $targets) {
            try {
                $result = & $Action $sel
                if ($result -is [hashtable]) {
                    $lastMsg = [string]$result.Message
                    if ($result.ContainsKey('NeedsReboot') -and $result.NeedsReboot) {
                        $needsReboot = $true
                    }
                    if ($result.Ok) {
                        $okCnt++
                    } else {
                        $failCnt++
                        $lastErr = [string]$result.Message
                    }
                } else {
                    $okCnt++
                }
            } catch {
                $failCnt++
                $lastErr = "[$($sel.Name)] " + $_.Exception.Message
            }
        }
        if ($script:PendingReboot) {
            $needsReboot = $true
            $script:PendingReboot = $false
        }
        Scan-AllServices
        Update-CoreComponentStates
        Refresh-CoreCards
        Update-SidebarCounts
        Refresh-Lists
        Select-ServicesByNames $targetNames
        if ($targets.Count -eq 1) {
            if ($lastMsg) {
                $lvl = if ($failCnt -eq 0) { 'ok' } else { 'err' }
                Show-StatusToast $lastMsg $lvl
            } elseif ($lastErr) {
                Show-StatusToast $lastErr 'err'
            }
        } else {
            $summary = "Batch: $okCnt OK / $failCnt Failed"
            if ($failCnt -gt 0 -and $lastErr) { $summary += " — $lastErr" }
            $lvl = if ($failCnt -eq 0) { 'ok' } elseif ($okCnt -eq 0) { 'err' } else { 'info' }
            Show-StatusToast $summary $lvl
        }
    } catch {
        Show-StatusToast $_.Exception.Message 'err'
    } finally {
        $window.Cursor = [System.Windows.Input.Cursors]::Arrow
    }
    if ($needsReboot) {
        Show-RebootRequiredDialog
    }
}

# --- Wire Events ---
$langCombo.Add_SelectionChanged({
    if ($null -ne $langCombo.SelectedItem) {
        $script:CurrentLang = [string]$langCombo.SelectedItem.Tag
        Update-Localization
    }
})

$script:SearchTimer = New-Object System.Windows.Threading.DispatcherTimer
$script:SearchTimer.Interval = [TimeSpan]::FromMilliseconds(120)
$script:SearchTimer.Add_Tick({
    $script:SearchTimer.Stop()
    Refresh-Lists
})
$window.FindName('SearchBox').Add_TextChanged({
    Update-SearchHint
    $script:SearchTimer.Stop()
    $script:SearchTimer.Start()
})
$window.FindName('BtnRescan').Add_Click({
    $window.Cursor = [System.Windows.Input.Cursors]::Wait
    try {
        Scan-AllServices
        $script:AppsLoaded = $true
        Scan-AllApps
        Update-CoreComponentStates
        Refresh-CoreCards
        Update-SidebarCounts
        Refresh-Lists
        Show-StatusToast "$(Get-UiText 'toastRescanned') ($($script:AllServices.Count) / $($script:AllApps.Count))" 'ok'
    } finally {
        $window.Cursor = [System.Windows.Input.Cursors]::Arrow
    }
})

$window.FindName('NavAll').Add_Click({ $script:CurrentMode = 'all'; Refresh-Lists })
$window.FindName('NavNormal').Add_Click({ $script:CurrentMode = 'normal'; Refresh-Lists })
$window.FindName('NavRunning').Add_Click({ $script:CurrentMode = 'running'; Refresh-Lists })
$window.FindName('NavDisabled').Add_Click({ $script:CurrentMode = 'disabled'; Refresh-Lists })
$window.FindName('NavCore').Add_Click({ $script:CurrentMode = 'core'; Refresh-Lists })
$window.FindName('NavDriver').Add_Click({ $script:CurrentMode = 'driver'; Refresh-Lists })
$window.FindName('NavApps').Add_Click({
    $script:CurrentMode = 'apps'
    Refresh-Lists
    if (-not $script:AppsLoaded) {
        $window.Cursor = [System.Windows.Input.Cursors]::Wait
        try {
            Ensure-AppsLoaded
            Refresh-Lists
        } finally {
            $window.Cursor = [System.Windows.Input.Cursors]::Arrow
        }
    }
})

$window.FindName('ServicesGrid').Add_SelectionChanged({
    if (-not $script:SuppressSelectionEvent) {
        Update-ServiceInspectorFromSelection
    }
})

$window.FindName('AppsGrid').Add_SelectionChanged({
    if (-not $script:SuppressSelectionEvent) {
        Update-AppInspectorFromSelection
    }
})

$window.FindName('CardIE').Add_MouseLeftButtonDown({ $window.FindName('AppsGrid').UnselectAll(); $script:SelectedCoreId = 'ie'; Update-CoreCardBorders; Show-CoreInspector 'ie' })
$window.FindName('CardEdge').Add_MouseLeftButtonDown({ $window.FindName('AppsGrid').UnselectAll(); $script:SelectedCoreId = 'edge'; Update-CoreCardBorders; Show-CoreInspector 'edge' })
$window.FindName('CardOneDrive').Add_MouseLeftButtonDown({ $window.FindName('AppsGrid').UnselectAll(); $script:SelectedCoreId = 'onedrive'; Update-CoreCardBorders; Show-CoreInspector 'onedrive' })
$window.FindName('CardFirewall').Add_MouseLeftButtonDown({ $window.FindName('AppsGrid').UnselectAll(); $script:SelectedCoreId = 'firewall'; Update-CoreCardBorders; Show-CoreInspector 'firewall' })

$window.FindName('BtnStart').Add_Click({ Invoke-ServiceModification { param($s) return (Invoke-RealServiceStart $s.Name) } })
$window.FindName('BtnStop').Add_Click({ Invoke-ServiceModification { param($s) return (Invoke-RealServiceStop $s.Name) } })
$window.FindName('BtnKill').Add_Click({ Invoke-ServiceModification { param($s) return (Invoke-RealServiceKill $s.Name) } })
$window.FindName('BtnSetBoot').Add_Click({ Invoke-ServiceModification { param($s) $r = Set-ServiceStartForced -ServiceName $s.Name -StartValue 0; $msg = if ($r.Ok) { "[$($s.Name)] Start = 0 (Boot)" } else { "[$($s.Name)] $($r.Message)" }; return @{ Ok = $r.Ok; NeedsReboot = [bool]$r.NeedsReboot; Message = $msg } } })
$window.FindName('BtnSetSystem').Add_Click({ Invoke-ServiceModification { param($s) $r = Set-ServiceStartForced -ServiceName $s.Name -StartValue 1; $msg = if ($r.Ok) { "[$($s.Name)] Start = 1 (System)" } else { "[$($s.Name)] $($r.Message)" }; return @{ Ok = $r.Ok; NeedsReboot = [bool]$r.NeedsReboot; Message = $msg } } })
$window.FindName('BtnSetAuto').Add_Click({ Invoke-ServiceModification { param($s) $r = Set-ServiceStartForced -ServiceName $s.Name -StartValue 2; $msg = if ($r.Ok) { "[$($s.Name)] Start = 2 (Auto)" } else { "[$($s.Name)] $($r.Message)" }; return @{ Ok = $r.Ok; NeedsReboot = [bool]$r.NeedsReboot; Message = $msg } } })
$window.FindName('BtnSetManual').Add_Click({ Invoke-ServiceModification { param($s) $r = Set-ServiceStartForced -ServiceName $s.Name -StartValue 3; $msg = if ($r.Ok) { "[$($s.Name)] Start = 3 (Manual)" } else { "[$($s.Name)] $($r.Message)" }; return @{ Ok = $r.Ok; NeedsReboot = [bool]$r.NeedsReboot; Message = $msg } } })
$window.FindName('BtnSetDisable').Add_Click({ Invoke-ServiceModification { param($s) return (Set-ServiceStartForced -ServiceName $s.Name -StartValue 4) } })

$window.FindName('BtnRemoveIE').Add_Click({
    if (-not (Show-CoreConfirmDialog)) { return }
    $script:PendingReboot = $false
    $window.Cursor = [System.Windows.Input.Cursors]::Wait
    try { Show-StatusToast 'Removing Internet Explorer Legacy...' 'info'; Invoke-UiPump; Remove-CoreComponent 'ie'; Show-StatusToast ((Get-UiText 'toastCoreRemoved').Replace('{name}', 'Internet Explorer Legacy')) 'ok' }
    finally { $window.Cursor = [System.Windows.Input.Cursors]::Arrow }
    if ($script:PendingReboot) { $script:PendingReboot = $false; Show-RebootRequiredDialog }
})
$window.FindName('BtnRemoveEdge').Add_Click({
    if (-not (Show-CoreConfirmDialog)) { return }
    $script:PendingReboot = $false
    $window.Cursor = [System.Windows.Input.Cursors]::Wait
    try { Show-StatusToast 'Removing Microsoft Edge...' 'info'; Invoke-UiPump; Remove-CoreComponent 'edge'; Show-StatusToast ((Get-UiText 'toastCoreRemoved').Replace('{name}', 'Microsoft Edge')) 'ok' }
    finally { $window.Cursor = [System.Windows.Input.Cursors]::Arrow }
    if ($script:PendingReboot) { $script:PendingReboot = $false; Show-RebootRequiredDialog }
})
$window.FindName('BtnRemoveOneDrive').Add_Click({
    if (-not (Show-CoreConfirmDialog)) { return }
    $script:PendingReboot = $false
    $window.Cursor = [System.Windows.Input.Cursors]::Wait
    try { Show-StatusToast 'Removing OneDrive...' 'info'; Invoke-UiPump; Remove-CoreComponent 'onedrive'; Show-StatusToast ((Get-UiText 'toastCoreRemoved').Replace('{name}', 'OneDrive')) 'ok' }
    finally { $window.Cursor = [System.Windows.Input.Cursors]::Arrow }
    if ($script:PendingReboot) { $script:PendingReboot = $false; Show-RebootRequiredDialog }
})
$window.FindName('BtnRemoveFirewall').Add_Click({
    if (-not (Show-CoreConfirmDialog)) { return }
    $script:PendingReboot = $false
    $window.Cursor = [System.Windows.Input.Cursors]::Wait
    try { Show-StatusToast 'Disabling and blocking Windows Firewall...' 'info'; Invoke-UiPump; Remove-CoreComponent 'firewall'; Show-StatusToast ((Get-UiText 'toastCoreRemoved').Replace('{name}', 'Windows Firewall')) 'ok' }
    finally { $window.Cursor = [System.Windows.Input.Cursors]::Arrow }
    if ($script:PendingReboot) { $script:PendingReboot = $false; Show-RebootRequiredDialog }
})

$window.FindName('BtnUninstallApp').Add_Click({
    $rows = @($window.FindName('AppsGrid').SelectedItems)
    if ($rows.Count -eq 0) { Show-StatusToast (Get-UiText 'toastSelectItemFirst') 'info'; return }
    if (-not $script:AppxSupported) { Show-StatusToast 'Appx / UWP is not supported on this Windows version.' 'err'; return }
    $window.Cursor = [System.Windows.Input.Cursors]::Wait
    $okCnt = 0
    $failCnt = 0
    $lastErr = ''
    try {
        foreach ($row in $rows) {
            $app = $row.Raw
            try {
                Remove-AppxPackage -Package $app.PackageFullName -AllUsers -ErrorAction SilentlyContinue
                Get-AppxProvisionedPackage -Online -ErrorAction SilentlyContinue | Where-Object { $_.DisplayName -eq $app.PackageName } | Remove-AppxProvisionedPackage -Online -ErrorAction SilentlyContinue
                Add-UninstalledRecord -Kind 'appx' -Id $app.PackageName -Name $app.PackageName -PackageFullName $app.PackageFullName -OriginalPath $app.ManifestPath
                $okCnt++
            } catch {
                $failCnt++
                $lastErr = $_.Exception.Message
            }
        }
        Scan-AllApps
        Update-SidebarCounts
        Refresh-Lists
        Update-AppSelectionCount
        if ($rows.Count -eq 1) {
            if ($failCnt -eq 0) {
                Show-StatusToast ((Get-UiText 'toastAppUninstalled').Replace('{name}', $rows[0].Raw.PackageName)) 'ok'
            } else {
                Show-StatusToast $lastErr 'err'
            }
        } else {
            $lvl = if ($failCnt -eq 0) { 'ok' } elseif ($okCnt -eq 0) { 'err' } else { 'info' }
            Show-StatusToast "Batch Uninstall: $okCnt OK / $failCnt Failed" $lvl
        }
    } finally {
        $window.Cursor = [System.Windows.Input.Cursors]::Arrow
    }
})

$window.FindName('BtnSelectiveRestore').Add_Click({ Show-SelectiveRestoreDialog })

$window.FindName('BtnUninstallBloat').Add_Click({
    if (-not $script:AppxSupported) { Show-StatusToast 'Appx / UWP is not supported on this Windows version.' 'err'; return }
    $window.Cursor = [System.Windows.Input.Cursors]::Wait
    $cnt = 0
    try {
        foreach ($app in @($script:AllApps)) {
            if ($app.Kb -and $app.Kb.recommendation -eq 'strongly_recommend') {
                Remove-AppxPackage -Package $app.PackageFullName -AllUsers -ErrorAction SilentlyContinue
                Get-AppxProvisionedPackage -Online -ErrorAction SilentlyContinue | Where-Object { $_.DisplayName -eq $app.PackageName } | Remove-AppxProvisionedPackage -Online -ErrorAction SilentlyContinue
                Add-UninstalledRecord -Kind 'appx' -Id $app.PackageName -Name $app.PackageName -PackageFullName $app.PackageFullName -OriginalPath $app.ManifestPath
                $cnt++
            }
        }
        Scan-AllApps
        Update-SidebarCounts
        Refresh-Lists
        Show-StatusToast ((Get-UiText 'toastBloatRemoved').Replace('{count}', [string]$cnt)) 'ok'
    } finally {
        $window.Cursor = [System.Windows.Input.Cursors]::Arrow
    }
})

$window.FindName('BtnRestoreAllApps').Add_Click({
    $script:PendingReboot = $false
    $window.Cursor = [System.Windows.Input.Cursors]::Wait
    $recs = @(Load-UninstalledRecords)
    try {
        foreach ($rec in $recs) {
            if ($rec.kind -eq 'core') {
                Restore-CoreComponent -ComponentId $rec.id
            } elseif ($rec.kind -eq 'appx' -and $rec.originalPath -and (Test-Path $rec.originalPath)) {
                Add-AppxPackage -DisableDevelopmentMode -Register $rec.originalPath -ErrorAction SilentlyContinue
                Remove-UninstalledRecord -Kind 'appx' -Id $rec.id
            }
        }
        Scan-AllServices
        Scan-AllApps
        Update-CoreComponentStates
        Refresh-CoreCards
        Update-SidebarCounts
        Refresh-Lists
        Show-StatusToast ((Get-UiText 'toastAllAppsRestored').Replace('{count}', [string]$recs.Count)) 'ok'
    } finally {
        $window.Cursor = [System.Windows.Input.Cursors]::Arrow
    }
    if ($script:PendingReboot) { $script:PendingReboot = $false; Show-RebootRequiredDialog }
})

$window.FindName('BtnExportReg').Add_Click({
    $sfd = New-Object System.Windows.Forms.SaveFileDialog
    $sfd.Filter = 'Registry Files (*.reg)|*.reg'
    $sfd.FileName = 'ServiceStudio_Backup.reg'
    if ($sfd.ShowDialog() -eq 'OK') {
        $out = (& reg.exe export 'HKLM\SYSTEM\CurrentControlSet\Services' $sfd.FileName /y 2>&1) | Out-String
        if ($LASTEXITCODE -eq 0) {
            Show-StatusToast "$(Get-UiText 'toastRegExported') -> $($sfd.FileName)" 'ok'
        } else {
            Show-StatusToast $out.Trim() 'err'
        }
    }
})

$window.FindName('BtnImportReg').Add_Click({
    $ofd = New-Object System.Windows.Forms.OpenFileDialog
    $ofd.Filter = 'Registry Files (*.reg)|*.reg'
    if ($ofd.ShowDialog() -eq 'OK') {
        $out = (& reg.exe import $ofd.FileName 2>&1) | Out-String
        $code = $LASTEXITCODE
        Scan-AllServices
        Update-CoreComponentStates
        Refresh-CoreCards
        Update-SidebarCounts
        Refresh-Lists
        if ($code -eq 0) {
            Show-StatusToast (Get-UiText 'toastRegImported') 'ok'
        } else {
            Show-StatusToast $out.Trim() 'err'
        }
    }
})

$window.FindName('BtnRestoreSettings').Add_Click({
    if (-not (Test-Path $script:SnapshotPath)) {
        Show-StatusToast 'Initial settings snapshot not found yet.' 'err'
        return
    }
    $script:PendingReboot = $false
    $window.Cursor = [System.Windows.Input.Cursors]::Wait
    try {
        Restore-AllSettingsOnly
        Scan-AllServices
        Update-CoreComponentStates
        Refresh-CoreCards
        Update-SidebarCounts
        Refresh-Lists
        Show-StatusToast (Get-UiText 'toastSettingsRestored') 'ok'
    } finally {
        $window.Cursor = [System.Windows.Input.Cursors]::Arrow
    }
    if ($script:PendingReboot) { $script:PendingReboot = $false; Show-RebootRequiredDialog }
})

$window.FindName('BtnRestoreCore').Add_Click({
    if (-not (Show-CoreConfirmDialog)) { return }
    $script:PendingReboot = $false
    $window.Cursor = [System.Windows.Input.Cursors]::Wait
    $okCnt = 0
    $failCnt = 0
    try {
        foreach ($s in @($script:AllServices)) {
            if ($s.Category -in @('core','driver','protected')) {
                $r = Set-ServiceStartForced -ServiceName $s.Name -StartValue ([int]$s.DefaultStart)
                if ($r.NeedsReboot) { $script:PendingReboot = $true }
                if ($r.Ok) { $okCnt++ } else { $failCnt++ }
            }
        }
        Scan-AllServices
        Update-CoreComponentStates
        Refresh-CoreCards
        Update-SidebarCounts
        Refresh-Lists
        $lvl = if ($failCnt -eq 0) { 'ok' } else { 'info' }
        Show-StatusToast "$(Get-UiText 'toastCoreRestored') (OK: $okCnt, Failed: $failCnt)" $lvl
    } finally {
        $window.Cursor = [System.Windows.Input.Cursors]::Arrow
    }
    if ($script:PendingReboot) { $script:PendingReboot = $false; Show-RebootRequiredDialog }
})

$window.FindName('BtnCheckUpdate').Add_Click({
    Show-UpdateCheckDialog
})

$window.FindName('BtnReboot').Add_Click({
    if (Show-RebootConfirmDialog) {
        cmd.exe /c "shutdown /r /t 0"
    }
})

# --- Instant Launch: Show window FIRST, then scan live services asynchronously (~40ms!) ---
Update-Localization
$window.Add_ContentRendered({
    $window.Dispatcher.BeginInvoke([System.Windows.Threading.DispatcherPriority]::Background, [Action]{
        Load-LockState
        Scan-AllServices
        if (-not (Test-Path $script:SnapshotPath)) {
            Save-InitialSnapshot
        }
        Update-CoreComponentStates
        Refresh-CoreCards
        Update-SidebarCounts
        Refresh-Lists

        if ($script:LaunchedUpdated) {
            $script:LaunchedUpdated = $false
            $pendingVer = Get-AppPendingVersion
            Clear-AppPendingVersion
            $normPending = Get-NormalizedAppVersion $pendingVer
            if (-not [string]::IsNullOrWhiteSpace($normPending) -and (Compare-AppVersions -LocalVer $script:CurrentVersion -RemoteVer $normPending) -gt 0) {
                $newVer = $normPending
                $script:CurrentVersion = $newVer
                Set-AppCurrentVersion -Ver $newVer
                $txtVer = $window.FindName('TxtAppVersion')
                if ($null -ne $txtVer) {
                    $txtVer.Text = "v$($script:CurrentVersion)"
                }
                if ((Get-AppNotifiedVersion) -ne $newVer) {
                    Show-UpdateCompleteDialog -Version $newVer
                }
            }
        }
    }) | Out-Null
})
[void]$window.ShowDialog()
