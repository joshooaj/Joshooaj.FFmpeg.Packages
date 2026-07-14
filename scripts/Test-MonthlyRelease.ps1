<#
.SYNOPSIS
Runs deterministic tests for monthly FFmpeg release discovery.

.DESCRIPTION
Invokes Get-MonthlyRelease.ps1 with checked-in API fixtures and verifies release
selection, asset-matrix validation, AutoGen ABI matching, and fail-closed exact
source provenance behavior.

.EXAMPLE
./scripts/Test-MonthlyRelease.ps1

.OUTPUTS
None. Throws when a test fails.

.NOTES
Requires PowerShell 7 or later and performs no network requests.
#>
[CmdletBinding()]
param()

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$repoRoot = Split-Path -Parent $PSScriptRoot
$fixtureRoot = Join-Path $repoRoot 'tests/fixtures/monthly-release'
$discoveryScript = Join-Path $PSScriptRoot 'Get-MonthlyRelease.ps1'
$releaseDataPath = Join-Path $fixtureRoot 'releases.json'
$autoGenDataPath = Join-Path $fixtureRoot 'autogen.json'
$provenancePath = Join-Path $fixtureRoot 'provenance.json'
$temporaryRoot = Join-Path ([System.IO.Path]::GetTempPath()) "ffmpeg-bundle-monthly-$([guid]::NewGuid().ToString('N'))"

function Assert-Equal {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [object]$Actual,

        [Parameter(Mandatory)]
        [object]$Expected,

        [Parameter(Mandatory)]
        [string]$Message
    )

    if ($Actual -ne $Expected) {
        throw "$Message Expected '$Expected', actual '$Actual'."
    }
}

function Assert-Throws {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [scriptblock]$Action,

        [Parameter(Mandatory)]
        [string]$MessagePattern
    )

    try {
        & $Action
    } catch {
        if ($_.Exception.Message -notmatch $MessagePattern) {
            throw "Expected error matching '$MessagePattern', actual '$($_.Exception.Message)'."
        }
        return
    }

    throw "Expected an error matching '$MessagePattern', but the command succeeded."
}

try {
    $null = New-Item -ItemType Directory -Path $temporaryRoot
    $reportPath = Join-Path $temporaryRoot 'candidate.json'

    $candidate = & $discoveryScript `
        -Month '2026-06' `
        -ReleaseDataPath $releaseDataPath `
        -AutoGenDataPath $autoGenDataPath `
        -ProvenancePath $provenancePath `
        -OutputPath $reportPath

    Assert-Equal -Actual $candidate.Status -Expected 'Ready' -Message 'The validated candidate has the wrong status.'
    Assert-Equal -Actual $candidate.ReleaseTag -Expected 'autobuild-2026-06-30-12-00' -Message 'The final monthly release was not selected.'
    Assert-Equal -Actual $candidate.FFmpegAutoGen -Expected '8.1.0' -Message 'The latest stable AutoGen version was not selected.'
    Assert-Equal -Actual $candidate.FFmpegCommit -Expected 'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa' -Message 'The exact FFmpeg commit was not preserved.'
    Assert-Equal -Actual $candidate.BtbNCommit -Expected 'bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb' -Message 'The exact BtbN commit was not preserved.'
    Assert-Equal -Actual $candidate.Assets.Count -Expected 8 -Message 'The candidate asset matrix is incomplete.'
    Assert-Equal -Actual (Test-Path -LiteralPath $reportPath -PathType Leaf) -Expected $true -Message 'The JSON candidate report was not written.'

    $blockedReportPath = Join-Path $temporaryRoot 'blocked.json'
    Assert-Throws -MessagePattern 'ExactFfmpegRevisionUnavailable' -Action {
        & $discoveryScript -Month '2026-06' -ReleaseDataPath $releaseDataPath -AutoGenDataPath $autoGenDataPath -OutputPath $blockedReportPath
    }
    $blockedReport = Get-Content -LiteralPath $blockedReportPath -Raw | ConvertFrom-Json
    Assert-Equal -Actual $blockedReport.Status -Expected 'Blocked' -Message 'The blocked report has the wrong status.'
    Assert-Equal -Actual $blockedReport.Code -Expected 'ExactFfmpegRevisionUnavailable' -Message 'The blocked report has the wrong reason code.'

    $incompleteReleasePath = Join-Path $temporaryRoot 'incomplete-releases.json'
    $releaseFixture = Get-Content -LiteralPath $releaseDataPath -Raw | ConvertFrom-Json
    $releaseFixture[1].assets = @($releaseFixture[1].assets | Select-Object -First 7)
    $releaseFixture | ConvertTo-Json -Depth 6 | Set-Content -LiteralPath $incompleteReleasePath
    Assert-Throws -MessagePattern 'Expected exactly one GPL shared asset' -Action {
        & $discoveryScript -Month '2026-06' -ReleaseDataPath $incompleteReleasePath -AutoGenDataPath $autoGenDataPath -ProvenancePath $provenancePath
    }

    $unsupportedAutoGenPath = Join-Path $temporaryRoot 'unsupported-autogen.json'
    @{ versions = @('9.0.0') } | ConvertTo-Json | Set-Content -LiteralPath $unsupportedAutoGenPath
    Assert-Throws -MessagePattern 'FFmpeg 9.0' -Action {
        & $discoveryScript -Month '2026-06' -ReleaseDataPath $releaseDataPath -AutoGenDataPath $unsupportedAutoGenPath -ProvenancePath $provenancePath
    }

    Write-Output 'PASS: monthly release discovery fixture tests completed.'
} finally {
    if (Test-Path -LiteralPath $temporaryRoot) {
        Remove-Item -LiteralPath $temporaryRoot -Recurse -Force
    }
}