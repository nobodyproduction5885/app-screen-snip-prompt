# Focused C# string-binding regression. This test never calls a native API.
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
$passed = 0
function Assert-TitleGuard {
    param([string]$Name, [bool]$Actual, [bool]$Expected)
    if ($Actual -ne $Expected) { throw "FAIL: $Name (actual=$Actual expected=$Expected)" }
    $script:passed += 1
}
Add-Type @'
public static class TrayNativeTitleProbe {
    public static bool IsNull(string value) { return value == null; }
}
'@
# Retain the live failure's conversion counterexample without a Win32 call.
Assert-TitleGuard 'PowerShell null becomes a non-null C# string' ([TrayNativeTitleProbe]::IsNull($null)) $false
Assert-TitleGuard 'empty title is not class-only lookup' ([TrayNativeTitleProbe]::IsNull('')) $false
Assert-TitleGuard 'NullString supplies actual C# null' ([TrayNativeTitleProbe]::IsNull([NullString]::Value)) $true

$harnessPath = Join-Path $PSScriptRoot '..\scripts\Test-NativeTray-Automated.ps1'
$tokens = $null; $errors = $null
$ast = [Management.Automation.Language.Parser]::ParseFile($harnessPath, [ref]$tokens, [ref]$errors)
Assert-TitleGuard 'changed native harness parses' ($errors.Count -eq 0) $true
$scopes = @($ast.FindAll({ param($node)
    $node -is [Management.Automation.Language.FunctionDefinitionAst] -and $node.Name -ceq 'Get-UiaScopeRoots'
}, $true))
Assert-TitleGuard 'scope implementation is unique' ($scopes.Count -eq 1) $true
$lookups = @($scopes[0].FindAll({ param($node)
    $node -is [Management.Automation.Language.InvokeMemberExpressionAst] -and
    $node.Static -and $node.Expression.Extent.Text -ceq '[ScreenSnipTrayTestNative]' -and
    $node.Member.Extent.Text -cin @('FindWindow', 'FindWindowEx')
}, $true))
Assert-TitleGuard 'shell and product-menu lookups both covered' ($lookups.Count -eq 2) $true
foreach ($lookup in $lookups) {
    $title = $lookup.Arguments[-1].Extent.Text
    Assert-TitleGuard 'actual lookup uses explicit null title' ($title -ceq '[NullString]::Value') $true
    # Exercise the exact production argument with a non-native C# string method.
    # The preceding assertion limits the evaluated expression to NullString.Value.
    $probe = [scriptblock]::Create('[TrayNativeTitleProbe]::IsNull(' + $title + ')')
    Assert-TitleGuard 'actual source argument binds as C# null' (& $probe) $true
}
Write-Host "TRAY_NATIVE_TITLE_REGRESSIONS=PASS COUNT=$passed"
