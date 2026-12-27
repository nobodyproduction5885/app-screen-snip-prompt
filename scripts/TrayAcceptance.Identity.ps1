# Pure guards for the product-owned tray harness. No native calls or cleanup actions.
# Values must come from independent launch records and fresh, scoped observations.

function Test-TrayRunToken {
    param([AllowNull()][string]$CommandLine, [AllowNull()][string]$Token)
    if ($Token -cnotmatch '^--screen-snip-test-run=[0-9a-f]{32}$' -or
        [string]::IsNullOrWhiteSpace($CommandLine) -or $CommandLine -match '[\r\n]') { return $false }
    # Conservative whole-argument grammar: reject embedded/escaped quotes rather
    # than interpreting a token inside an unrelated quoted argument as authority.
    $argumentPattern = '(?:"[^"\r\n]*"|[^\s"]+)'
    if ($CommandLine -notmatch ('^\s*' + $argumentPattern + '(?:\s+' + $argumentPattern + ')*\s*$') -or
        $CommandLine.Contains('\"')) { return $false }
    $arguments = @([regex]::Matches($CommandLine, $argumentPattern) | ForEach-Object {
        $_.Value.Trim('"')
    })
    $exact = @($arguments | Where-Object { $_ -ceq $Token }).Count
    $runArguments = @($arguments | Where-Object { $_ -imatch '^--screen-snip-test-run(?:=|$)' }).Count
    $occurrences = [regex]::Matches($CommandLine, [regex]::Escape($Token)).Count
    return $arguments.Count -ge 2 -and $exact -eq 1 -and $runArguments -eq 1 -and $occurrences -eq 1
}

function Test-TrayCanonicalPath {
    param([AllowNull()][string]$Path)
    if ([string]::IsNullOrWhiteSpace($Path) -or $Path -notmatch '^[A-Za-z]:\\[^\\]') { return $false }
    if ($Path -match '[/"<>|?*\x00-\x1f]' -or $Path.Substring(2).Contains(':') -or
        $Path.Substring(3).Contains('\\')) { return $false }
    foreach ($part in $Path.Substring(3).Split('\')) {
        if ([string]::IsNullOrEmpty($part) -or $part -in @('.', '..') -or $part -match '[. ]$') { return $false }
    }
    return $true
}

function ConvertTo-TrayUtcTicks {
    param($Value)
    # ConvertFrom-Json may materialize ISO timestamps as DateTime. Do not format
    # them back through a culture-dependent string and lose the UTC designator.
    if ($Value -is [DateTimeOffset]) { return $Value.UtcTicks }
    if ($Value -is [datetime] -and $Value.Kind -ne [DateTimeKind]::Unspecified) {
        return $Value.ToUniversalTime().Ticks
    }
    if ($Value -isnot [string] -or $Value -notmatch '^\d{4}-\d{2}-\d{2}T.+(?:Z|[+-]\d{2}:\d{2})$') {
        throw 'PROCESS_CREATION_TIME_REQUIRES_EXPLICIT_TIMEZONE'
    }
    return [DateTimeOffset]::Parse($Value, [Globalization.CultureInfo]::InvariantCulture).UtcTicks
}

# Deterministic privacy-bounded launcher check. Never return command lines or
# the run token. Fail closed on an unknown UTC boundary or unparseable evidence.
function Get-TrayLauncherGuard {
    param(
        [AllowNull()]$Observed,
        [int]$ExpectedPid,
        [AllowNull()][string]$ExpectedExePath,
        [datetime]$EarliestUtc,
        [AllowNull()][string]$RunToken
    )
    $checks = [ordered]@{
        ExactLauncherPid = $false
        CanonicalExecutablePath = $false
        UtcCreationAfterLaunchBoundary = $false
        UniqueWholeArgumentRunToken = $false
    }
    try {
        if ($null -ne $Observed) {
            $checks.ExactLauncherPid = $ExpectedPid -gt 0 -and
                [long]$Observed.pid -eq [long]$ExpectedPid
            $checks.CanonicalExecutablePath = (Test-TrayCanonicalPath $ExpectedExePath) -and
                (Test-TrayCanonicalPath $Observed.exePath) -and
                [string]::Equals([string]$Observed.exePath, $ExpectedExePath,
                    [StringComparison]::OrdinalIgnoreCase)
            if ($EarliestUtc.Kind -eq [DateTimeKind]::Utc) {
                $checks.UtcCreationAfterLaunchBoundary =
                    (ConvertTo-TrayUtcTicks $Observed.createdUtc) -ge $EarliestUtc.Ticks
            }
            $checks.UniqueWholeArgumentRunToken =
                Test-TrayRunToken -CommandLine $Observed.commandLine -Token $RunToken
        }
    } catch {
        # Unknown/malformed evidence remains a refusal, never proof of identity.
    }
    [pscustomobject]@{
        status = $(if (@($checks.Values | Where-Object { -not $_ }).Count -eq 0) {
            'PASS'
        } else { 'BLOCKED' })
        checks = [pscustomobject]$checks
    }
}

function Test-TrayProcessIdentity {
    param([AllowNull()]$Actual, [AllowNull()]$Expected, [AllowNull()][string]$Token)
    try {
        if ($null -eq $Actual -or $null -eq $Expected) { return $false }
        if ([long]$Actual.pid -le 0 -or [long]$Actual.parentPid -le 0 -or
            [long]$Actual.pid -ne [long]$Expected.pid -or
            [long]$Actual.parentPid -ne [long]$Expected.parentPid) { return $false }
        if (-not (Test-TrayCanonicalPath $Actual.exePath) -or
            -not (Test-TrayCanonicalPath $Expected.exePath) -or
            -not [string]::Equals($Actual.exePath, $Expected.exePath, [StringComparison]::OrdinalIgnoreCase)) { return $false }
        if ((ConvertTo-TrayUtcTicks $Actual.createdUtc) -ne (ConvertTo-TrayUtcTicks $Expected.createdUtc)) { return $false }
        if (-not [string]::Equals($Actual.commandLine, $Expected.commandLine, [StringComparison]::Ordinal)) { return $false }
        return (Test-TrayRunToken $Actual.commandLine $Token) -and
            (Test-TrayRunToken $Expected.commandLine $Token)
    } catch { return $false }
}

function Test-TrayShellExpander {
    param(
        [AllowNull()]$Candidate,
        [Parameter(Mandatory)][string]$ExpectedName,
        [Parameter(Mandatory)][string]$ExpectedShellPath,
        [AllowNull()]$Previous
    )
    try {
        if ($null -eq $Candidate -or $null -eq $Previous -or
            -not (Test-TrayCanonicalPath $ExpectedShellPath)) { return $false }
        foreach ($item in @($Candidate, $Previous)) {
            if ($item.name -cne $ExpectedName -or $item.controlType -cne 'Button' -or
                $item.automationId -cne 'SystemTrayIcon' -or $item.className -cne 'SystemTray.AccentButton' -or
                $item.rootClass -cne 'Shell_TrayWnd' -or $item.isOffscreen -isnot [bool] -or $item.isOffscreen -or
                [long]$item.rootHwnd -le 0 -or [long]$item.rootPid -le 0 -or
                [long]$item.elementPid -ne [long]$item.rootPid -or
                -not (Test-TrayCanonicalPath $item.ownerExePath) -or
                -not [string]::Equals($item.ownerExePath, $ExpectedShellPath, [StringComparison]::OrdinalIgnoreCase)) { return $false }
            $null = ConvertTo-TrayUtcTicks $item.ownerCreatedUtc
            if (@($item.runtimeId).Count -eq 0) { return $false }
            foreach ($value in @($item.bounds.x, $item.bounds.y, $item.bounds.width, $item.bounds.height)) {
                if ($value -is [bool] -or -not [double]::IsFinite([double]$value)) { return $false }
            }
            if ([double]$item.bounds.width -lt 8 -or [double]$item.bounds.width -gt 88 -or
                [double]$item.bounds.height -lt 8 -or [double]$item.bounds.height -gt 88) { return $false }
        }
        # Re-observation must identify the same shell instance, element and geometry.
        foreach ($field in @('name', 'controlType', 'automationId', 'className', 'rootClass',
                              'rootHwnd', 'rootPid', 'elementPid')) {
            if ($Candidate.$field -cne $Previous.$field) { return $false }
        }
        if ((ConvertTo-TrayUtcTicks $Candidate.ownerCreatedUtc) -ne (ConvertTo-TrayUtcTicks $Previous.ownerCreatedUtc)) { return $false }
        if (($Candidate.runtimeId -join ',') -cne ($Previous.runtimeId -join ',')) { return $false }
        foreach ($field in @('x', 'y', 'width', 'height')) {
            if ([double]$Candidate.bounds.$field -ne [double]$Previous.bounds.$field) { return $false }
        }
        return $true
    } catch { return $false }
}

function Test-TrayPointerHitIdentity {
    param(
        [AllowNull()][int[]]$TargetRuntimeId, [int]$TargetProcessId,
        [AllowNull()][int[]]$HitRuntimeId, [int]$HitProcessId
    )
    return $TargetProcessId -gt 0 -and $HitProcessId -eq $TargetProcessId -and
        $null -ne $TargetRuntimeId -and $TargetRuntimeId.Count -gt 0 -and
        $null -ne $HitRuntimeId -and $HitRuntimeId.Count -gt 0 -and
        ($TargetRuntimeId -join ',') -ceq ($HitRuntimeId -join ',')
}

function Test-TrayExpanderInvoke {
    param(
        [AllowNull()]$Candidate, [AllowNull()]$Previous,
        [AllowEmptyCollection()][string[]]$SupportedPatterns = @(),
        [Parameter(Mandatory)][string]$ExpectedShellPath,
        [int]$CandidateCount = 0
    )
    if ($CandidateCount -ne 1 -or
        @($SupportedPatterns | Where-Object { $_ -ceq 'InvokePatternIdentifiers.Pattern' }).Count -ne 1 -or
        @($SupportedPatterns | Sort-Object -Unique).Count -ne $SupportedPatterns.Count) { return $false }
    return Test-TrayShellExpander -Candidate $Candidate -Previous $Previous `
        -ExpectedName 'Show Hidden Icons' -ExpectedShellPath $ExpectedShellPath
}

function Test-TrayOverflowPostcondition {
    param([AllowEmptyCollection()][object[]]$Roots = @(), [AllowNull()]$ExpectedShell)
    try {
        if ($Roots.Count -ne 1 -or $null -eq $ExpectedShell) { return $false }
        $root = $Roots[0]
        return $root.rootClass -cin @('NotifyIconOverflowWindow', 'TopLevelWindowForOverflowXamlIsland') -and
            [long]$root.rootHwnd -gt 0 -and $root.isOffscreen -is [bool] -and -not $root.isOffscreen -and
            [long]$root.rootPid -gt 0 -and [long]$root.rootPid -eq [long]$ExpectedShell.rootPid -and
            (Test-TrayCanonicalPath $root.ownerExePath) -and (Test-TrayCanonicalPath $ExpectedShell.ownerExePath) -and
            [string]::Equals($root.ownerExePath, $ExpectedShell.ownerExePath, [StringComparison]::OrdinalIgnoreCase) -and
            (ConvertTo-TrayUtcTicks $root.ownerCreatedUtc) -eq (ConvertTo-TrayUtcTicks $ExpectedShell.ownerCreatedUtc)
    } catch { return $false }
}

function Get-TrayIconAccessibleNames {
    param([string]$Tooltip)
    switch -CaseSensitive ($Tooltip) {
        'Screen Snip Prompt — Ctrl+Alt+Shift+F12' {
            # Exact shell evidence: one leading ASCII space on the available icon.
            return @('Screen Snip Prompt — Ctrl+Alt+Shift+F12', ' Screen Snip Prompt — Ctrl+Alt+Shift+F12')
        }
        'Screen Snip Prompt — shortcut unavailable' { return @($Tooltip) }
        default { return @() }
    }
}

function Get-TrayCleanupDryRun {
    param([AllowEmptyCollection()][object[]]$Observed = @(), [AllowNull()]$Recorded, [AllowNull()][string]$Token)
    $assertions = [Collections.Generic.List[object]]::new()
    $hasRecord = $false
    try {
        $hasRecord = $null -ne $Recorded -and $Recorded.evidenceKind -ceq 'LAUNCH_HANDLE_AND_CIM' -and
            $Recorded.runToken -ceq $Token -and $Token -cmatch '^--screen-snip-test-run=[0-9a-f]{32}$' -and
            @($Recorded.processes).Count -gt 0
    } catch { }
    $assertions.Add([pscustomobject]@{ name = 'IndependentLaunchRecord'; status = $(if ($hasRecord) { 'PASS' } else { 'FAIL' }) })
    $identitiesMatch = $false
    if ($hasRecord) {
        $expected = @($Recorded.processes)
        $identitiesMatch = $Observed.Count -eq $expected.Count
        try {
            if (@($Observed.pid | Sort-Object -Unique).Count -ne $Observed.Count -or
                @($expected.pid | Sort-Object -Unique).Count -ne $expected.Count) { $identitiesMatch = $false }
            foreach ($item in $expected) {
                $matches = @($Observed | Where-Object { $_.pid -eq $item.pid })
                if ($matches.Count -ne 1 -or -not (Test-TrayProcessIdentity $matches[0] $item $Token)) {
                    $identitiesMatch = $false
                }
            }
        } catch { $identitiesMatch = $false }
    }
    $assertions.Add([pscustomobject]@{ name = 'ExactLiveIdentitiesAndToken'; status = $(if ($identitiesMatch) { 'PASS' } else { 'FAIL' }) })
    [pscustomobject]@{
        status = $(if ($hasRecord -and $identitiesMatch) { 'PASS' } else { 'BLOCKED' })
        assertions = $assertions.ToArray()
        targets = $(if ($hasRecord -and $identitiesMatch) { @($Recorded.processes) } else { @() })
        preferredAction = 'VerifiedApplicationExit'
        applyAuthorized = $false
        actions = @()
    }
}

function Get-TrayNsisCleanupResult {
    param(
        [bool]$IdentityVerified,
        [bool]$ObservedPresentBeforeExit,
        [bool]$ProcessExitVerified,
        [bool]$ObservedAbsentAfterExit,
        [long]$ElapsedMilliseconds = -1,
        [long]$DeadlineMilliseconds = 20000
    )
    $status = 'BLOCKED'
    $reason = 'EXTRACTION_IDENTITY_OR_OBSERVATION_MISSING'
    if ($IdentityVerified -and $ObservedPresentBeforeExit -and $ProcessExitVerified -and
        $ElapsedMilliseconds -ge 0 -and $DeadlineMilliseconds -gt 0) {
        if ($ObservedAbsentAfterExit -and $ElapsedMilliseconds -le $DeadlineMilliseconds) {
            $status = 'PASS'; $reason = 'EXACT_EXTRACTION_PATH_REMOVAL_OBSERVED'
        } elseif ($ElapsedMilliseconds -ge $DeadlineMilliseconds) {
            $status = 'FAIL'; $reason = 'EXTRACTION_REMOVAL_DEADLINE_EXCEEDED'
        } else { $reason = 'EXTRACTION_REMOVAL_NOT_YET_OBSERVED' }
    }
    [pscustomobject]@{ status = $status; reason = $reason; elapsedMilliseconds = $ElapsedMilliseconds; removalPerformed = $false }
}
