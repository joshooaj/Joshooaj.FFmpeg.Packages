<#
.SYNOPSIS
Tests synchronized monthly package version updates.

.DESCRIPTION
Copies the central version files to a temporary repository, applies a fixture
candidate, and verifies the family, internal, and FFmpeg.AutoGen versions.

.EXAMPLE
./scripts/Test-MonthlyVersion.ps1

.OUTPUTS
None. Throws when a test fails.
#>
[CmdletBinding()]
param()

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$repoRoot = Split-Path -Parent $PSScriptRoot
$fixtureRoot = Join-Path $repoRoot 'tests/fixtures/monthly-release'
$temporaryRoot = Join-Path ([System.IO.Path]::GetTempPath()) "ffmpeg-monthly-version-$([guid]::NewGuid().ToString('N'))"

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
    Copy-Item -LiteralPath (Join-Path $repoRoot 'Directory.Build.props') -Destination $temporaryRoot
    Copy-Item -LiteralPath (Join-Path $repoRoot 'Directory.Packages.props') -Destination $temporaryRoot
    $temporaryBuildPath = Join-Path $temporaryRoot 'Directory.Build.props'
    $temporaryPackagesPath = Join-Path $temporaryRoot 'Directory.Packages.props'
    [xml]$baselineBuild = Get-Content -LiteralPath $temporaryBuildPath -Raw
    [xml]$baselinePackages = Get-Content -LiteralPath $temporaryPackagesPath -Raw
    $baselineBuild.Project.PropertyGroup.Version = '8.1.1'
    foreach ($internalNode in $baselinePackages.SelectNodes('/Project/ItemGroup/PackageVersion[starts-with(@Include, "Joshooaj.FFmpeg.")]')) {
        $internalNode.SetAttribute('Version', '[8.1.1]')
    }
    $baselineBuild.Save($temporaryBuildPath)
    $baselinePackages.Save($temporaryPackagesPath)
    $candidatePath = Join-Path $temporaryRoot 'candidate.json'
    & (Join-Path $PSScriptRoot 'Get-MonthlyRelease.ps1') `
        -Month '2026-06' `
        -ReleaseDataPath (Join-Path $fixtureRoot 'releases.json') `
        -AutoGenDataPath (Join-Path $fixtureRoot 'autogen.json') `
        -ProvenancePath (Join-Path $fixtureRoot 'provenance.json') `
        -OutputPath $candidatePath | Out-Null

    $result = & (Join-Path $PSScriptRoot 'Set-MonthlyVersion.ps1') -CandidatePath $candidatePath -RepositoryPath $temporaryRoot
    [xml]$buildDocument = Get-Content -LiteralPath $temporaryBuildPath -Raw
    [xml]$packagesDocument = Get-Content -LiteralPath $temporaryPackagesPath -Raw

    Assert-Equal -Actual $result.PreviousVersion -Expected '8.1.1' -Message 'The previous family version is incorrect.'
    Assert-Equal -Actual $result.PackageVersion -Expected '8.1.2' -Message 'The family patch was not incremented.'
    Assert-Equal -Actual $buildDocument.Project.PropertyGroup.Version -Expected '8.1.2' -Message 'Directory.Build.props was not updated.'
    Assert-Equal -Actual $packagesDocument.SelectSingleNode('/Project/ItemGroup/PackageVersion[@Include="FFmpeg.AutoGen"]').Version -Expected '[8.1.0]' -Message 'The exact AutoGen version is incorrect.'
    foreach ($internalNode in $packagesDocument.SelectNodes('/Project/ItemGroup/PackageVersion[starts-with(@Include, "Joshooaj.FFmpeg.")]')) {
        Assert-Equal -Actual $internalNode.Version -Expected '[8.1.2]' -Message "Internal version for '$($internalNode.Include)' is incorrect."
    }

    Write-Output 'PASS: monthly package version fixture tests completed.'
} finally {
    if (Test-Path -LiteralPath $temporaryRoot) {
        Remove-Item -LiteralPath $temporaryRoot -Recurse -Force
    }
}