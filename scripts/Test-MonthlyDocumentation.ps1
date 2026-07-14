<#
.SYNOPSIS
Tests targeted monthly documentation synchronization.

.DESCRIPTION
Updates temporary README and PLAN copies and verifies package examples and exact
provenance without changing unrelated upstream version text.

.EXAMPLE
./scripts/Test-MonthlyDocumentation.ps1

.OUTPUTS
None. Throws when a test fails.
#>
[CmdletBinding()]
param()

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$repoRoot = Split-Path -Parent $PSScriptRoot
$temporaryRoot = Join-Path ([System.IO.Path]::GetTempPath()) "ffmpeg-monthly-docs-$([guid]::NewGuid().ToString('N'))"

function Assert-Contains {
    param(
        [Parameter(Mandatory)]
        [string]$Value,

        [Parameter(Mandatory)]
        [string]$Expected,

        [Parameter(Mandatory)]
        [string]$Message
    )

    if (-not $Value.Contains($Expected, [StringComparison]::Ordinal)) {
        throw "$Message Missing '$Expected'."
    }
}

try {
    $null = New-Item -ItemType Directory -Path $temporaryRoot
    Copy-Item -LiteralPath (Join-Path $repoRoot 'README.md') -Destination $temporaryRoot
    Copy-Item -LiteralPath (Join-Path $repoRoot 'PLAN.md') -Destination $temporaryRoot
    $candidatePath = Join-Path $temporaryRoot 'candidate.json'
    [ordered]@{
        Status         = 'Ready'
        ReleaseTag     = 'autobuild-2026-07-31-12-00'
        FFmpegAutoGen  = '8.1.0'
        FFmpegAbi      = '8.1'
        FFmpegCommit   = 'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa'
        BtbNCommit     = 'bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb'
    } | ConvertTo-Json | Set-Content -LiteralPath $candidatePath

    & (Join-Path $PSScriptRoot 'Set-MonthlyDocumentation.ps1') `
        -CandidatePath $candidatePath `
        -PreviousVersion '8.1.2' `
        -PackageVersion '8.1.3' `
        -RepositoryPath $temporaryRoot | Out-Null

    $readme = Get-Content -LiteralPath (Join-Path $temporaryRoot 'README.md') -Raw
    $plan = Get-Content -LiteralPath (Join-Path $temporaryRoot 'PLAN.md') -Raw
    Assert-Contains -Value $readme -Expected 'Package version `8.1.3`' -Message 'README package summary is stale.'
    Assert-Contains -Value $readme -Expected 'Version="8.1.3"' -Message 'README package reference is stale.'
    Assert-Contains -Value $readme -Expected '--version 8.1.3' -Message 'README CLI example is stale.'
    Assert-Contains -Value $readme -Expected 'autobuild-2026-07-31-12-00' -Message 'README release provenance is stale.'
    Assert-Contains -Value $plan -Expected 'version `8.1.3`' -Message 'PLAN package summary is stale.'
    Assert-Contains -Value $plan -Expected '[8.1.3]' -Message 'PLAN exact dependency versions are stale.'
    Assert-Contains -Value $plan -Expected 'bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb' -Message 'PLAN BtbN provenance is stale.'

    Write-Output 'PASS: monthly documentation fixture tests completed.'
} finally {
    if (Test-Path -LiteralPath $temporaryRoot) {
        Remove-Item -LiteralPath $temporaryRoot -Recurse -Force
    }
}