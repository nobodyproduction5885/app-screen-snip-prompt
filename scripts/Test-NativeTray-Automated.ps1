# Product-owned Windows normal-mode tray acceptance.
# Unlike the existing acceptance-mode harness, this requires a genuine OS tray UI.
[CmdletBinding()]
param(
    [Parameter(Mandatory)][string]$CandidateRepo,
    [Parameter(Mandatory)][ValidatePattern('^[0-9a-f]{40}$')][string]$ExpectedProductHead,
    [Parameter(Mandatory)][ValidatePattern('^[0-9a-f]{64}$')][string]$ExpectedExeSha256,
    [Parameter(Mandatory)][ValidatePattern('^[0-9a-f]{40}$')][string]$ExpectedTestHead,
    [Parameter(Mandatory)][string]$EvidenceDirectory,
    [ValidateSet('Automated', 'OperatorAssisted')][string]$InteractionMode = 'Automated'
)
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
$PSNativeCommandUseErrorActionPreference = $false
. (Join-Path $PSScriptRoot 'TrayAcceptance.Identity.ps1')

if (-not $IsWindows -or -not [Environment]::UserInteractive) { throw 'WINDOWS_INTERACTIVE_DESKTOP_REQUIRED' }
$Git = @(Get-Command git.exe -All -CommandType Application -ErrorAction Stop)[0].Path
$TestRepo = Split-Path -Parent $PSScriptRoot
function Assert-ExactCheckout {
    param([string]$Path, [string]$Head)
    $actual = (& $Git -C $Path rev-parse HEAD).Trim()
    if ($LASTEXITCODE -ne 0 -or $actual -cne $Head) { throw 'EXACT_HEAD_MISMATCH' }
    $dirty = @(& $Git -C $Path status --porcelain=v1 --untracked-files=all)
    if ($LASTEXITCODE -ne 0 -or $dirty.Count -ne 0) { throw 'SOURCE_NOT_CLEAN' }
}
Assert-ExactCheckout -Path $CandidateRepo -Head $ExpectedProductHead
Assert-ExactCheckout -Path $TestRepo -Head $ExpectedTestHead
$Exe = Join-Path $CandidateRepo 'release\Screen-Snip-Prompt-0.1.0-x64.exe'
$Artifact = Get-Item -LiteralPath $Exe -ErrorAction Stop
if ($Artifact.Length -ne 100461115 -or
    (Get-FileHash -LiteralPath $Exe -Algorithm SHA256).Hash.ToLowerInvariant() -cne $ExpectedExeSha256) {
    throw 'EXACT_NEW_PORTABLE_SHA_OR_SIZE_MISMATCH'
}
if (-not (Test-Path -LiteralPath $EvidenceDirectory -PathType Container)) {
    throw 'EVIDENCE_RUN_DIRECTORY_MISSING'
}
if (@(Get-ChildItem -LiteralPath $EvidenceDirectory -Force -ErrorAction Stop).Count -ne 0) {
    throw 'EVIDENCE_DIRECTORY_NOT_NEW_AND_EMPTY'
}
$EvidenceRootItem = Get-Item -LiteralPath $EvidenceDirectory -Force
if ($EvidenceRootItem.Attributes -band [IO.FileAttributes]::ReparsePoint) {
    throw 'EVIDENCE_REPARSE_POINT'
}
$existing = @(Get-CimInstance Win32_Process -ErrorAction Stop | Where-Object {
    $_.Name -in @('Screen Snip Prompt.exe', 'Screen-Snip-Prompt-0.1.0-x64.exe')
})
if ($existing.Count -ne 0) {
    throw "SCREEN_SNIP_ALREADY_RUNNING=$($existing.Count); do not terminate other processes."
}
try {
    Add-Type -AssemblyName System.Windows.Forms -ErrorAction Stop
    Add-Type -AssemblyName UIAutomationTypes -ErrorAction Stop
    Add-Type -AssemblyName UIAutomationClient -ErrorAction Stop
} catch {
    throw 'UIAUTOMATION_ASSEMBLY_UNAVAILABLE: no UI action started.'
}
if (-not ('ScreenSnipTrayTestNative' -as [type])) {
    Add-Type @'
using System;
using System.Runtime.InteropServices;
public static class ScreenSnipTrayTestNative {
    [DllImport("user32.dll", SetLastError=true)]
    public static extern bool RegisterHotKey(IntPtr window, int id, uint modifiers, uint key);
    [DllImport("user32.dll", SetLastError=true)]
    public static extern bool UnregisterHotKey(IntPtr window, int id);
    [DllImport("user32.dll", SetLastError=true)]
    public static extern bool SetCursorPos(int x, int y);
    [DllImport("user32.dll", SetLastError=true)]
    public static extern void mouse_event(uint flags, uint x, uint y, uint data, UIntPtr info);
    [DllImport("user32.dll", SetLastError=true)]
    public static extern void keybd_event(byte key, byte scan, uint flags, UIntPtr info);
    [DllImport("user32.dll", SetLastError=true)]
    public static extern IntPtr GetForegroundWindow();
    [DllImport("user32.dll", SetLastError=true)]
    public static extern uint GetWindowThreadProcessId(IntPtr window, out uint pid);
    [DllImport("user32.dll")]
    public static extern uint GetClipboardSequenceNumber();
    [DllImport("user32.dll", CharSet=CharSet.Unicode)]
    public static extern IntPtr FindWindow(string className, string windowName);
    [DllImport("user32.dll", CharSet=CharSet.Unicode)]
    public static extern IntPtr FindWindowEx(IntPtr parent, IntPtr previous, string className, string windowName);
}
'@ -ErrorAction Stop
}
$Result = [ordered]@{
    schemaVersion = 1
    target = 'screen-snip-normal-mode-tray-windows'
    sourceHead = $ExpectedProductHead
    testHead = $ExpectedTestHead
    portableSha256 = $ExpectedExeSha256
    portableBytes = $Artifact.Length
    status = 'INCOMPLETE'
    interactionMode = $InteractionMode
    inputActor = $(if ($InteractionMode -ceq 'OperatorAssisted') { 'HUMAN_OPERATOR' } else { 'AUTOMATION' })
    automatedUiAcceptance = 'NOT_RUN'
    operatorSteps = @()
    scenarios = [ordered]@{}
    handsoff = 'NOT_ACKNOWLEDGED'
    normal = 'NOT_RUN'
    conflict = 'NOT_RUN'
    clipboardOnCancel = 'NOT_RUN'
    trayExit = 'NOT_RUN'
    processCleanup = 'NOT_RUN'
    nsisExtractionCleanup = [ordered]@{ available = 'NOT_RUN'; unavailable = 'NOT_RUN' }
    hotkeyRelease = 'NOT_RUN'
    # Retained metadata distinguishes an owned launcher from unknown same-name processes.
    launchIdentities = [ordered]@{ available = $null; unavailable = $null }
    postFailureInventory = $null
    errorCode = $null
}
$Receipt = Join-Path $EvidenceDirectory 'native-tray-result.json'
$active = $null
$reserved = $false
$overflowOpened = $false
$script:ObservedTargets = @{}
$script:MainIdentity = $null
$script:RunToken = $null

function Request-OperatorAction {
    param([string]$Action)
    if ($InteractionMode -cne 'OperatorAssisted') { throw 'OPERATOR_MODE_REQUIRED' }
    Assert-OurMainProcess -ProcessId $script:MainIdentity.pid
    $step = [ordered]@{ requestedUtc = [DateTime]::UtcNow.ToString('o'); action = $Action; actor = 'HUMAN_OPERATOR' }
    $script:Result.operatorSteps += $step
    # Print instructions without taking foreground or sending any desktop input.
    Write-Host "OPERATOR_ACTION=$Action"
}

function Assert-EventPrefix {
    param([byte[]]$Before, [string]$Path)
    $after = [IO.File]::ReadAllBytes($Path)
    if ($after.Length -lt $Before.Length) { throw 'EVENT_PREFIX_SHORTENED' }
    for ($i = 0; $i -lt $Before.Length; $i++) {
        if ($Before[$i] -ne $after[$i]) { throw 'EVENT_PREFIX_CHANGED' }
    }
}

function Wait-OperatorExit {
    param([string]$Log, [Diagnostics.Stopwatch]$SinceLastAbsent)
    $deadline = [Diagnostics.Stopwatch]::StartNew()
    while ($deadline.Elapsed.TotalSeconds -lt 180) {
        $events = @(Read-ProductEvents -Path $Log | Where-Object event -CEQ 'tray-exit')
        if ($events.Count -gt 0) {
            if ($events.Count -ne 1 -or $events[0].state -cne 'EXIT_REQUESTED') { throw 'TRAY_EXIT_EVENT_INVALID' }
            # Timer starts before the last observation without Exit, conservatively
            # including polling latency, but excluding unbounded human decision time.
            return $sinceLastAbsent
        }
        $sinceLastAbsent.Restart()
        Start-Sleep -Milliseconds 100
    }
    throw 'OPERATOR_EXIT_TIMEOUT'
}

# A new run's independent launch evidence must survive an unexpected host exit.
# Each phase is create-new-only, flushed, and scoped to the empty run directory.
function Save-TrayLaunchCheckpoint {
    param(
        [ValidateSet('available', 'unavailable')][string]$Scenario,
        [ValidateSet('handle', 'launcher-verified', 'main-verified')][string]$Stage
    )
    $identity = $script:Result['launchIdentities'][$Scenario]
    if ($null -eq $identity) { throw 'LAUNCH_CHECKPOINT_IDENTITY_MISSING' }
    $destination = Join-Path $EvidenceDirectory "launch-$Scenario-$Stage.json"
    $payload = [ordered]@{
        schemaVersion = 1
        sourceHead = $ExpectedProductHead
        testHead = $ExpectedTestHead
        portableSha256 = $ExpectedExeSha256
        recordedUtc = [DateTime]::UtcNow.ToString('o')
        scenario = $Scenario
        stage = $Stage
        identity = $identity
    }
    $bytes = [Text.UTF8Encoding]::new($false).GetBytes(
        ($payload | ConvertTo-Json -Depth 8))
    $stream = [IO.File]::Open($destination, [IO.FileMode]::CreateNew,
        [IO.FileAccess]::Write, [IO.FileShare]::None)
    try {
        $stream.Write($bytes, 0, $bytes.Length)
        $stream.Flush($true)
    } finally {
        $stream.Dispose()
    }
}

function Get-ProcessIdentity {
    param([int]$ProcessId)
    $item = Get-CimInstance Win32_Process -Filter "ProcessId=$ProcessId" -ErrorAction Stop
    if (-not $item -or -not $item.ExecutablePath -or -not $item.CommandLine) {
        throw 'PROCESS_IDENTITY_UNAVAILABLE'
    }
    [pscustomobject]@{
        pid = [int]$item.ProcessId
        parentPid = [int]$item.ParentProcessId
        createdUtc = ([datetime]$item.CreationDate).ToUniversalTime().ToString('o')
        exePath = [string]$item.ExecutablePath
        commandLine = [string]$item.CommandLine
    }
}
function Assert-OurMainProcess {
    param([int]$ProcessId)
    if (-not $script:MainIdentity -or $ProcessId -ne $script:MainIdentity.pid -or
        -not (Test-TrayProcessIdentity -Actual (Get-ProcessIdentity $ProcessId) `
            -Expected $script:MainIdentity -Token $script:RunToken)) {
        throw 'PRODUCT_PROCESS_IDENTITY_UNVERIFIED'
    }
}
function Read-ProductEvents {
    param([string]$Path)
    if (-not (Test-Path -LiteralPath $Path -PathType Leaf)) { return @() }
    @(
        foreach ($line in Get-Content -LiteralPath $Path -ErrorAction Stop) {
            if ([string]::IsNullOrWhiteSpace($line)) { continue }
            try { $line | ConvertFrom-Json -Depth 12 -ErrorAction Stop } catch {}
        }
    )
}
function Wait-ProductEvent {
    param([string]$Path, [string]$Name, [int]$Seconds = 35)
    $clock = [Diagnostics.Stopwatch]::StartNew()
    while ($clock.Elapsed.TotalSeconds -lt $Seconds) {
        $matches = @(Read-ProductEvents -Path $Path | Where-Object { $_.event -ceq $Name })
        if ($matches.Count -gt 0) { return $matches[-1] }
        Start-Sleep -Milliseconds 200
    }
    throw "PRODUCT_EVENT_TIMEOUT:$Name"
}
function Get-UiaScopeRoots {
    param([ValidateSet('Shell', 'ShellOverflow', 'ProductMenu')][string]$Scope)
    $roots = [Collections.Generic.List[System.Windows.Automation.AutomationElement]]::new()
    if ($Scope -in @('Shell', 'ShellOverflow')) {
        # Never enumerate the desktop root or browser/other application descendants.
        $classes = if ($Scope -ceq 'ShellOverflow') {
            @('NotifyIconOverflowWindow', 'TopLevelWindowForOverflowXamlIsland')
        } else {
            @('Shell_TrayWnd', 'Shell_SecondaryTrayWnd', 'NotifyIconOverflowWindow', 'TopLevelWindowForOverflowXamlIsland')
        }
        foreach ($className in $classes) {
          $previous = [IntPtr]::Zero
          for ($index = 0; $index -lt 16; $index += 1) {
            # PowerShell $null becomes an empty string for this C# argument.
            # Win32 class-only lookup requires an actual null title pointer.
            $window = [ScreenSnipTrayTestNative]::FindWindowEx([IntPtr]::Zero, $previous, $className, [NullString]::Value)
            if ($window -eq [IntPtr]::Zero) { break }
            $previous = $window
            [uint32]$ownerId = 0
            $null = [ScreenSnipTrayTestNative]::GetWindowThreadProcessId($window, [ref]$ownerId)
            $owner = Get-CimInstance Win32_Process -Filter "ProcessId=$ownerId" -ErrorAction Stop
            $allowedShellPaths = @(
                (Join-Path $env:WINDIR 'explorer.exe'),
                (Join-Path $env:WINDIR 'SystemApps\ShellExperienceHost_cw5n1h2txyewy\ShellExperienceHost.exe'))
            if (-not $owner -or $owner.ExecutablePath -notin $allowedShellPaths) {
                throw 'SHELL_TRAY_WINDOW_OWNER_UNVERIFIED'
            }
            $element = [System.Windows.Automation.AutomationElement]::FromHandle($window)
            if ($null -eq $element -or $element.Current.ProcessId -ne $ownerId -or
                $element.Current.ClassName -cne $className) { throw 'SHELL_ROOT_IDENTITY_MISMATCH' }
            $roots.Add($element)
            if ($Scope -cne 'ShellOverflow') { break }
            if ($index -eq 15) { throw 'SHELL_OVERFLOW_ENUMERATION_LIMIT' }
          }
        }
        if ($roots.Count -eq 0 -and $Scope -ceq 'Shell') { throw 'SHELL_TRAY_WINDOW_UNAVAILABLE' }
    } else {
        # Native Windows popup menu (#32768) must belong to the just-launched app.
        # Do not inspect other popup menus or tab/browser content.
        $previous = [IntPtr]::Zero
        for ($index = 0; $index -lt 64; $index += 1) {
            $window = [ScreenSnipTrayTestNative]::FindWindowEx(
                [IntPtr]::Zero, $previous, '#32768', [NullString]::Value)
            if ($window -eq [IntPtr]::Zero) { break }
            $previous = $window
            [uint32]$ownerId = 0
            $null = [ScreenSnipTrayTestNative]::GetWindowThreadProcessId($window, [ref]$ownerId)
            if ($script:MainIdentity -and $ownerId -eq $script:MainIdentity.pid) {
                Assert-OurMainProcess -ProcessId $ownerId
                $element = [System.Windows.Automation.AutomationElement]::FromHandle($window)
                if ($null -eq $element -or $element.Current.ProcessId -ne $ownerId) {
                    throw 'PRODUCT_MENU_UIA_OWNER_MISMATCH'
                }
                $roots.Add($element)
            }
        }
        if ($roots.Count -gt 1) { throw 'AMBIGUOUS_OWNED_PRODUCT_MENU_WINDOW' }
    }
    return $roots.ToArray()
}
function Find-VisibleUia {
    param(
        [string[]]$Name,
        [System.Windows.Automation.ControlType]$ExpectedControlType = $null,
        [ValidateSet('Shell', 'ProductMenu')][string]$Scope = 'Shell',
        [int]$Seconds = 8,
        [switch]$Optional
    )
    $clock = [Diagnostics.Stopwatch]::StartNew()
    do {
        $conditions = @(foreach ($exactName in $Name) {
            [System.Windows.Automation.PropertyCondition]::new(
                [System.Windows.Automation.AutomationElement]::NameProperty, $exactName)
        })
        $filter = if ($conditions.Count -eq 1) { $conditions[0] } else {
            [System.Windows.Automation.OrCondition]::new([System.Windows.Automation.Condition[]]$conditions)
        }
        $visible = @(
            foreach ($root in @(Get-UiaScopeRoots -Scope $Scope)) {
                $all = $root.FindAll([System.Windows.Automation.TreeScope]::Descendants, $filter)
                foreach ($element in $all) {
                    try {
                        if ($element.Current.Name -cin $Name -and
                            $element.Current.ProcessId -eq $root.Current.ProcessId -and
                            -not $element.Current.IsOffscreen -and
                            ($null -eq $ExpectedControlType -or
                             $element.Current.ControlType.Equals($ExpectedControlType))) {
                            $element
                        }
                    } catch {
                        # OS UI Automation elements can become stale while a native menu moves.
                    }
                }
            }
        )
        if ($visible.Count -gt 1) { throw 'AMBIGUOUS_UIA_TARGET: never click a non-unique element.' }
        if ($visible.Count -eq 1) {
            $selected = $visible[0]
            $key = $selected.GetRuntimeId() -join ','
            $script:ObservedTargets[$key] = @{
                Scope = $Scope
                Snapshot = Get-UiaTargetSnapshot -Element $selected -Scope $Scope
            }
            return $selected
        }
        Start-Sleep -Milliseconds 250
    } while ($clock.Elapsed.TotalSeconds -lt $Seconds)
    if ($Optional) { return $null }
    throw 'UIA_TARGET_UNAVAILABLE_IN_VERIFIED_SCOPE'
}
function Get-UiaTargetSnapshot {
    param([System.Windows.Automation.AutomationElement]$Element, [string]$Scope)
    $current = $Element.Current
    $runtimeId = $Element.GetRuntimeId() -join ','
    $matches = @(
        foreach ($root in @(Get-UiaScopeRoots -Scope $Scope)) {
            if ($current.ProcessId -ne $root.Current.ProcessId) { continue }
            $filter = [System.Windows.Automation.PropertyCondition]::new(
                [System.Windows.Automation.AutomationElement]::NameProperty, $current.Name)
            foreach ($candidate in $root.FindAll([System.Windows.Automation.TreeScope]::Descendants, $filter)) {
                if (($candidate.GetRuntimeId() -join ',') -ceq $runtimeId) { $root }
            }
        }
    )
    if ($matches.Count -ne 1 -or $current.IsOffscreen) { throw 'UIA_TARGET_SCOPE_CHANGED' }
    $root = $matches[0]
    $owner = Get-ProcessIdentity -ProcessId $current.ProcessId
    $b = $current.BoundingRectangle
    [ordered]@{
        name = $current.Name; controlType = $current.ControlType.ProgrammaticName
        automationId = $current.AutomationId; className = $current.ClassName
        isOffscreen = $current.IsOffscreen
        rootClass = $root.Current.ClassName; rootHwnd = $root.Current.NativeWindowHandle
        rootPid = $root.Current.ProcessId; elementPid = $current.ProcessId
        ownerCreatedUtc = $owner.createdUtc; ownerExePath = $owner.exePath
        runtimeId = @($Element.GetRuntimeId())
        bounds = [ordered]@{ x = $b.X; y = $b.Y; width = $b.Width; height = $b.Height }
    }
}
function Assert-ObservedUiaTarget {
    param([System.Windows.Automation.AutomationElement]$Element)
    $key = $Element.GetRuntimeId() -join ','
    if (-not $script:ObservedTargets.ContainsKey($key)) { throw 'UIA_TARGET_NOT_OBSERVED' }
    $prior = $script:ObservedTargets[$key]
    $current = Get-UiaTargetSnapshot -Element $Element -Scope $prior.Scope
    if (($current | ConvertTo-Json -Compress -Depth 5) -cne
        ($prior.Snapshot | ConvertTo-Json -Compress -Depth 5)) {
        throw 'UIA_TARGET_IDENTITY_CHANGED'
    }
    if ($current.name -ceq 'Show Hidden Icons') {
        $candidate = [pscustomobject]@{}
        foreach ($entry in $current.GetEnumerator()) { $candidate | Add-Member $entry.Key $entry.Value }
        $candidate.controlType = 'Button'
        $previous = [pscustomobject]@{}
        foreach ($entry in $prior.Snapshot.GetEnumerator()) { $previous | Add-Member $entry.Key $entry.Value }
        $previous.controlType = 'Button'
        if (-not (Test-TrayShellExpander -Candidate $candidate -Previous $previous `
            -ExpectedName 'Show Hidden Icons' -ExpectedShellPath (Join-Path $env:WINDIR 'explorer.exe'))) {
            throw 'TRAY_EXPANDER_IDENTITY_CHANGED'
        }
    }
}
function Invoke-VerifiedUiaPointer {
    param(
        [System.Windows.Automation.AutomationElement]$Element,
        [switch]$Right
    )
    Assert-ObservedUiaTarget -Element $Element
    $bounds = $Element.Current.BoundingRectangle
    if ($bounds.IsEmpty -or $bounds.Width -lt 8 -or $bounds.Height -lt 8) {
        throw 'UIA_TARGET_BOUNDS_INVALID'
    }
    $x = [int][Math]::Floor($bounds.X + $bounds.Width / 2)
    $y = [int][Math]::Floor($bounds.Y + $bounds.Height / 2)
    $desktop = [System.Windows.Forms.SystemInformation]::VirtualScreen
    if (-not $desktop.Contains($x, $y)) { throw 'UIA_TARGET_OUTSIDE_DESKTOP' }
    if (-not [ScreenSnipTrayTestNative]::SetCursorPos($x, $y)) {
        throw 'CURSOR_POSITION_REFUSED'
    }
    Start-Sleep -Milliseconds 110
    Assert-ObservedUiaTarget -Element $Element
    # Geometry may remain unchanged while another window occludes the target.
    # Read only the hit element's identity; never click through an unknown surface.
    $hit = [System.Windows.Automation.AutomationElement]::FromPoint([System.Windows.Point]::new($x, $y))
    if ($null -eq $hit -or -not (Test-TrayPointerHitIdentity `
        -TargetRuntimeId $Element.GetRuntimeId() -TargetProcessId $Element.Current.ProcessId `
        -HitRuntimeId $hit.GetRuntimeId() -HitProcessId $hit.Current.ProcessId)) {
        throw 'UIA_POINTER_TARGET_OCCLUDED_OR_CHANGED'
    }
    if ($Right) {
        [ScreenSnipTrayTestNative]::mouse_event(0x0008, 0, 0, 0, [UIntPtr]::Zero)
        [ScreenSnipTrayTestNative]::mouse_event(0x0010, 0, 0, 0, [UIntPtr]::Zero)
    } else {
        [ScreenSnipTrayTestNative]::mouse_event(0x0002, 0, 0, 0, [UIntPtr]::Zero)
        [ScreenSnipTrayTestNative]::mouse_event(0x0004, 0, 0, 0, [UIntPtr]::Zero)
    }
}
function Assert-TrayButtonBounds {
    param([System.Windows.Automation.AutomationElement]$Element)
    $bounds = $Element.Current.BoundingRectangle
    if ($bounds.IsEmpty -or $bounds.Width -lt 8 -or $bounds.Height -lt 8 -or
        $bounds.Width -gt 88 -or $bounds.Height -gt 88) {
        throw 'TRAY_ICON_NOT_A_BOUNDED_BUTTON'
    }
    return $Element
}
function Invoke-VerifiedTrayExpander {
    param([System.Windows.Automation.AutomationElement]$Element)
    Assert-ObservedUiaTarget -Element $Element
    $key = $Element.GetRuntimeId() -join ','
    $previous = [pscustomobject]$script:ObservedTargets[$key].Snapshot
    # Re-find uniqueness without replacing the retained identity used by the guard.
    $fresh = Find-VisibleUia -Name 'Show Hidden Icons' -ExpectedControlType ([System.Windows.Automation.ControlType]::Button) -Seconds 0
    $current = [pscustomobject](Get-UiaTargetSnapshot -Element $fresh -Scope Shell)
    $previous.controlType = $previous.controlType -creplace '^ControlType\.', ''
    $current.controlType = $current.controlType -creplace '^ControlType\.', ''
    $patterns = @($fresh.GetSupportedPatterns() | ForEach-Object ProgrammaticName)
    if (-not (Test-TrayExpanderInvoke -Candidate $current -Previous $previous -SupportedPatterns $patterns `
        -ExpectedShellPath (Join-Path $env:WINDIR 'explorer.exe') -CandidateCount 1)) {
        throw 'TRAY_EXPANDER_INVOKE_IDENTITY_UNVERIFIED'
    }
    $before = @(Get-UiaScopeRoots -Scope ShellOverflow | Where-Object { -not $_.Current.IsOffscreen })
    if ($before.Count -ne 0) { throw 'TRAY_OVERFLOW_ALREADY_VISIBLE_OR_AMBIGUOUS' }
    $pattern = $null
    if (-not $fresh.TryGetCurrentPattern([System.Windows.Automation.InvokePattern]::Pattern, [ref]$pattern)) {
        throw 'TRAY_EXPANDER_INVOKE_UNAVAILABLE'
    }
    Assert-ObservedUiaTarget -Element $fresh
    ([System.Windows.Automation.InvokePattern]$pattern).Invoke()
    $watch = [Diagnostics.Stopwatch]::StartNew()
    do {
        $overflow = @(Get-UiaScopeRoots -Scope ShellOverflow | Where-Object { -not $_.Current.IsOffscreen })
        if ($overflow.Count -gt 1) { throw 'AMBIGUOUS_SHELL_OVERFLOW' }
        if ($overflow.Count -eq 1) {
            $owner = Get-ProcessIdentity -ProcessId $overflow[0].Current.ProcessId
            $root = [pscustomobject]@{
                rootClass = $overflow[0].Current.ClassName; rootHwnd = $overflow[0].Current.NativeWindowHandle
                rootPid = $overflow[0].Current.ProcessId; isOffscreen = $overflow[0].Current.IsOffscreen
                ownerCreatedUtc = $owner.createdUtc; ownerExePath = $owner.exePath
            }
            if (-not (Test-TrayOverflowPostcondition -Roots @($root) -ExpectedShell $current)) {
                throw 'SHELL_OVERFLOW_OWNER_CHANGED'
            }
            return
        }
        Start-Sleep -Milliseconds 200
    } while ($watch.Elapsed.TotalSeconds -lt 8)
    throw 'TRAY_OVERFLOW_NOT_EXPOSED_AFTER_INVOKE'
}
function Find-ExactTrayIcon {
    param([string]$Tooltip)
    # One aggregate query across the exact observed names, with no normalization.
    $iconNames = @(Get-TrayIconAccessibleNames -Tooltip $Tooltip)
    if ($iconNames.Count -eq 0) { throw 'TRAY_TOOLTIP_NOT_QUALIFIED' }
    $buttonType = [System.Windows.Automation.ControlType]::Button
    if ($InteractionMode -ceq 'OperatorAssisted') {
        Request-OperatorAction 'Reveal the Screen Snip Prompt notification icon in the overflow panel; leave it visible.'
        $icon = Find-VisibleUia -Name $iconNames -ExpectedControlType $buttonType -Seconds 180
        $null = Assert-TrayButtonBounds -Element $icon
        $script:Result.scenarios[$script:CurrentScenario].notificationIcon = 'PASS'
        return $icon
    }
    $icon = Find-VisibleUia -Name $iconNames -ExpectedControlType $buttonType -Seconds 4 -Optional
    if ($icon) { return Assert-TrayButtonBounds -Element $icon }
    # Measured on the owner host, 2026-10-28: exact case is Show Hidden Icons.
    # Retain the old Show hidden icons counterexample in the negative tests.
    $expand = Find-VisibleUia -Name 'Show Hidden Icons' -ExpectedControlType $buttonType -Seconds 2 -Optional
    if ($null -eq $expand) {
        throw 'TRAY_EXPANDER_EXACT_NAME_NOT_CONFIRMED'
    }
    $null = Assert-TrayButtonBounds -Element $expand
    # On this shell the exact button exposes Invoke, but FromPoint returns its
    # taskbar ancestor. Never weaken the product-icon pointer hit-test for that.
    Invoke-VerifiedTrayExpander -Element $expand
    $script:overflowOpened = $true
    $icon = Find-VisibleUia -Name $iconNames -ExpectedControlType $buttonType -Seconds 8
    return Assert-TrayButtonBounds -Element $icon
}
function Open-ExactProductTrayMenu {
    param([string]$Tooltip, [string]$Status)
    $icon = Find-ExactTrayIcon -Tooltip $Tooltip
    if ($InteractionMode -ceq 'OperatorAssisted') {
        Request-OperatorAction "Right-click the visually identified Screen Snip Prompt icon. Confirm the visible labels: Capture region now; $Status; Exit Screen Snip Prompt."
        $confirmation = Read-Host 'After the human reports all three labels, enter MENU-CONFIRMED (anything else stops)'
        if ($confirmation -cne 'MENU-CONFIRMED') { throw 'OPERATOR_MENU_NOT_CONFIRMED' }
        Assert-OurMainProcess -ProcessId $script:MainIdentity.pid
        $script:Result.scenarios[$script:CurrentScenario].shortcutMenu = 'OPERATOR_CONFIRMED'
        $script:Result.scenarios[$script:CurrentScenario]['menuEvidence'] = [ordered]@{
            actor = 'HUMAN_OPERATOR'; confirmedUtc = [DateTime]::UtcNow.ToString('o')
            labels = @('Capture region now', $Status, 'Exit Screen Snip Prompt')
            automatedMenuVerification = 'NOT_RUN'
        }
        # No manufactured UIA element and no input fallback: only the human acts.
        return [pscustomobject]@{ Capture = $null; Exit = $null }
    } else {
        Invoke-VerifiedUiaPointer -Element $icon -Right
    }
    $capture = Find-VisibleUia -Name 'Capture region now' -Scope ProductMenu -ExpectedControlType ([System.Windows.Automation.ControlType]::MenuItem)
    $exit = Find-VisibleUia -Name 'Exit Screen Snip Prompt' -Scope ProductMenu -ExpectedControlType ([System.Windows.Automation.ControlType]::MenuItem)
    $status = Find-VisibleUia -Name $Status -Scope ProductMenu -Seconds 4
    if ($null -eq $capture -or $null -eq $exit -or $null -eq $status) {
        throw 'INCOMPLETE_PRODUCT_TRAY_MENU'
    }
    $script:Result.scenarios[$script:CurrentScenario].notificationIcon = 'PASS'
    $script:Result.scenarios[$script:CurrentScenario].shortcutMenu = 'PASS'
    return [pscustomobject]@{ Capture = $capture; Exit = $exit }
}
function Invoke-ExactMenuItem {
    param([System.Windows.Automation.AutomationElement]$Element)
    Assert-ObservedUiaTarget -Element $Element
    $pattern = $null
    if ($Element.TryGetCurrentPattern([System.Windows.Automation.InvokePattern]::Pattern, [ref]$pattern)) {
        ([System.Windows.Automation.InvokePattern]$pattern).Invoke()
    } else {
        Invoke-VerifiedUiaPointer -Element $Element
    }
}
function Assert-OurForegroundOverlay {
    $window = [ScreenSnipTrayTestNative]::GetForegroundWindow()
    if ($window -eq [IntPtr]::Zero) { throw 'NO_FOREGROUND_CAPTURE_WINDOW' }
    [uint32]$foregroundProcessId = 0
    $null = [ScreenSnipTrayTestNative]::GetWindowThreadProcessId($window, [ref]$foregroundProcessId)
    Assert-OurMainProcess -ProcessId $foregroundProcessId
}
function Assert-OwnedProductGone {
    param([System.Diagnostics.Process]$Launcher)
    if (-not $Launcher.WaitForExit(20000)) {
        throw 'OWNED_LAUNCHER_DID_NOT_EXIT_AFTER_TRAY_EXIT'
    }
    if ($Launcher.ExitCode -ne 0) { throw 'OWNED_LAUNCHER_NONZERO_EXIT' }
    $watch = [Diagnostics.Stopwatch]::StartNew()
    do {
        $remaining = @(Get-CimInstance Win32_Process -ErrorAction Stop | Where-Object {
            $_.Name -in @('Screen Snip Prompt.exe', 'Screen-Snip-Prompt-0.1.0-x64.exe')
        })
        if ($remaining.Count -eq 0) { return }
        Start-Sleep -Milliseconds 250
    } while ($watch.Elapsed.TotalMilliseconds -lt 8000)
    throw 'PRODUCT_PROCESS_FAMILY_REMAINS: ownership unknown; do not terminate by name.'
}
function Start-NormalModeProduct {
    param([string]$Log)
    $psi = [Diagnostics.ProcessStartInfo]::new()
    $psi.FileName = $Exe
    $psi.WorkingDirectory = Split-Path -Parent $Exe
    $psi.UseShellExecute = $false
    $psi.ArgumentList.Add($script:RunToken)
    $null = $psi.Environment.Remove('SCREEN_SNIP_PROMPT_ACCEPTANCE')
    $null = $psi.Environment.Remove('SCREEN_SNIP_PROMPT_REQUIRE_HOTKEY')
    $null = $psi.Environment.Remove('SCREEN_SNIP_PROMPT_ACCEPTANCE_RESULT')
    $null = $psi.Environment.Remove('SCREEN_SNIP_PROMPT_ACCEPTANCE_PIPE')
    $psi.Environment['SCREEN_SNIP_PROMPT_ACCEPTANCE_LOG'] = $Log
    $psi.Environment['SCREEN_SNIP_PROMPT_HOTKEY'] = 'Ctrl+Alt+Shift+F12'
    $started = [Diagnostics.Process]::Start($psi)
    if ($null -eq $started) { throw 'PORTABLE_PROCESS_START_REFUSED' }
    return $started
}
function Invoke-TrayScenario {
    param([string]$Scenario, [bool]$ExpectedRegistered)
    $script:CurrentScenario = $Scenario
    $script:Result.scenarios[$Scenario] = [ordered]@{
        notificationIcon = 'NOT_RUN'; shortcutMenu = 'NOT_RUN'; capture = 'NOT_RUN'
        escapeClipboard = 'NOT_RUN'; trayExit = 'NOT_RUN'; processShutdown = 'NOT_RUN'
        prefixPreserved = 'NOT_RUN'
    }
    $log = Join-Path $EvidenceDirectory "$Scenario-events.jsonl"
    $since = [DateTime]::UtcNow
    $script:RunToken = '--screen-snip-test-run=' + [guid]::NewGuid().ToString('N')
    $script:MainIdentity = $null
    $script:active = Start-NormalModeProduct -Log $log
    # Persist handle provenance even if the following CIM observation fails.
    $script:Result['launchIdentities'][$Scenario] = [ordered]@{
        evidenceKind = 'LAUNCH_HANDLE_ONLY'
        runToken = $script:RunToken
        launcherPid = $script:active.Id
        createdUtc = $script:active.StartTime.ToUniversalTime().ToString('o')
        exePath = $Exe
        ownership = 'CIM_NOT_YET_VERIFIED'
    }
    Save-TrayLaunchCheckpoint -Scenario $Scenario -Stage 'handle'
    $launcherIdentity = Get-ProcessIdentity -ProcessId $script:active.Id
    $guardArguments = @{
        Observed = $launcherIdentity
        ExpectedPid = $script:active.Id
        ExpectedExePath = $Exe
        EarliestUtc = $since
        RunToken = $script:RunToken
    }
    $launcherGuard = Get-TrayLauncherGuard @guardArguments
    # Record the independent predicate outcomes before any failure, without
    # disclosing a raw command line, run token, or unrelated process details.
    $guardReceipt = Join-Path $EvidenceDirectory "$Scenario-launcher-guard.json"
    $guardPayload = [ordered]@{
        schemaVersion = 1
        sourceHead = $ExpectedProductHead
        testHead = $ExpectedTestHead
        scenario = $Scenario
        recordedUtc = [DateTime]::UtcNow.ToString('o')
        result = $launcherGuard
    }
    $guardBytes = [Text.UTF8Encoding]::new($false).GetBytes(
        ($guardPayload | ConvertTo-Json -Depth 5))
    $guardStream = [IO.File]::Open($guardReceipt, [IO.FileMode]::CreateNew,
        [IO.FileAccess]::Write, [IO.FileShare]::None)
    try {
        $guardStream.Write($guardBytes, 0, $guardBytes.Length)
        $guardStream.Flush($true)
    } finally {
        $guardStream.Dispose()
    }
    if ($launcherGuard.status -cne 'PASS') {
        throw 'LAUNCHER_IDENTITY_NOT_CONFIRMED'
    }
    $script:Result['launchIdentities'][$Scenario] = [ordered]@{
        evidenceKind = 'LAUNCH_HANDLE_AND_CIM'
        runToken = $script:RunToken
        processes = @($launcherIdentity)
        ownership = 'LAUNCHER_VERIFIED_MAIN_NOT_YET_VERIFIED'
    }
    Save-TrayLaunchCheckpoint -Scenario $Scenario -Stage 'launcher-verified'
    $instance = Wait-ProductEvent -Path $log -Name 'single-instance'
    if ($instance.acquired -ne $true) { throw 'NEW_RUN_SINGLE_INSTANCE_NOT_ACQUIRED' }
    $resourcesPath = [IO.Path]::GetFullPath([string]$instance.resourcesPath)
    $extractedExe = Join-Path (Split-Path -Parent $resourcesPath) 'Screen Snip Prompt.exe'
    $mainCandidates = @(Get-CimInstance Win32_Process -Filter "ParentProcessId=$($script:active.Id)" |
        Where-Object { $_.ExecutablePath -ieq $extractedExe })
    if ($mainCandidates.Count -ne 1) { throw 'EXTRACTED_MAIN_NOT_UNIQUE' }
    $script:MainIdentity = Get-ProcessIdentity -ProcessId $mainCandidates[0].ProcessId
    if ((ConvertTo-TrayUtcTicks $script:MainIdentity.createdUtc) -lt
            (ConvertTo-TrayUtcTicks $launcherIdentity.createdUtc) -or
        -not (Test-TrayRunToken -CommandLine $script:MainIdentity.commandLine -Token $script:RunToken)) {
        throw 'EXTRACTED_MAIN_RUN_TOKEN_NOT_CONFIRMED'
    }
    Assert-OurMainProcess -ProcessId $script:MainIdentity.pid
    $script:Result['launchIdentities'][$Scenario].processes = @($launcherIdentity, $script:MainIdentity)
    $script:Result['launchIdentities'][$Scenario].ownership = 'LAUNCHER_AND_MAIN_VERIFIED'
    Save-TrayLaunchCheckpoint -Scenario $Scenario -Stage 'main-verified'
    $extractionRoot = Split-Path -Parent (Split-Path -Parent $resourcesPath)
    $tempRoot = [IO.Path]::GetFullPath([IO.Path]::GetTempPath()).TrimEnd('\') + '\'
    if (-not $extractionRoot.StartsWith($tempRoot, [StringComparison]::OrdinalIgnoreCase) -or
        (Split-Path -Parent $extractionRoot).TrimEnd('\') -ine $tempRoot.TrimEnd('\') -or
        (Split-Path -Leaf $extractionRoot) -notmatch '^ns[^\\]+\.tmp$' -or
        (Split-Path -Leaf $resourcesPath) -cne 'resources' -or
        (Split-Path -Leaf (Split-Path -Parent $resourcesPath)) -cne 'app' -or
        -not (Test-Path -LiteralPath $extractionRoot -PathType Container)) {
        throw 'NSIS_EXTRACTION_IDENTITY_UNVERIFIED'
    }
    $shortcut = Wait-ProductEvent -Path $log -Name 'global-shortcut'
    $ready = Wait-ProductEvent -Path $log -Name 'tray-ready'
    if ($shortcut.registered -ne $ExpectedRegistered -or
        $ready.shortcutRegistered -ne $ExpectedRegistered -or
        $shortcut.accelerator -cne 'Ctrl+Alt+Shift+F12') {
        throw 'SHORTCUT_OR_TRAY_STATUS_INCORRECT'
    }
    $tooltip = if ($ExpectedRegistered) {
        'Screen Snip Prompt — Ctrl+Alt+Shift+F12'
    } else {
        'Screen Snip Prompt — shortcut unavailable'
    }
    $label = if ($ExpectedRegistered) {
        'Shortcut available: Ctrl+Alt+Shift+F12'
    } else {
        'Shortcut unavailable: Ctrl+Alt+Shift+F12'
    }
    $menu = Open-ExactProductTrayMenu -Tooltip $tooltip -Status $label
    [uint32]$before = [ScreenSnipTrayTestNative]::GetClipboardSequenceNumber()
    if ($before -eq 0) { throw 'CLIPBOARD_SEQUENCE_NOT_AVAILABLE' }
    if ($InteractionMode -ceq 'OperatorAssisted') {
        Request-OperatorAction 'Reopen the visually identified Screen Snip Prompt menu if needed and select Capture region now; wait for the Escape instruction.'
    } else { Invoke-ExactMenuItem -Element $menu.Capture }
    $null = Wait-ProductEvent -Path $log -Name 'capture-started' -Seconds 180
    $trigger = Wait-ProductEvent -Path $log -Name 'capture-trigger'
    if ($trigger.source -cne 'tray') { throw 'CAPTURE_NOT_TRIGGERED_BY_TRAY' }
    Assert-OurForegroundOverlay
    $script:Result.scenarios[$Scenario].capture = 'PASS'
    if ($InteractionMode -ceq 'OperatorAssisted') {
        Request-OperatorAction 'Press Escape in the visible Screen Snip Prompt capture overlay. Do not copy anything during this check.'
    } else {
        [ScreenSnipTrayTestNative]::keybd_event(0x1B, 0, 0, [UIntPtr]::Zero)
        [ScreenSnipTrayTestNative]::keybd_event(0x1B, 0, 0x0002, [UIntPtr]::Zero)
    }
    $null = Wait-ProductEvent -Path $log -Name 'capture-cancelled' -Seconds 180
    [uint32]$after = [ScreenSnipTrayTestNative]::GetClipboardSequenceNumber()
    # Normal-mode logs omit acceptance-only clipboard fingerprint fields.
    # Windows' independent clipboard sequence is authoritative for this test.
    if ($after -ne $before) {
        throw 'ESCAPE_CHANGED_CLIPBOARD_SEQUENCE'
    }
    $script:Result['clipboardOnCancel'] = 'PASS'
    $script:Result.scenarios[$Scenario].escapeClipboard = 'PASS'
    $script:Result.scenarios[$Scenario]['clipboardSequenceBefore'] = $before
    $script:Result.scenarios[$Scenario]['clipboardSequenceAfter'] = $after
    $menu = Open-ExactProductTrayMenu -Tooltip $tooltip -Status $label
    $observedPresentBeforeExit = Test-Path -LiteralPath $extractionRoot -PathType Container
    if (-not $observedPresentBeforeExit) { throw 'NSIS_EXTRACTION_DISAPPEARED_BEFORE_EXIT' }
    $prefix = [IO.File]::ReadAllBytes($log)
    $prefixPath = Join-Path $EvidenceDirectory "$Scenario-before-exit.jsonl"
    $prefixStream = [IO.File]::Open($prefixPath, [IO.FileMode]::CreateNew)
    try { $prefixStream.Write($prefix, 0, $prefix.Length); $prefixStream.Flush($true) } finally { $prefixStream.Dispose() }
    if (@(Read-ProductEvents -Path $log | Where-Object event -CEQ 'tray-exit').Count -ne 0) { throw 'EXIT_EVENT_BEFORE_REQUEST' }
    if ($InteractionMode -ceq 'OperatorAssisted') {
        $armedWatch = [Diagnostics.Stopwatch]::StartNew()
        Request-OperatorAction 'Reopen the visually identified Screen Snip Prompt menu if needed and select Exit Screen Snip Prompt now.'
        $diskWatch = Wait-OperatorExit -Log $log -SinceLastAbsent $armedWatch
    } else {
        $diskWatch = [Diagnostics.Stopwatch]::StartNew()
        Invoke-ExactMenuItem -Element $menu.Exit
        $exitEvent = Wait-ProductEvent -Path $log -Name 'tray-exit'
        if ($exitEvent.state -cne 'EXIT_REQUESTED') { throw 'TRAY_EXIT_DID_NOT_REQUEST_CLEAN_SHUTDOWN' }
    }
    Assert-EventPrefix -Before $prefix -Path $log
    $script:Result.scenarios[$Scenario].prefixPreserved = 'PASS'
    $script:Result.scenarios[$Scenario].trayExit = 'PASS'
    Assert-OwnedProductGone -Launcher $script:active
    $script:Result.scenarios[$Scenario].processShutdown = 'PASS'
    while ((Test-Path -LiteralPath $extractionRoot) -and $diskWatch.ElapsedMilliseconds -lt 30000) {
        Start-Sleep -Milliseconds 200
    }
    $diskResult = Get-TrayNsisCleanupResult -IdentityVerified $true -ObservedPresentBeforeExit $observedPresentBeforeExit `
        -ProcessExitVerified $true -ObservedAbsentAfterExit (-not (Test-Path -LiteralPath $extractionRoot)) `
        -ElapsedMilliseconds $diskWatch.ElapsedMilliseconds -DeadlineMilliseconds 30000
    $script:Result.nsisExtractionCleanup[$Scenario] = [ordered]@{
        result = $diskResult; path = $extractionRoot; elapsedMilliseconds = $diskWatch.ElapsedMilliseconds
    }
    if ($diskResult.status -cne 'PASS') { throw 'NSIS_EXTRACTION_CLEANUP_NOT_CONFIRMED' }
    $script:active.Dispose()
    $script:active = $null
    return 'PASS'
}

if ($InteractionMode -ceq 'OperatorAssisted') {
    Write-Host 'OPERATOR-ASSISTED TRAY TEST: human tray/capture/Escape/Exit input, automated read-only verification.'
    Write-Host 'Follow each OPERATOR_ACTION; use a nonsensitive desktop. No automated mouse or keyboard input.'
} else {
Write-Host 'NORMAL-MODE TRAY TEST: exclusive Windows desktop control'
Write-Host 'It will move the cursor, right-click a uniquely identified tray icon, choose Capture/Exit,'
Write-Host 'send Escape to a verified Screen Snip overlay, reserve one test shortcut and alter focus.'
Write-Host 'Do not touch mouse, keyboard, touch, Alt+Tab or other automation until cleanup completes.'
Write-Host 'Use a nonsensitive desktop; emergency abort is permitted and makes this run INCOMPLETE.'
}
try {
    if ($InteractionMode -ceq 'OperatorAssisted') {
        $ack = Read-Host 'Type OPERATOR-READY to begin the authorized assisted run'
        if ($ack -cne 'OPERATOR-READY') { throw 'OPERATOR_NOT_READY' }
        $Result.handsoff = 'NOT_APPLICABLE_HUMAN_INPUT'
    } else {
        $ack = Read-Host 'Type HANDS-OFF to begin'
        if ($ack -cne 'HANDS-OFF') { throw 'HANDS_OFF_NOT_ACKNOWLEDGED' }
        $Result.handsoff = 'ACKNOWLEDGED'
    }
    $Result.normal = Invoke-TrayScenario -Scenario 'available' -ExpectedRegistered $true
    $Result.trayExit = 'PASS'
    # Reserve only a dedicated test accelerator for the second, normal-mode launch.
    $reserved = [ScreenSnipTrayTestNative]::RegisterHotKey([IntPtr]::Zero, 49041,
        (0x0001 -bor 0x0002 -bor 0x0004), 0x7B)
    if (-not $reserved) { throw 'TEST_HOTKEY_RESERVATION_FAILED' }
    $Result.conflict = Invoke-TrayScenario -Scenario 'unavailable' -ExpectedRegistered $false
    $Result.processCleanup = 'PASS'
    $Result.status = 'PASS'
    if ($InteractionMode -ceq 'Automated') { $Result.automatedUiAcceptance = 'PASS' }
} catch {
    $Result.errorCode = if ($_.Exception.Message -match '^[A-Z0-9_]+(:.*)?$') {
        [string]$_.Exception.Message.Split(':')[0]
    } else { 'TRAY_ACCEPTANCE_ERROR' }
    Write-Host "NORMAL_TRAY=INCOMPLETE ERROR_CODE=$($Result.errorCode)"
    throw
} finally {
    if ($reserved) {
        $released = [ScreenSnipTrayTestNative]::UnregisterHotKey([IntPtr]::Zero, 49041)
        $Result.hotkeyRelease = if ($released) { 'PASS' } else { 'FAIL' }
        if (-not $released) { $Result.status = 'INCOMPLETE'; $Result.errorCode = 'TEST_HOTKEY_RELEASE_FAILED' }
    }
    # Identity-only snapshot after desktop input ends. Do not infer ownership from
    # names and do not kill a residual app or edit the previous run's receipts.
    try {
        $live = @(Get-CimInstance Win32_Process -ErrorAction Stop | Where-Object {
            $_.Name -in @('Screen Snip Prompt.exe','Screen-Snip-Prompt-0.1.0-x64.exe')
        })
        $Result['postFailureInventory'] = [ordered]@{
            status = 'OBSERVED_NAME_ONLY'
            count = $live.Count
            ownership = 'UNVERIFIED'
            processes = @(
                foreach ($item in $live) {
                    [ordered]@{
                        pid = [int]$item.ProcessId
                        parentPid = [int]$item.ParentProcessId
                        createdUtc = ([datetime]$item.CreationDate).ToUniversalTime().ToString('o')
                        name = [string]$item.Name
                    }
                }
            )
        }
    } catch {
        $Result['postFailureInventory'] = [ordered]@{
            status = 'INCOMPLETE'
            ownership = 'UNVERIFIED'
        }
    }
    if ($active) {
        $launcherLive = $true
        try { $launcherLive = -not $active.HasExited } catch { }
        if ($launcherLive) {
            Write-Host 'OWNED_APP_STILL_RUNNING=UNKNOWN; no process terminated by this harness.'
        }
        $active.Dispose()
    }
    $Result | ConvertTo-Json -Depth 7 |
        Set-Content -LiteralPath $Receipt -Encoding utf8NoBOM
    Write-Host "TRAY_RECEIPT=$Receipt"
    Write-Host "NORMAL_TRAY_OVERALL=$($Result.status)"
}
if ($Result.status -cne 'PASS') { throw 'TRAY_CLEANUP_POSTCONDITION_FAILED' }
Write-Host 'NORMAL_TRAY=PASS'
Write-Host 'SHORTCUT_CONFLICT_FALLBACK=PASS'
Write-Host 'TRAY_EXIT_PROCESS_CLEANUP=PASS'
Write-Host 'CANCEL_CLIPBOARD_SEQUENCE=PASS'
