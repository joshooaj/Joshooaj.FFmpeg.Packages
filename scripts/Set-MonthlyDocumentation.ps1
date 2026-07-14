<#
.SYNOPSIS
Synchronizes package examples and provenance documentation for a monthly update.

.DESCRIPTION
Updates only the known package-family version and current-release provenance
fields in README.md and PLAN.md. Upstream FFmpeg version strings are not changed.

.PARAMETER CandidatePath
Path to a ready monthly candidate JSON report.

.PARAMETER PreviousVersion
Previous package-family version.

.PARAMETER PackageVersion
New package-family version.

.PARAMETER RepositoryPath
Repository root containing README.md and PLAN.md.

.EXAMPLE
./scripts/Set-MonthlyDocumentation.ps1 -CandidatePath ./candidate.json -PreviousVersion 8.1.2 -PackageVersion 8.1.3

.OUTPUTS
PSCustomObject describing the updated documentation.
#>
[CmdletBinding(SupportsShouldProcess = $true)]
param(
    [Parameter(Mandatory)]
    [ValidateNotNullOrEmpty()]
    [string]$CandidatePath,

    [Parameter(Mandatory)]
    [version]$PreviousVersion,

    [Parameter(Mandatory)]
    [version]$PackageVersion,

    [Parameter()]
    [ValidateNotNullOrEmpty()]
    [string]$RepositoryPath = (Split-Path -Parent $PSScriptRoot)
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

if (-not (Test-Path -LiteralPath $CandidatePath -PathType Leaf)) {
    throw "Candidate report does not exist: '$CandidatePath'."
}
$candidate = Get-Content -LiteralPath $CandidatePath -Raw | ConvertFrom-Json
if ($candidate.Status -ne 'Ready') {
    throw "Candidate report status must be 'Ready', actual '$($candidate.Status)'."
}

$readmePath = Join-Path $RepositoryPath 'README.md'
$planPath = Join-Path $RepositoryPath 'PLAN.md'
if (-not (Test-Path -LiteralPath $readmePath -PathType Leaf) -or -not (Test-Path -LiteralPath $planPath -PathType Leaf)) {
    throw "Repository path '$RepositoryPath' does not contain README.md and PLAN.md."
}
if (-not $PSCmdlet.ShouldProcess($RepositoryPath, "Document package $PackageVersion and release $($candidate.ReleaseTag)")) {
    return
}

$readme = Get-Content -LiteralPath $readmePath -Raw
$readmeSummary = "Package version ``$PackageVersion`` uses ``FFmpeg.AutoGen`` $($candidate.FFmpegAutoGen) and the FFmpeg $($candidate.FFmpegAbi) ABI. It selects BtbN autobuild ``$($candidate.ReleaseTag)`` and FFmpeg commit ``$($candidate.FFmpegCommit)``. Native archives are checksum-pinned in ``assets/sources.json``."
$updatedReadme = [regex]::Replace($readme, '(?m)^Package version `[^`]+` uses .+$', $readmeSummary)
$updatedReadme = $updatedReadme.Replace("[$PreviousVersion]", "[$PackageVersion]")
$updatedReadme = $updatedReadme.Replace("Version=`"$PreviousVersion`"", "Version=`"$PackageVersion`"")
$updatedReadme = $updatedReadme.Replace("--version $PreviousVersion", "--version $PackageVersion")
if ($updatedReadme -eq $readme) {
    throw 'README.md did not contain the expected monthly version or provenance fields.'
}

$plan = Get-Content -LiteralPath $planPath -Raw
$planSummary = "The release family uses version ``$PackageVersion``, with ``FFmpeg.AutoGen`` $($candidate.FFmpegAutoGen) and the FFmpeg $($candidate.FFmpegAbi) ABI."
$planProvenance = "The current release selects BtbN autobuild ``$($candidate.ReleaseTag)``, FFmpeg commit ``$($candidate.FFmpegCommit)``, and BtbN commit ``$($candidate.BtbNCommit)``. ``scripts/New-FFmpegSourceBundle.ps1`` preserves exact snapshots of those two repositories and maps them to all eight binary hashes. Its inventory records that external dependency sources, build logs, generated configuration, and toolchain identities remain missing; do not describe it as complete corresponding source or a reproducible build."
$updatedPlan = [regex]::Replace($plan, '(?m)^The release family uses version .+$', $planSummary)
$updatedPlan = [regex]::Replace($updatedPlan, '(?m)^The current release selects BtbN autobuild .+$', $planProvenance)
$updatedPlan = $updatedPlan.Replace("[$PreviousVersion]", "[$PackageVersion]")
if ($updatedPlan -eq $plan) {
    throw 'PLAN.md did not contain the expected monthly version or provenance fields.'
}

[System.IO.File]::WriteAllText($readmePath, $updatedReadme, [System.Text.UTF8Encoding]::new($false))
[System.IO.File]::WriteAllText($planPath, $updatedPlan, [System.Text.UTF8Encoding]::new($false))

Write-Output ([PSCustomObject]@{
        Status          = 'Updated'
        PreviousVersion = $PreviousVersion.ToString()
        PackageVersion  = $PackageVersion.ToString()
        ReleaseTag      = $candidate.ReleaseTag
    })