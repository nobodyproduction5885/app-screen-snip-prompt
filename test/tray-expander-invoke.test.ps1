# Focused, dependency-free regressions for the observed shell expander refusal.
# No process or UI Automation calls, and no execution of the unchanged suite.
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot '..\scripts\TrayAcceptance.Identity.ps1')
$passed = 0
function Assert-ExpanderGuard {
    param([string]$Name, [bool]$Actual, [bool]$Expected)
    if ($Actual -ne $Expected) { throw "FAIL: $Name (actual=$Actual expected=$Expected)" }
    $script:passed += 1
}
function Copy-ExpanderFixture { param($Value) $Value | ConvertTo-Json -Depth 8 | ConvertFrom-Json -Depth 8 }
$target = [pscustomobject]@{
    name = 'Show Hidden Icons'; controlType = 'Button'; automationId = 'SystemTrayIcon'
    className = 'SystemTray.AccentButton'; isOffscreen = $false; rootClass = 'Shell_TrayWnd'
    rootHwnd = 65804; rootPid = 8396; elementPid = 8396
    ownerCreatedUtc = '2026-10-30T01:00:00.0000000Z'; ownerExePath = 'C:\WINDOWS\Explorer.EXE'
    runtimeId = @(42, 66148, 4, 62); bounds = [pscustomobject]@{ x = 100; y = 200; width = 24; height = 32 }
}
$patterns = @('InvokePatternIdentifiers.Pattern', 'ScrollItemPatternIdentifiers.Pattern')
function Test-ExpanderFixture {
    param($Candidate = $target, $Previous = $target, [string[]]$Patterns = $patterns, [int]$Count = 1)
    Test-TrayExpanderInvoke -Candidate $Candidate -Previous $Previous -SupportedPatterns $Patterns `
        -ExpectedShellPath 'C:\WINDOWS\Explorer.EXE' -CandidateCount $Count
}
Assert-ExpanderGuard 'measured expander with Invoke allowed' (Test-ExpanderFixture) $true
Assert-ExpanderGuard 'missing Invoke rejected' (Test-ExpanderFixture -Patterns @('ScrollItemPatternIdentifiers.Pattern')) $false
Assert-ExpanderGuard 'no patterns rejected' (Test-ExpanderFixture -Patterns @()) $false
Assert-ExpanderGuard 'wrong pattern rejected' (Test-ExpanderFixture -Patterns @('ExpandCollapsePatternIdentifiers.Pattern')) $false
Assert-ExpanderGuard 'wrong case pattern rejected' (Test-ExpanderFixture -Patterns @('invokePatternIdentifiers.Pattern')) $false
Assert-ExpanderGuard 'duplicate pattern evidence rejected' (Test-ExpanderFixture -Patterns @($patterns[0], $patterns[0])) $false
Assert-ExpanderGuard 'missing candidate rejected' (Test-ExpanderFixture -Count 0) $false
Assert-ExpanderGuard 'duplicate candidates rejected' (Test-ExpanderFixture -Count 2) $false
Assert-ExpanderGuard 'no prior identity rejected' (Test-ExpanderFixture -Previous $null) $false
foreach ($mutation in @(
    @{ field = 'name'; value = 'Show hidden icons' },
    @{ field = 'name'; value = 'Screen Snip Prompt' },
    @{ field = 'ownerExePath'; value = 'C:\Other\Explorer.EXE' },
    @{ field = 'elementPid'; value = 8397 },
    @{ field = 'runtimeId'; value = @(42, 66148, 4, 63) },
    @{ field = 'isOffscreen'; value = $true },
    @{ field = 'controlType'; value = 'Pane' },
    @{ field = 'rootClass'; value = 'OtherWindow' }
)) {
    $changed = Copy-ExpanderFixture $target; $changed.($mutation.field) = $mutation.value
    Assert-ExpanderGuard ('changed identity rejected: ' + $mutation.field) (Test-ExpanderFixture -Candidate $changed) $false
}
$moved = Copy-ExpanderFixture $target; $moved.bounds.x += 1
Assert-ExpanderGuard 'stale geometry rejected' (Test-ExpanderFixture -Candidate $moved) $false
Assert-ExpanderGuard 'exact pointer hit remains allowed' (Test-TrayPointerHitIdentity $target.runtimeId 8396 $target.runtimeId 8396) $true
# Retain the actual failed hit: same Explorer PID, but the taskbar root rather
# than the selected button. Invoke support never authorizes clicking this hit.
Assert-ExpanderGuard 'actual taskbar ancestor hit remains rejected' (Test-TrayPointerHitIdentity $target.runtimeId 8396 @(42, 65804) 8396) $false
Assert-ExpanderGuard 'unrelated same-process sibling hit rejected' (Test-TrayPointerHitIdentity $target.runtimeId 8396 @(42, 66148, 4, 63) 8396) $false
Assert-ExpanderGuard 'same runtime ID wrong process rejected' (Test-TrayPointerHitIdentity $target.runtimeId 8396 $target.runtimeId 8397) $false
Assert-ExpanderGuard 'null hit rejected' (Test-TrayPointerHitIdentity $target.runtimeId 8396 $null 0) $false
$overflow = [pscustomobject]@{
    rootClass = 'TopLevelWindowForOverflowXamlIsland'; rootHwnd = 70000; rootPid = 8396
    isOffscreen = $false; ownerCreatedUtc = $target.ownerCreatedUtc; ownerExePath = $target.ownerExePath
}
Assert-ExpanderGuard 'unique overflow with same shell instance accepted' (Test-TrayOverflowPostcondition @($overflow) $target) $true
Assert-ExpanderGuard 'absent overflow rejected' (Test-TrayOverflowPostcondition @() $target) $false
Assert-ExpanderGuard 'duplicate overflow rejected' (Test-TrayOverflowPostcondition @($overflow, $overflow) $target) $false
foreach ($mutation in @(
    @{ field = 'rootPid'; value = 8397 },
    @{ field = 'ownerCreatedUtc'; value = '2026-10-30T01:00:01.0000000Z' },
    @{ field = 'ownerExePath'; value = 'C:\Other\Explorer.EXE' },
    @{ field = 'rootClass'; value = 'Shell_TrayWnd' },
    @{ field = 'isOffscreen'; value = $true }
)) {
    $changed = Copy-ExpanderFixture $overflow; $changed.($mutation.field) = $mutation.value
    Assert-ExpanderGuard ('overflow mismatch rejected: ' + $mutation.field) (Test-TrayOverflowPostcondition @($changed) $target) $false
}
Write-Host "TRAY_EXPANDER_INVOKE_REGRESSIONS=PASS COUNT=$passed"
