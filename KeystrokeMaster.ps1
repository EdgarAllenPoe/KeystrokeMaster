[CmdletBinding()]
param(
    [string]$MappingFile = (Join-Path -Path $PSScriptRoot -ChildPath 'mappings.json'),
    [switch]$DisableMissNotification
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

Add-Type -AssemblyName System.Windows.Forms
Add-Type -AssemblyName System.Drawing

$hookSource = @"
using System;
using System.Diagnostics;
using System.Runtime.InteropServices;

public static class GlobalKeyboardHook
{
    private const int WH_KEYBOARD_LL = 13;
    private const int WM_KEYDOWN = 0x0100;
    private const int WM_SYSKEYDOWN = 0x0104;

    public delegate IntPtr HookProc(int nCode, IntPtr wParam, IntPtr lParam);

    [DllImport("user32.dll", CharSet = CharSet.Auto, SetLastError = true)]
    private static extern IntPtr SetWindowsHookEx(int idHook, HookProc lpfn, IntPtr hMod, uint dwThreadId);

    [DllImport("user32.dll", CharSet = CharSet.Auto, SetLastError = true)]
    [return: MarshalAs(UnmanagedType.Bool)]
    private static extern bool UnhookWindowsHookEx(IntPtr hhk);

    [DllImport("user32.dll", CharSet = CharSet.Auto, SetLastError = true)]
    private static extern IntPtr CallNextHookEx(IntPtr hhk, int nCode, IntPtr wParam, IntPtr lParam);

    [DllImport("kernel32.dll", CharSet = CharSet.Auto, SetLastError = true)]
    private static extern IntPtr GetModuleHandle(string lpModuleName);

    [StructLayout(LayoutKind.Sequential)]
    public struct KBDLLHOOKSTRUCT
    {
        public uint vkCode;
        public uint scanCode;
        public uint flags;
        public uint time;
        public IntPtr dwExtraInfo;
    }

    public static IntPtr InstallHook(HookProc proc)
    {
        using (Process curProcess = Process.GetCurrentProcess())
        using (ProcessModule curModule = curProcess.MainModule)
        {
            return SetWindowsHookEx(WH_KEYBOARD_LL, proc, GetModuleHandle(curModule.ModuleName), 0);
        }
    }

    public static bool UninstallHook(IntPtr hookHandle)
    {
        return UnhookWindowsHookEx(hookHandle);
    }

    public static IntPtr Continue(IntPtr hookHandle, int nCode, IntPtr wParam, IntPtr lParam)
    {
        return CallNextHookEx(hookHandle, nCode, wParam, lParam);
    }

    public static bool IsKeyDownMessage(IntPtr wParam)
    {
        int message = wParam.ToInt32();
        return message == WM_KEYDOWN || message == WM_SYSKEYDOWN;
    }

    public static KBDLLHOOKSTRUCT ReadKbdStruct(IntPtr lParam)
    {
        return (KBDLLHOOKSTRUCT)Marshal.PtrToStructure(lParam, typeof(KBDLLHOOKSTRUCT));
    }
}
"@

Add-Type -TypeDefinition $hookSource -Language CSharp

$script:mappings = @{}
$script:typedBuffer = ''
$script:maxKeywordLength = 0
$script:isPasting = $false

$tray = New-Object System.Windows.Forms.NotifyIcon
$tray.Icon = [System.Drawing.SystemIcons]::Information
$tray.Visible = $true
$tray.Text = 'KeystrokeMaster'

$reloadTimer = New-Object System.Windows.Forms.Timer
$reloadTimer.Interval = 250
$reloadTimer.add_Tick({
    $reloadTimer.Stop()
    Load-Mappings -Path $MappingFile
})

function Show-Notification {
    param(
        [string]$Title,
        [string]$Message,
        [int]$Timeout = 1500
    )

    if ($DisableMissNotification) {
        return
    }

    $tray.BalloonTipTitle = $Title
    $tray.BalloonTipText = $Message
    $tray.ShowBalloonTip($Timeout)
}

function Show-StartupNotification {
    param(
        [string]$Message,
        [int]$Timeout = 2000
    )

    $tray.BalloonTipTitle = 'KeystrokeMaster'
    $tray.BalloonTipText = $Message
    $tray.ShowBalloonTip($Timeout)
}

function Load-Mappings {
    param([Parameter(Mandatory = $true)][string]$Path)

    if (-not (Test-Path -LiteralPath $Path)) {
        throw "Mapping file not found: $Path"
    }

    $raw = Get-Content -LiteralPath $Path -Raw -Encoding UTF8
    $json = $raw | ConvertFrom-Json

    $newMap = @{}
    foreach ($item in $json.PSObject.Properties) {
        if ($item.Name -notmatch '^[A-Za-z0-9]+$') {
            Write-Warning "Ignoring invalid key '$($item.Name)' (only letters and numbers are allowed)."
            continue
        }

        $newMap[$item.Name.ToLowerInvariant()] = [string]$item.Value
    }

    $script:mappings = $newMap
    if ($newMap.Count -gt 0) {
        $script:maxKeywordLength = ($newMap.Keys | Measure-Object -Property Length -Maximum).Maximum
    }
    else {
        $script:maxKeywordLength = 0
    }

    Write-Host ("[{0}] Loaded {1} mappings from {2}" -f (Get-Date -Format 'u'), $newMap.Count, $Path)
}

function Paste-Text {
    param([Parameter(Mandatory = $true)][string]$Text)

    $oldClipboard = $null
    $hasOldClipboard = $false

    try {
        if ([System.Windows.Forms.Clipboard]::ContainsText()) {
            $oldClipboard = [System.Windows.Forms.Clipboard]::GetText()
            $hasOldClipboard = $true
        }
    }
    catch {
        $hasOldClipboard = $false
    }

    [System.Windows.Forms.Clipboard]::SetText($Text)
    Start-Sleep -Milliseconds 40
    [System.Windows.Forms.SendKeys]::SendWait('^v')
    Start-Sleep -Milliseconds 40

    if ($hasOldClipboard) {
        [System.Windows.Forms.Clipboard]::SetText($oldClipboard)
    }
}

function Handle-Key {
    param([Parameter(Mandatory = $true)][uint32]$VirtualKey)

    if ($script:isPasting) {
        return
    }

    $isEnter = ($VirtualKey -eq 13)

    if ($VirtualKey -eq 8) {
        if ($script:typedBuffer.Length -gt 0) {
            $script:typedBuffer = $script:typedBuffer.Substring(0, $script:typedBuffer.Length - 1)
        }
        return
    }

    if ($isEnter) {
        if ($script:typedBuffer -match ':([A-Za-z0-9]+)$') {
            $keyword = $matches[1]
            $lookup = $keyword.ToLowerInvariant()
            if ($script:mappings.ContainsKey($lookup)) {
                $replacement = $script:mappings[$lookup]
                $toErase = $keyword.Length + 1

                $script:isPasting = $true
                try {
                    for ($i = 0; $i -lt $toErase; $i++) {
                        [System.Windows.Forms.SendKeys]::SendWait('{BACKSPACE}')
                    }
                    Paste-Text -Text $replacement
                }
                finally {
                    $script:isPasting = $false
                }
            }
            else {
                Show-Notification -Title 'No mapping found' -Message ("No replacement for :{0}" -f $keyword)
            }
        }

        $script:typedBuffer = ''
        return
    }

    if (($VirtualKey -ge 48 -and $VirtualKey -le 57) -or ($VirtualKey -ge 65 -and $VirtualKey -le 90)) {
        $char = [char]$VirtualKey
        $script:typedBuffer += $char
    }
    elseif ($VirtualKey -eq 186) {
        $script:typedBuffer += ':'
    }
    else {
        $script:typedBuffer = ''
    }

    $limit = [Math]::Max(64, $script:maxKeywordLength + 1)
    if ($script:typedBuffer.Length -gt $limit) {
        $script:typedBuffer = $script:typedBuffer.Substring($script:typedBuffer.Length - $limit)
    }
}

Load-Mappings -Path $MappingFile

$watcher = New-Object System.IO.FileSystemWatcher
$watcher.Path = [System.IO.Path]::GetDirectoryName((Resolve-Path -LiteralPath $MappingFile).Path)
$watcher.Filter = [System.IO.Path]::GetFileName($MappingFile)
$watcher.NotifyFilter = [System.IO.NotifyFilters]'LastWrite, Size, FileName'

$changedAction = {
    $reloadTimer.Stop()
    $reloadTimer.Start()
}

$subscriptions = @(
    Register-ObjectEvent -InputObject $watcher -EventName Changed -Action $changedAction,
    Register-ObjectEvent -InputObject $watcher -EventName Created -Action $changedAction,
    Register-ObjectEvent -InputObject $watcher -EventName Renamed -Action $changedAction
)

$watcher.EnableRaisingEvents = $true

$hookProc = [GlobalKeyboardHook+HookProc]{
    param($nCode, $wParam, $lParam)

    if ($nCode -ge 0 -and [GlobalKeyboardHook]::IsKeyDownMessage($wParam)) {
        $kbd = [GlobalKeyboardHook]::ReadKbdStruct($lParam)
        Handle-Key -VirtualKey $kbd.vkCode
    }

    return [GlobalKeyboardHook]::Continue([IntPtr]::Zero, $nCode, $wParam, $lParam)
}

$hookHandle = [GlobalKeyboardHook]::InstallHook($hookProc)
if ($hookHandle -eq [IntPtr]::Zero) {
    throw 'Unable to install keyboard hook.'
}

$cleanup = {
    if ($hookHandle -ne [IntPtr]::Zero) {
        [GlobalKeyboardHook]::UninstallHook($hookHandle) | Out-Null
    }

    foreach ($sub in $subscriptions) {
        Unregister-Event -SubscriptionId $sub.Id -ErrorAction SilentlyContinue
    }

    if ($watcher) {
        $watcher.Dispose()
    }

    if ($tray) {
        $tray.Visible = $false
        $tray.Dispose()
    }
}

$null = Register-EngineEvent PowerShell.Exiting -Action $cleanup

Write-Host 'KeystrokeMaster started successfully.'
Write-Host 'Tray icon created and global keyboard listener is active.'
Show-StartupNotification -Message 'KeystrokeMaster started successfully and is running in the system tray.'
Write-Host 'KeystrokeMaster is running. Type :keyword then Enter in any app.'
Write-Host 'Press Ctrl+C in this console to stop.'
[System.Windows.Forms.Application]::Run()
