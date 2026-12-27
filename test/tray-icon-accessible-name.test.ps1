# Source-bound exact-name and aggregate-uniqueness regressions. No native calls.
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot '..\scripts\TrayAcceptance.Identity.ps1')
$passed = 0
function Assert-IconName {
    param([string]$Label, [bool]$Actual, [bool]$Expected)
    if ($Actual -ne $Expected) { throw "FAIL: $Label (actual=$Actual expected=$Expected)" }
    $script:passed += 1
}
$available = 'Screen Snip Prompt — Ctrl+Alt+Shift+F12'
$spaced = ' Screen Snip Prompt — Ctrl+Alt+Shift+F12'
$unavailable = 'Screen Snip Prompt — shortcut unavailable'
$names = @(Get-TrayIconAccessibleNames $available)
Assert-IconName 'exactly the two measured available names' (
    $names.Count -eq 2 -and $names[0] -ceq $available -and $names[1] -ceq $spaced
) $true
$unavailableNames = @(Get-TrayIconAccessibleNames $unavailable)
Assert-IconName 'unavailable has no invented spaced alias' (
    $unavailableNames.Count -eq 1 -and $unavailableNames[0] -ceq $unavailable
) $true
Assert-IconName 'unknown tooltip rejected' (@(Get-TrayIconAccessibleNames 'Screen Snip Prompt').Count -eq 0) $true
Assert-IconName 'tooltip case mismatch rejected' (@(Get-TrayIconAccessibleNames $available.ToLowerInvariant()).Count -eq 0) $true

$tokens = $null; $errors = $null
$ast = [Management.Automation.Language.Parser]::ParseFile(
    (Join-Path $PSScriptRoot '..\scripts\Test-NativeTray-Automated.ps1'), [ref]$tokens, [ref]$errors)
if ($errors.Count -ne 0) { throw 'HARNESS_PARSE_FAILED' }
$finder = @($ast.FindAll({ param($node)
    $node -is [Management.Automation.Language.FunctionDefinitionAst] -and $node.Name -ceq 'Find-VisibleUia'
}, $true))
if ($finder.Count -ne 1) { throw 'UIA_FINDER_NOT_UNIQUE' }
$selectionIf = @($finder[0].FindAll({ param($node)
    $node -is [Management.Automation.Language.IfStatementAst] -and
    $node.Clauses[0].Item1.Extent.Text.Contains('$element.Current.Name -cin $Name')
}, $true))
$ambiguityIf = @($finder[0].FindAll({ param($node)
    $node -is [Management.Automation.Language.IfStatementAst] -and
    $node.Clauses[0].Item1.Extent.Text -ceq '$visible.Count -gt 1'
}, $true))
if ($selectionIf.Count -ne 1 -or $ambiguityIf.Count -ne 1) { throw 'SOURCE_GUARDS_NOT_UNIQUE' }
$selection = [scriptblock]::Create($selectionIf[0].Clauses[0].Item1.Extent.Text)
$ambiguity = [scriptblock]::Create($ambiguityIf[0].Extent.Text)
function New-IconFixture {
    param([string]$Name, [int]$Owner = 8396, [string]$Type = 'Button', [bool]$Offscreen = $false)
    [pscustomobject]@{ Current = [pscustomobject]@{
        Name = $Name; ProcessId = $Owner; ControlType = $Type; IsOffscreen = $Offscreen
    } }
}
function Assert-IconSelection {
    param([string]$Label, [object[]]$Candidates, [string]$Tooltip, [int]$ExpectedCount, [bool]$ExpectedAmbiguous)
    $Name = @(Get-TrayIconAccessibleNames $Tooltip)
    $root = [pscustomobject]@{ Current = [pscustomobject]@{ ProcessId = 8396 } }
    $ExpectedControlType = 'Button'
    $visible = @(foreach ($element in $Candidates) { if (& $selection) { $element } })
    $refused = $false
    try { & $ambiguity } catch {
        if ($_.Exception.Message -notlike 'AMBIGUOUS_UIA_TARGET:*') { throw }
        $refused = $true
    }
    Assert-IconName ($Label + ': exact match count') ($visible.Count -eq $ExpectedCount) $true
    Assert-IconName ($Label + ': ambiguity refusal') $refused $ExpectedAmbiguous
}
Assert-IconSelection 'original available' @((New-IconFixture $available)) $available 1 $false
Assert-IconSelection 'observed leading ASCII space' @((New-IconFixture $spaced)) $available 1 $false
Assert-IconSelection 'one of each is ambiguous' @((New-IconFixture $available), (New-IconFixture $spaced)) $available 2 $true
Assert-IconSelection 'duplicate original is ambiguous' @((New-IconFixture $available), (New-IconFixture $available)) $available 2 $true
Assert-IconSelection 'duplicate spaced is ambiguous' @((New-IconFixture $spaced), (New-IconFixture $spaced)) $available 2 $true
foreach ($badName in @(('  ' + $available), ("`t" + $available), ($available + ' '), $available.ToLowerInvariant(), ('Prefix ' + $available), ($available + ' suffix'))) {
    Assert-IconSelection 'unobserved name mismatch' @((New-IconFixture $badName)) $available 0 $false
}
Assert-IconSelection 'unavailable unchanged' @((New-IconFixture $unavailable)) $unavailable 1 $false
Assert-IconSelection 'spaced unavailable not invented' @((New-IconFixture (' ' + $unavailable))) $unavailable 0 $false
Assert-IconSelection 'wrong owner still rejected' @((New-IconFixture $spaced 8397)) $available 0 $false
Assert-IconSelection 'wrong control type still rejected' @((New-IconFixture $spaced 8396 'Text')) $available 0 $false
Assert-IconSelection 'offscreen still rejected' @((New-IconFixture $spaced 8396 'Button' $true)) $available 0 $false

$iconFunction = @($ast.FindAll({ param($node)
    $node -is [Management.Automation.Language.FunctionDefinitionAst] -and $node.Name -ceq 'Find-ExactTrayIcon'
}, $true))
$aggregateCalls = @($iconFunction[0].FindAll({ param($node)
    $node -is [Management.Automation.Language.CommandAst] -and
    $node.GetCommandName() -ceq 'Find-VisibleUia' -and $node.Extent.Text.Contains('-Name $iconNames')
}, $true))
Assert-IconName 'both icon discovery phases use aggregate exact names' ($aggregateCalls.Count -eq 2) $true
Write-Host "TRAY_ICON_ACCESSIBLE_NAME_REGRESSIONS=PASS COUNT=$passed"
