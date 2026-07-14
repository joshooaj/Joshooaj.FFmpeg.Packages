<#
.SYNOPSIS
Tests immutable monthly source manifest generation.

.DESCRIPTION
Builds a candidate from checked-in fixtures, writes a temporary sources.json,
and verifies immutable URLs, provenance fields, and the RID/license matrix.

.EXAMPLE
./scripts/Test-MonthlySources.ps1

.OUTPUTS
None. Throws when a test fails.
#>
[CmdletBinding()]
param()

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$repoRoot = Split-Path -Parent $PSScriptRoot
$fixtureRoot = Join-Path $repoRoot 'tests/fixtures/monthly-release'
$temporaryRoot = Join-Path ([System.IO.Path]::GetTempPath()) "ffmpeg-monthly-sources-$([guid]::NewGuid().ToString('N'))"

function Assert-Equal {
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

try {
    $null = New-Item -ItemType Directory -Path $temporaryRoot
    $candidatePath = Join-Path $temporaryRoot 'candidate.json'
    & (Join-Path $PSScriptRoot 'Get-MonthlyRelease.ps1') `
        -Month '2026-06' `
        -ReleaseDataPath (Join-Path $fixtureRoot 'releases.json') `
        -AutoGenDataPath (Join-Path $fixtureRoot 'autogen.json') `
        -ProvenancePath (Join-Path $fixtureRoot 'provenance.json') `
        -OutputPath $candidatePath | Out-Null

    $bundlePath = Join-Path $temporaryRoot 'source-evidence.zip'
    Set-Content -LiteralPath $bundlePath -Value 'source evidence fixture'
    $manifestPath = Join-Path $temporaryRoot 'sources.json'
    $result = & (Join-Path $PSScriptRoot 'Set-MonthlySources.ps1') -CandidatePath $candidatePath -Path $manifestPath -SourceBundlePath $bundlePath
    $manifest = Get-Content -LiteralPath $manifestPath -Raw | ConvertFrom-Json

    Assert-Equal -Actual $result.ArtifactCount -Expected 8 -Message 'The generated manifest has the wrong artifact count.'
    Assert-Equal -Actual $manifest.release.tag -Expected 'autobuild-2026-06-30-12-00' -Message 'The immutable release tag is incorrect.'
    Assert-Equal -Actual $manifest.ffmpeg.commit -Expected 'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa' -Message 'The FFmpeg commit is missing.'
    Assert-Equal -Actual $manifest.release.commit -Expected 'bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb' -Message 'The BtbN commit is missing.'
    Assert-Equal -Actual $manifest.autoGenVersion -Expected '8.1.0' -Message 'The AutoGen version is incorrect.'
    Assert-Equal -Actual $manifest.sourceBundle.sha256.Length -Expected 64 -Message 'The source bundle digest is invalid.'
    Assert-Equal -Actual @($manifest.artifacts.PSObject.Properties).Count -Expected 4 -Message 'The RID matrix is incomplete.'

    foreach ($runtimeIdentifier in @('linux-x64', 'linux-arm64', 'win-x64', 'win-arm64')) {
        foreach ($license in @('lgpl', 'gpl')) {
            $artifact = $manifest.artifacts.$runtimeIdentifier.$license
            Assert-Equal -Actual $artifact.url.Contains('/autobuild-2026-06-30-12-00/') -Expected $true -Message "The $runtimeIdentifier/$license URL is not immutable."
            Assert-Equal -Actual $artifact.url.Contains('/latest/') -Expected $false -Message "The $runtimeIdentifier/$license URL is floating."
            Assert-Equal -Actual $artifact.sha256.Length -Expected 64 -Message "The $runtimeIdentifier/$license digest is invalid."
        }
    }

    & (Join-Path $PSScriptRoot 'Download-Sources.ps1') -SourcesPath $manifestPath -WhatIf

    Write-Output 'PASS: monthly source manifest fixture tests completed.'
} finally {
    if (Test-Path -LiteralPath $temporaryRoot) {
        Remove-Item -LiteralPath $temporaryRoot -Recurse -Force
    }
}