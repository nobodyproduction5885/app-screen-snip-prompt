# No desktop input or process launch. Exercise the real assisted dispatch functions
# against rejected identity, missing menu and attempted automation counterexamples.
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
$tokens = $null; $errors = $null
$ast = [Management.Automation.Language.Parser]::ParseFile(
    (Join-Path $PSScriptRoot '..\scripts\Test-NativeTray-Automated.ps1'), [ref]$tokens, [ref]$errors)
if ($errors.Count) { throw 'HARNESS_PARSE_FAILED' }
Add-Type -AssemblyName UIAutomationClient
Add-Type -AssemblyName UIAutomationTypes
foreach ($name in @('Request-OperatorAction', 'Assert-EventPrefix', 'Find-ExactTrayIcon', 'Open-ExactProductTrayMenu')) {
    $definition = @($ast.FindAll({ param($node)
        $node -is [Management.Automation.Language.FunctionDefinitionAst] -and $node.Name -ceq $name
    }, $true))
    if ($definition.Count -ne 1) { throw "FUNCTION_NOT_UNIQUE:$name" }
    . ([scriptblock]::Create($definition[0].Extent.Text))
}
$script:passed = 0
function Check([bool]$Condition) { if (-not $Condition) { throw 'ASSERTION_FAILED' }; $script:passed++ }
function Reject([scriptblock]$Action, [string]$Message) {
    try { & $Action; throw 'EXPECTED_REFUSAL' } catch { Check ($_.Exception.Message -ceq $Message) }
}
$InteractionMode = 'OperatorAssisted'
$script:MainIdentity = @{ pid = 123 }
$script:Result = @{ operatorSteps = @(); scenarios = @{ available = @{ notificationIcon = 'NOT_RUN'; shortcutMenu = 'NOT_RUN' } } }
$script:CurrentScenario = 'available'
$script:identityValid = $true
function Assert-OurMainProcess { param($ProcessId); if (-not $script:identityValid) { throw 'IDENTITY_CHANGED' } }
function Invoke-VerifiedUiaPointer { throw 'AUTOMATED_POINTER_REACHED' }
function Invoke-VerifiedTrayExpander { throw 'AUTOMATED_EXPANDER_REACHED' }
function Get-TrayIconAccessibleNames { param($Tooltip); @($Tooltip) }
function Assert-TrayButtonBounds { param($Element); return $Element }
$script:menuMissing = $false
function Read-Host { param($Prompt); if ($script:menuMissing) { return 'NOT-CONFIRMED' }; return 'MENU-CONFIRMED' }
function Find-VisibleUia {
    param($Name, $ExpectedControlType, $Scope, $Seconds, [switch]$Optional)
    if ($Scope -ceq 'ProductMenu' -and $script:menuMissing) { throw 'PRODUCT_MENU_NOT_OWNED' }
    [pscustomobject]@{ observedName = @($Name)[0] }
}
$icon = Find-ExactTrayIcon 'Screen Snip Prompt — Ctrl+Alt+Shift+F12'
Check ($icon.observedName -ceq 'Screen Snip Prompt — Ctrl+Alt+Shift+F12')
Check ($script:Result.operatorSteps.Count -eq 1)
Check ($script:Result.operatorSteps[0].actor -ceq 'HUMAN_OPERATOR')
$menu = Open-ExactProductTrayMenu 'Screen Snip Prompt — Ctrl+Alt+Shift+F12' 'Shortcut available: Ctrl+Alt+Shift+F12'
Check ($null -eq $menu.Capture -and $null -eq $menu.Exit)
Check ($script:Result.scenarios.available.menuEvidence.automatedMenuVerification -ceq 'NOT_RUN')
Check ($script:Result.scenarios.available.shortcutMenu -ceq 'OPERATOR_CONFIRMED')
$script:menuMissing = $true
Reject { Open-ExactProductTrayMenu 'Screen Snip Prompt — Ctrl+Alt+Shift+F12' 'Shortcut available: Ctrl+Alt+Shift+F12' } 'OPERATOR_MENU_NOT_CONFIRMED'
$script:identityValid = $false
$stepCount = $script:Result.operatorSteps.Count
Reject { Request-OperatorAction 'Exit' } 'IDENTITY_CHANGED'
Check ($script:Result.operatorSteps.Count -eq $stepCount)
$InteractionMode = 'Automated'
Reject { Request-OperatorAction 'Exit' } 'OPERATOR_MODE_REQUIRED'
# Retain the normal-mode counterexample: capture-cancelled has no fingerprint.
$normalCancel = '{"event":"capture-cancelled"}' | ConvertFrom-Json
Check ($normalCancel.PSObject.Properties.Name -cnotcontains 'clipboardUnchanged')
$scenario = @($ast.FindAll({ param($node)
    $node -is [Management.Automation.Language.FunctionDefinitionAst] -and $node.Name -ceq 'Invoke-TrayScenario'
}, $true))[0].Extent.Text
Check (-not $scenario.Contains('$cancelled.clipboardUnchanged'))
Check ($scenario.Contains('$after -ne $before'))
Check ($scenario.Contains("'CAPTURE_NOT_TRIGGERED_BY_TRAY'"))
$temp = Join-Path ([IO.Path]::GetTempPath()) ('tray-prefix-test-' + [guid]::NewGuid().ToString('N'))
try {
    [IO.File]::WriteAllBytes($temp, [byte[]]@(1,2,3,4))
    Assert-EventPrefix ([byte[]]@(1,2,3)) $temp
    Check $true
    Reject { Assert-EventPrefix ([byte[]]@(1,9,3)) $temp } 'EVENT_PREFIX_CHANGED'
    Reject { Assert-EventPrefix ([byte[]]@(1,2,3,4,5)) $temp } 'EVENT_PREFIX_SHORTENED'
} finally { [IO.File]::Delete($temp) }
Write-Host "TRAY_OPERATOR_ASSISTED=PASS COUNT=$script:passed"
