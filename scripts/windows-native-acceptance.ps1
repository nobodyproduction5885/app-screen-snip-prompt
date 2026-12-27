$ErrorActionPreference = 'Stop'
$PSNativeCommandUseErrorActionPreference = $false

$Repo = Split-Path -Parent $PSScriptRoot
$Artifact = Join-Path $Repo 'release\Screen-Snip-Prompt-0.1.0-x64.exe'
$EvidenceRoot = Join-Path $Repo '.artifacts\windows-native-acceptance'
$EvidencePath = Join-Path $EvidenceRoot 'result.json'
$TempRoot = Join-Path $env:TEMP ('screen-snip-prompt-accept-' + [guid]::NewGuid().ToString('N'))
$AcceptanceHotkey = 'Ctrl+Alt+Shift+F12'

New-Item -ItemType Directory -Path $EvidenceRoot -Force | Out-Null
if (Test-Path -LiteralPath $EvidencePath) { Remove-Item -LiteralPath $EvidencePath -Force }
New-Item -ItemType Directory -Path $TempRoot -Force | Out-Null

Add-Type -AssemblyName System.Windows.Forms

if (-not ('ScreenSnipNative' -as [type])) {
    Add-Type @'
using System;
using System.Runtime.InteropServices;

public static class ScreenSnipNative {
    [DllImport("user32.dll", SetLastError=true)]
    public static extern bool RegisterHotKey(IntPtr hWnd, int id, uint fsModifiers, uint vk);

    [DllImport("user32.dll", SetLastError=true)]
    public static extern bool UnregisterHotKey(IntPtr hWnd, int id);

    [DllImport("user32.dll")]
    public static extern bool SetCursorPos(int x, int y);

    [DllImport("user32.dll")]
    public static extern void mouse_event(uint flags, uint dx, uint dy, uint data, UIntPtr extraInfo);

    [StructLayout(LayoutKind.Sequential)]
    public struct MOUSEINPUT {
        public int dx;
        public int dy;
        public uint mouseData;
        public uint dwFlags;
        public uint time;
        public UIntPtr dwExtraInfo;
    }

    [StructLayout(LayoutKind.Sequential)]
    public struct KEYBDINPUT {
        public ushort wVk;
        public ushort wScan;
        public uint dwFlags;
        public uint time;
        public UIntPtr dwExtraInfo;
    }

    [StructLayout(LayoutKind.Sequential)]
    public struct HARDWAREINPUT {
        public uint uMsg;
        public ushort wParamL;
        public ushort wParamH;
    }

    [StructLayout(LayoutKind.Explicit)]
    public struct INPUTUNION {
        [FieldOffset(0)]
        public MOUSEINPUT mi;

        [FieldOffset(0)]
        public KEYBDINPUT ki;

        [FieldOffset(0)]
        public HARDWAREINPUT hi;
    }

    [StructLayout(LayoutKind.Sequential)]
    public struct INPUT {
        public uint type;
        public INPUTUNION U;
    }

    [DllImport("user32.dll", SetLastError=true)]
    public static extern uint SendInput(uint count, INPUT[] inputs, int size);

    private const uint INPUT_KEYBOARD = 1;
    private const uint KEYEVENTF_KEYUP = 0x0002;

    private static INPUT Key(ushort vk, bool up) {
        INPUT input = new INPUT();
        input.type = INPUT_KEYBOARD;
        input.U.ki.wVk = vk;
        input.U.ki.wScan = 0;
        input.U.ki.dwFlags = up ? KEYEVENTF_KEYUP : 0;
        input.U.ki.time = 0;
        input.U.ki.dwExtraInfo = UIntPtr.Zero;
        return input;
    }

    public static int InputSize() {
        return Marshal.SizeOf(typeof(INPUT));
    }

    public static bool SendKey(ushort vk) {
        INPUT[] inputs = new INPUT[] {
            Key(vk, false),
            Key(vk, true)
        };
        return SendInput((uint)inputs.Length, inputs, InputSize()) == inputs.Length;
    }

    public static bool SendChord(ushort[] modifiers, ushort key) {
        INPUT[] inputs = new INPUT[modifiers.Length * 2 + 2];
        int index = 0;

        foreach (ushort modifier in modifiers) {
            inputs[index++] = Key(modifier, false);
        }

        inputs[index++] = Key(key, false);
        inputs[index++] = Key(key, true);

        for (int i = modifiers.Length - 1; i >= 0; i--) {
            inputs[index++] = Key(modifiers[i], true);
        }

        return SendInput((uint)inputs.Length, inputs, InputSize()) == inputs.Length;
    }
}
'@
}

$Processes = New-Object System.Collections.Generic.List[System.Diagnostics.Process]
$Observations = New-Object System.Collections.Generic.List[object]
$Failure = $null
$Cleanup = 'PASS'
$ReservedHotkey = $false
$RunLog = $null
$ProbeLog = $null
$ProbeEvents = @()
$SecondLaunch = [ordered]@{
    started = $false
    launcherExited = $false
    launcherExitCode = $null
    lockRejected = $false
    firstInstanceSurvived = $false
    extractionIsolated = $false
}

function Add-Observation {
    param([string]$Id, [string]$Detail)
    $Observations.Add([ordered]@{
        id = $Id
        status = 'PASS'
        executed = $true
        scenarios = 1
        cleanup = 'PASS'
        detail = $Detail
    })
}

function Read-Events {
    param([string]$Path)
    if (-not (Test-Path -LiteralPath $Path -PathType Leaf)) { return @() }
    $events = @()
    foreach ($line in Get-Content -LiteralPath $Path) {
        if ([string]::IsNullOrWhiteSpace($line)) { continue }
        try { $events += ($line | ConvertFrom-Json) } catch { }
    }
    return @($events)
}

function Wait-Event {
    param(
        [string]$Path,
        [string]$Event,
        [int]$MinimumCount = 1,
        [int]$TimeoutSeconds = 45,
        [switch]$FailOnCaptureError
    )
    $timer = [Diagnostics.Stopwatch]::StartNew()
    while ($timer.Elapsed.TotalSeconds -lt $TimeoutSeconds) {
        $events = @(Read-Events $Path)
        $matches = @($events | Where-Object { $_.event -eq $Event })
        if ($matches.Count -ge $MinimumCount) { return $matches[-1] }

        if ($FailOnCaptureError) {
            $captureError = @($events | Where-Object { $_.event -eq 'capture-error' } | Select-Object -Last 1)
            if ($captureError.Count -gt 0) {
                $detail = $captureError[0] | ConvertTo-Json -Compress -Depth 8
                throw "Capture failed before event '$Event': $detail"
            }
        }

        Start-Sleep -Milliseconds 100
    }
    throw "Timed out waiting for event '$Event' count $MinimumCount in $Path"
}

function Start-AcceptanceApp {
    param(
        [string]$Exe,
        [string]$Log,
        [string]$Result = '',
        [string[]]$Arguments = @(),
        [bool]$RequireHotkey = $false,
        [string]$AcceptancePipe = ''
    )

    $psi = [Diagnostics.ProcessStartInfo]::new()
    $psi.FileName = $Exe
    $psi.WorkingDirectory = Split-Path -Parent $Exe
    $psi.UseShellExecute = $false
    $psi.Environment['SCREEN_SNIP_PROMPT_ACCEPTANCE'] = '1'
    $psi.Environment['SCREEN_SNIP_PROMPT_ACCEPTANCE_LOG'] = $Log
    $psi.Environment['SCREEN_SNIP_PROMPT_HOTKEY'] = $AcceptanceHotkey
    if ($Result) { $psi.Environment['SCREEN_SNIP_PROMPT_ACCEPTANCE_RESULT'] = $Result }
    if ($RequireHotkey) { $psi.Environment['SCREEN_SNIP_PROMPT_REQUIRE_HOTKEY'] = '1' }
    if ($AcceptancePipe) { $psi.Environment['SCREEN_SNIP_PROMPT_ACCEPTANCE_PIPE'] = $AcceptancePipe }
    foreach ($argument in $Arguments) { $psi.ArgumentList.Add($argument) }

    $process = [Diagnostics.Process]::Start($psi)
    if (-not $process) { throw "Failed to start $Exe" }
    $Processes.Add($process)
    return $process
}

function Send-AcceptanceCommand {
    param(
        [string]$PipeName,
        [string]$Command,
        [int]$TimeoutMilliseconds = 10000
    )

    $pipe = [System.IO.Pipes.NamedPipeClientStream]::new(
        '.',
        $PipeName,
        [System.IO.Pipes.PipeDirection]::Out
    )

    try {
        $pipe.Connect($TimeoutMilliseconds)
        $bytes = [Text.Encoding]::UTF8.GetBytes("$Command`n")
        $pipe.Write($bytes, 0, $bytes.Length)
        $pipe.Flush()
    }
    finally {
        $pipe.Dispose()
    }
}
function Send-Key {
    param([UInt16]$Vk)

    if (-not [ScreenSnipNative]::SendKey($Vk)) {
        $errorCode = [Runtime.InteropServices.Marshal]::GetLastWin32Error()
        throw "SendInput failed for virtual key $Vk; Win32 error $errorCode"
    }
}

function Invoke-Drag {
    param([int]$X1, [int]$Y1, [int]$X2, [int]$Y2)
    [ScreenSnipNative]::SetCursorPos($X1, $Y1) | Out-Null
    Start-Sleep -Milliseconds 120
    [ScreenSnipNative]::mouse_event(0x0002, 0, 0, 0, [UIntPtr]::Zero)
    for ($step = 1; $step -le 12; $step++) {
        $x = [int][Math]::Round($X1 + (($X2 - $X1) * $step / 12.0))
        $y = [int][Math]::Round($Y1 + (($Y2 - $Y1) * $step / 12.0))
        [ScreenSnipNative]::SetCursorPos($x, $y) | Out-Null
        Start-Sleep -Milliseconds 25
    }
    [ScreenSnipNative]::mouse_event(0x0004, 0, 0, 0, [UIntPtr]::Zero)
}

try {
    $InputSize = [ScreenSnipNative]::InputSize()
    $ExpectedInputSize = if ([IntPtr]::Size -eq 8) { 40 } else { 28 }

    if ($InputSize -ne $ExpectedInputSize) {
        throw "Unexpected Win32 INPUT structure size: $InputSize (expected $ExpectedInputSize)"
    }

    if (-not (Test-Path -LiteralPath $Artifact -PathType Leaf)) {
        throw "Packaged portable artifact is missing: $Artifact"
    }

    $ArtifactSha = (Get-FileHash -Algorithm SHA256 -LiteralPath $Artifact).Hash.ToLowerInvariant()

    $ReservedHotkey = [ScreenSnipNative]::RegisterHotKey([IntPtr]::Zero, 49021, 0x0001 -bor 0x0002 -bor 0x0004, 0x7B)
    $ConflictRoot = Join-Path $TempRoot 'conflict'
    New-Item -ItemType Directory -Path $ConflictRoot -Force | Out-Null
    $ConflictExe = Join-Path $ConflictRoot 'Screen-Snip-Prompt.exe'
    Copy-Item -LiteralPath $Artifact -Destination $ConflictExe
    $ConflictLog = Join-Path $ConflictRoot 'events.jsonl'
    $ConflictProcess = Start-AcceptanceApp -Exe $ConflictExe -Log $ConflictLog -RequireHotkey $true
    $ConflictEvent = Wait-Event -Path $ConflictLog -Event 'global-shortcut'
    if ($ConflictEvent.registered -ne $false) {
        throw 'Expected packaged app hotkey registration to fail while F12 accelerator is reserved.'
    }
    if (-not $ConflictProcess.WaitForExit(15000)) {
        throw 'Hotkey-conflict process did not exit after required registration failure.'
    }
    Add-Observation 'hotkey-conflict' 'Reserved Ctrl+Alt+Shift+F12 through Win32; packaged Electron globalShortcut reported registered=false and exited.'

    if ($ReservedHotkey) {
        [ScreenSnipNative]::UnregisterHotKey([IntPtr]::Zero, 49021) | Out-Null
        $ReservedHotkey = $false
    }

    $RunRoot = Join-Path $TempRoot 'run'
    New-Item -ItemType Directory -Path $RunRoot -Force | Out-Null
    $RunExe = Join-Path $RunRoot 'Screen-Snip-Prompt.exe'
    Copy-Item -LiteralPath $Artifact -Destination $RunExe
    $RunLog = Join-Path $RunRoot 'events.jsonl'
    $RunResult = Join-Path $RunRoot 'capture-result.json'
    $RunPipe = 'nobodyworld-screen-snip-' + [guid]::NewGuid().ToString('N')

    $bounds = [System.Windows.Forms.Screen]::PrimaryScreen.Bounds
    $centerX = $bounds.X + [int]($bounds.Width / 2)
    $centerY = $bounds.Y + [int]($bounds.Height / 2)
    [ScreenSnipNative]::SetCursorPos($centerX, $centerY) | Out-Null

    $AppProcess = Start-AcceptanceApp -Exe $RunExe -Log $RunLog -Result $RunResult -AcceptancePipe $RunPipe
    $RendererProtocol = Wait-Event -Path $RunLog -Event 'renderer-protocol'
    if ([string]$RendererProtocol.url -cne 'screen-snip://renderer/') {
        throw "Unexpected renderer protocol URL: $($RendererProtocol.url)"
    }
    if ([int64]$RendererProtocol.bytes -le 0) {
        throw "Renderer protocol byte count is invalid: $($RendererProtocol.bytes)"
    }
    if ([string]$RendererProtocol.sha256 -notmatch '^[0-9a-f]{64}$') {
        throw "Renderer protocol SHA-256 is invalid: $($RendererProtocol.sha256)"
    }

    $Shortcut = Wait-Event -Path $RunLog -Event 'global-shortcut'
    if ($Shortcut.registered -ne $true) { throw 'Packaged app did not register the acceptance hotkey.' }
    $ControlReady = Wait-Event -Path $RunLog -Event 'acceptance-control'
    if ($ControlReady.ready -ne $true -or $ControlReady.pipeName -ne $RunPipe) {
        throw 'Packaged acceptance control pipe did not become ready.'
    }
    Add-Observation 'global-shortcut' 'Packaged app outside checkout registered Ctrl+Alt+Shift+F12 through Electron globalShortcut.'


    $ProbeLog = Join-Path $RunRoot 'probe.jsonl'
    $Probe = Start-AcceptanceApp -Exe $RunExe -Log $ProbeLog -Arguments @('--acceptance-probe')
    $SecondLaunch.started = $true
    $SecondInstance = Wait-Event -Path $RunLog -Event 'second-instance'
    if ($SecondInstance.blocked -ne $true) {
        throw 'Primary instance did not report a blocked second Electron launch.'
    }

    # The NSIS portable wrapper can outlive the Electron lock rejection.
    # Do not start renderer/capture work while the second extractor is active.
    if (-not $Probe.WaitForExit(30000)) {
        throw 'Second portable launcher has not exited. Refusing capture with concurrent extraction/cleanup.'
    }
    $SecondLaunch.launcherExited = $true
    $SecondLaunch.launcherExitCode = $Probe.ExitCode

    $ProbeLock = Wait-Event -Path $ProbeLog -Event 'single-instance' -TimeoutSeconds 5
    if ($ProbeLock.acquired -ne $false) {
        throw 'Second Electron instance did not explicitly reject its single-instance lock.'
    }
    $SecondLaunch.lockRejected = $true

    # Validate the actual first and second NSIS extraction locations.
    $PrimaryLock = Wait-Event -Path $RunLog -Event 'single-instance'
    if ($PrimaryLock.acquired -ne $true) {
        throw 'Primary portable instance did not report singleton ownership.'
    }
    $PrimaryResources = [string]$PrimaryLock.resourcesPath
    $SecondaryResources = [string]$ProbeLock.resourcesPath
    if ([string]::IsNullOrWhiteSpace($PrimaryResources) -or
        [string]::IsNullOrWhiteSpace($SecondaryResources)) {
        throw 'Primary or secondary portable resourcesPath is absent.'
    }
    $PrimaryFull = [IO.Path]::GetFullPath($PrimaryResources)
    $SecondaryFull = [IO.Path]::GetFullPath($SecondaryResources)
    if ([string]::Equals($PrimaryFull, $SecondaryFull, [StringComparison]::OrdinalIgnoreCase)) {
        throw 'Portable launchers used the same extracted resources directory. Per-launch isolation failed.'
    }
    $SecondLaunch.extractionIsolated = $true

    if ($AppProcess.HasExited) {
        throw 'Primary portable launcher exited during the second-instance check.'
    }
    $SecondLaunch.firstInstanceSurvived = $true

    Add-Observation 'single-instance' 'Secondary Electron singleton rejection, complete launcher exit, distinct NSIS extraction resource paths, and first-instance survival verified before capture.'

    Send-AcceptanceCommand -PipeName $RunPipe -Command 'trigger-capture'
    $TriggerCommand = Wait-Event -Path $RunLog -Event 'acceptance-command'
    if ($TriggerCommand.command -ne 'trigger-capture') {
        throw "Unexpected acceptance command: $($TriggerCommand.command)"
    }
    $TriggerEvent = Wait-Event -Path $RunLog -Event 'capture-trigger'
    if ($TriggerEvent.source -ne 'acceptance-control') {
        throw "Unexpected capture trigger source: $($TriggerEvent.source)"
    }

    $RendererLoad = Wait-Event -Path $RunLog -Event 'renderer-load' -FailOnCaptureError
    if ($RendererLoad.packaged -ne $true) {
        throw 'Packaged renderer-load event did not report packaged=true.'
    }
    if ([string]$RendererLoad.mode -cne 'embedded-protocol') {
        throw "Unexpected packaged renderer load mode: $($RendererLoad.mode)"
    }
    if ([string]$RendererLoad.url -cne 'screen-snip://renderer/') {
        throw "Unexpected packaged renderer URL: $($RendererLoad.url)"
    }
    if ([int64]$RendererLoad.bytes -le 0) {
        throw "Embedded renderer byte count is invalid: $($RendererLoad.bytes)"
    }
    if ([string]$RendererLoad.sha256 -notmatch '^[0-9a-f]{64}$') {
        throw "Embedded renderer SHA-256 is invalid: $($RendererLoad.sha256)"
    }
    if (
        [int64]$RendererLoad.bytes -ne [int64]$RendererProtocol.bytes -or
        [string]$RendererLoad.sha256 -cne [string]$RendererProtocol.sha256
    ) {
        throw 'Renderer protocol registration and renderer-load evidence do not describe the same embedded payload.'
    }
    if ($RendererLoad.PSObject.Properties.Name -contains 'path') {
        throw "Embedded renderer evidence unexpectedly exposed a filesystem path: $($RendererLoad.path)"
    }

    $Started = Wait-Event -Path $RunLog -Event 'capture-started' -FailOnCaptureError

    $dragWidth = [Math]::Max(160, [Math]::Min(320, [int]($bounds.Width / 4)))
    $dragHeight = [Math]::Max(100, [Math]::Min(220, [int]($bounds.Height / 5)))
    Invoke-Drag -X1 ($centerX - [int]($dragWidth / 2)) -Y1 ($centerY - [int]($dragHeight / 2)) -X2 ($centerX + [int]($dragWidth / 2)) -Y2 ($centerY + [int]($dragHeight / 2))

    $Selection = Wait-Event -Path $RunLog -Event 'selection-complete'
    Send-Key 0x31
    $Complete = Wait-Event -Path $RunLog -Event 'capture-complete'

    $resultTimer = [Diagnostics.Stopwatch]::StartNew()
    while (-not (Test-Path -LiteralPath $RunResult -PathType Leaf) -and $resultTimer.Elapsed.TotalSeconds -lt 10) {
        Start-Sleep -Milliseconds 100
    }
    if (-not (Test-Path -LiteralPath $RunResult -PathType Leaf)) {
        throw 'Capture acceptance result was not written.'
    }

    $CaptureResult = Get-Content -LiteralPath $RunResult -Raw | ConvertFrom-Json
    if ($CaptureResult.status -ne 'PASS') { throw 'Capture result did not report PASS.' }
    if (
        $CaptureResult.clipboard.pngMatches -ne $true -or
        $CaptureResult.clipboard.customContextMatches -ne $true
    ) {
        throw 'Clipboard readback did not match the written PNG/context.'
    }
    if ($CaptureResult.context.schemaVersion -ne 2 -or
        $CaptureResult.context.preset.stamp -cne "I DON'T LIKE THIS" -or
        $CaptureResult.context.origin.kind -cne 'screen-region' -or
        $CaptureResult.context.origin.applicationVerified -ne $false) {
        throw 'Quick feedback schema, first stamp or unverified screen origin did not match.'
    }
    if ($CaptureResult.context.image.metadataBorder.present -ne $true) {
        throw 'Preset 1 did not produce the required metadata border.'
    }
    if ($CaptureResult.context.image.processed.height -le $CaptureResult.context.image.crop.height) {
        throw 'Processed image did not extend beyond the authoritative crop.'
    }

    Add-Observation 'real-display-capture' "Packaged acceptance invoked the same triggerCapture entrypoint registered to globalShortcut; real display capture started for display $($Started.displayId) and drag produced a concrete crop."
    Add-Observation 'numeric-preset' 'Injected numeric key 1 selected the dislike feedback stamp through the real overlay.'
    Add-Observation 'clipboard-roundtrip' "Electron wrote PNG + custom JSON MIME (no explicit text/plain JSON) and verified both representations; PNG SHA-256 $($CaptureResult.clipboard.pngSHA256). Normal target paste behavior needs separate real-client evidence."
    Add-Observation 'metadata-border' 'Preset 1 appended a short feedback and truthful screen-origin footer; deterministic tests separately prove decoded source crop pixels remain byte-identical.'

    $null = Wait-Event -Path $RunLog -Event 'capture-window-closed' -MinimumCount 1

    [ScreenSnipNative]::SetCursorPos($centerX, $centerY) | Out-Null
    Send-AcceptanceCommand -PipeName $RunPipe -Command 'trigger-capture'
    $CancelCommand = Wait-Event -Path $RunLog -Event 'acceptance-command' -MinimumCount 2
    if ($CancelCommand.command -ne 'trigger-capture') {
        throw "Unexpected cancel acceptance command: $($CancelCommand.command)"
    }
    $CancelTriggerEvent = Wait-Event -Path $RunLog -Event 'capture-trigger' -MinimumCount 2
    if ($CancelTriggerEvent.source -ne 'acceptance-control') {
        throw "Unexpected cancel capture trigger source: $($CancelTriggerEvent.source)"
    }
    $null = Wait-Event -Path $RunLog -Event 'capture-started' -MinimumCount 2 -FailOnCaptureError
    Send-Key 0x1B
    $Cancelled = Wait-Event -Path $RunLog -Event 'capture-cancelled'
    if ($Cancelled.clipboardUnchanged -ne $true) {
        throw 'Escape cancellation changed the Windows clipboard.'
    }
    $null = Wait-Event -Path $RunLog -Event 'capture-window-closed' -MinimumCount 2
    Add-Observation 'cancel-no-output' 'Escape closed the real capture overlay, completed transient-window teardown, and acceptance fingerprinting confirmed clipboard contents were unchanged.'

    Send-AcceptanceCommand -PipeName $RunPipe -Command 'quit'
    $QuitCommand = Wait-Event -Path $RunLog -Event 'acceptance-command' -MinimumCount 3
    if ($QuitCommand.command -ne 'quit') {
        throw "Unexpected quit acceptance command: $($QuitCommand.command)"
    }
    $QuitEvent = Wait-Event -Path $RunLog -Event 'acceptance-quit'
    if ($QuitEvent.cleanup -ne 'PASS') {
        throw "Primary packaged app reported acceptance cleanup $($QuitEvent.cleanup)."
    }
    if (-not $AppProcess.WaitForExit(15000)) {
        throw 'Primary packaged process did not exit after the acceptance quit command.'
    }
    Add-Observation 'owned-cleanup' 'Primary packaged app explicitly unregistered global shortcuts, completed transient-window teardown, logged cleanup PASS, and exited.'

    $FreshRoot = Join-Path $TempRoot 'fresh'
    New-Item -ItemType Directory -Path $FreshRoot -Force | Out-Null
    $FreshExe = Join-Path $FreshRoot 'Screen-Snip-Prompt.exe'
    Copy-Item -LiteralPath $Artifact -Destination $FreshExe
    if ((Get-FileHash -Algorithm SHA256 -LiteralPath $FreshExe).Hash.ToLowerInvariant() -ne $ArtifactSha) {
        throw 'Fresh package copy digest changed.'
    }
    $FreshLog = Join-Path $FreshRoot 'events.jsonl'
    $FreshPipe = 'nobodyworld-screen-snip-' + [guid]::NewGuid().ToString('N')
    $FreshProcess = Start-AcceptanceApp -Exe $FreshExe -Log $FreshLog -AcceptancePipe $FreshPipe
    $FreshShortcut = Wait-Event -Path $FreshLog -Event 'global-shortcut'
    if ($FreshShortcut.registered -ne $true) { throw 'Fresh copied package did not relaunch/register its hotkey.' }
    $FreshControl = Wait-Event -Path $FreshLog -Event 'acceptance-control'
    if ($FreshControl.ready -ne $true -or $FreshControl.pipeName -ne $FreshPipe) {
        throw 'Fresh copied package acceptance control pipe did not become ready.'
    }
    Send-AcceptanceCommand -PipeName $FreshPipe -Command 'quit'
    $FreshQuitEvent = Wait-Event -Path $FreshLog -Event 'acceptance-quit'
    if ($FreshQuitEvent.cleanup -ne 'PASS') {
        throw "Fresh copied package reported acceptance cleanup $($FreshQuitEvent.cleanup)."
    }
    if (-not $FreshProcess.WaitForExit(15000)) { throw 'Fresh copied package did not exit cleanly.' }
    Add-Observation 'fresh-package-relaunch' "Exact portable artifact SHA-256 $ArtifactSha relaunched from a second fresh directory outside checkout and exited through the same owned cleanup path."

} catch {
    $Failure = "$($_.Exception.GetType().Name): $($_.Exception.Message)"
} finally {
    if ($ReservedHotkey) {
        [ScreenSnipNative]::UnregisterHotKey([IntPtr]::Zero, 49021) | Out-Null
    }

    foreach ($process in $Processes) {
        try {
            if (-not $process.HasExited) {
                $process.Kill($true)
                $process.WaitForExit(5000) | Out-Null
            }
        } catch {
            $Cleanup = 'FAIL'
            if (-not $Failure) { $Failure = "CleanupError: $($_.Exception.Message)" }
        }
    }

    $RunEvents = @()
    if ($RunLog -and (Test-Path -LiteralPath $RunLog -PathType Leaf)) {
        $RunEvents = @(Read-Events $RunLog)
    }
    if ($ProbeLog -and (Test-Path -LiteralPath $ProbeLog -PathType Leaf)) {
        $ProbeEvents = @(Read-Events $ProbeLog)
    }

    try {
        if (Test-Path -LiteralPath $TempRoot) {
            Remove-Item -LiteralPath $TempRoot -Recurse -Force
        }
    } catch {
        $Cleanup = 'FAIL'
        if (-not $Failure) { $Failure = "CleanupError: $($_.Exception.Message)" }
    }
}

foreach ($observation in $Observations) {
    $observation.cleanup = $Cleanup
}

$ArtifactReport = $null
if (Test-Path -LiteralPath $Artifact -PathType Leaf) {
    $ArtifactReport = [pscustomobject][ordered]@{
        path = 'release/Screen-Snip-Prompt-0.1.0-x64.exe'
        sha256 = (Get-FileHash -Algorithm SHA256 -LiteralPath $Artifact).Hash.ToLowerInvariant()
        bytes = [int64](Get-Item -LiteralPath $Artifact).Length
    }
}

$ObservationArray = @(
    $Observations |
        ForEach-Object { [pscustomobject]$_ }
)

$FinalStatus = if (-not $Failure -and $Cleanup -eq 'PASS') { 'PASS' } else { 'FAIL' }

$Report = [pscustomobject][ordered]@{
    schemaVersion = 1
    target = 'windows-native-packaged'
    status = $FinalStatus
    artifact = $ArtifactReport
    observations = $ObservationArray
    diagnostics = if ($RunEvents.Count -gt 0) {
        @(
            $RunEvents |
                Where-Object {
                    $_.event -in @(
                        'single-instance',
                        'global-shortcut',
                        'second-instance',
                        'acceptance-control',
                        'acceptance-command',
                        'acceptance-control-error',
                        'renderer-protocol',
                        'renderer-protocol-request',
                        'renderer-protocol-handler-error',
                        'renderer-protocol-probe',
                        'renderer-window-session',
                        'renderer-navigation-started',
                        'renderer-navigation-stopped',
                        'renderer-navigation-failed',
                        'renderer-provisional-failure',
                        'renderer-navigation-finished',
                        'renderer-navigation-resolved',
                        'renderer-navigation-rejected',
                        'renderer-preload-error',
                        'renderer-console-error',
                        'renderer-process-gone',
                        'capture-trigger',
                        'renderer-load',
                        'capture-started',
                        'capture-error',
                        'selection-complete',
                        'capture-complete',
                        'capture-cancelled',
                        'capture-window-closed',
                        'acceptance-quit'
                    )
                }
        )
    } else { @() }
    secondLaunch = [pscustomobject]$SecondLaunch
    secondLaunchDiagnostics = @(
        $ProbeEvents | Where-Object {
            $_.event -in @('single-instance', 'startup-error', 'acceptance-control-error')
        }
    )
    cleanup = $Cleanup
    failure = $Failure
}

$Json = $Report | ConvertTo-Json -Depth 12
$Json | Set-Content -LiteralPath $EvidencePath -Encoding utf8NoBOM
$Json

if ($Report.status -ne 'PASS') { exit 1 }
