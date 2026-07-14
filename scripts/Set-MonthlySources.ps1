<#
.SYNOPSIS
Writes an immutable FFmpeg asset manifest from a ready monthly candidate.

.DESCRIPTION
Converts the validated output of Get-MonthlyRelease.ps1 into the RID and license
layout consumed by Download-Sources.ps1. Every binary uses its immutable BtbN
autobuild URL and SHA-256 digest.

.PARAMETER CandidatePath
Path to a ready monthly candidate JSON report.

.PARAMETER Path
Destination manifest path. Defaults to assets/sources.json.

.PARAMETER SourceBundlePath
Optional source evidence ZIP. Its file name and SHA-256 are recorded in the
manifest but the file is not copied.

.PARAMETER Force
Allows replacing an existing manifest.

.EXAMPLE
./scripts/Set-MonthlySources.ps1 -CandidatePath ./artifacts/monthly-candidate.json -Force

.OUTPUTS
PSCustomObject containing the manifest path and selected release identity.

.NOTES
Requires PowerShell 7 or later.
#>
[CmdletBinding(SupportsShouldProcess = $true)]
param(
    [Parameter(Mandatory)]
    [ValidateNotNullOrEmpty()]
    [string]$CandidatePath,

    [Parameter()]
    [ValidateNotNullOrEmpty()]
    [string]$Path = (Join-Path (Split-Path -Parent $PSScriptRoot) 'assets/sources.json'),

    [Parameter()]
    [ValidateNotNullOrEmpty()]
    [string]$SourceBundlePath,

    [Parameter()]
    [switch]$Force
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

function Get-CandidateAsset {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [object[]]$Asset,

        [Parameter(Mandatory)]
        [string]$RuntimeIdentifier,

        [Parameter(Mandatory)]
        [string]$License
    )

    $selectedAssets = @($Asset | Where-Object {
            $_.RuntimeIdentifier -eq $RuntimeIdentifier -and $_.License -eq $License
        })
    if ($selectedAssets.Count -ne 1) {
        throw "Expected one $License asset for '$RuntimeIdentifier', actual $($selectedAssets.Count)."
    }
    return $selectedAssets[0]
}

function ConvertTo-ManifestArtifact {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [object]$CandidateAsset,

        [Parameter(Mandatory)]
        [string[]]$NativePath
    )

    $extractRoot = $CandidateAsset.Name -replace '\.tar\.xz$' -replace '\.zip$'
    return [ordered]@{
        archive     = $CandidateAsset.Name
        url         = $CandidateAsset.Url
        assetId     = $CandidateAsset.AssetId
        sha256      = $CandidateAsset.Sha256
        extractRoot = $extractRoot
        licenseFile = 'LICENSE.txt'
        nativePaths = $NativePath
    }
}

if (-not (Test-Path -LiteralPath $CandidatePath -PathType Leaf)) {
    throw "Candidate report does not exist: '$CandidatePath'."
}
$candidate = Get-Content -LiteralPath $CandidatePath -Raw | ConvertFrom-Json
if ($candidate.Status -ne 'Ready') {
    throw "Candidate report status must be 'Ready', actual '$($candidate.Status)'."
}
if ($candidate.FFmpegCommit -notmatch '^[0-9a-fA-F]{40}$' -or $candidate.BtbNCommit -notmatch '^[0-9a-fA-F]{40}$') {
    throw 'Candidate report must contain full 40-character FFmpeg and BtbN commit SHAs.'
}

$sourceBundle = $null
if (-not [string]::IsNullOrWhiteSpace($SourceBundlePath)) {
    if (-not (Test-Path -LiteralPath $SourceBundlePath -PathType Leaf)) {
        throw "Source evidence bundle does not exist: '$SourceBundlePath'."
    }
    $sourceBundleFile = Get-Item -LiteralPath $SourceBundlePath
    $sourceBundle = [ordered]@{
        fileName = $sourceBundleFile.Name
        sha256   = (Get-FileHash -LiteralPath $sourceBundleFile.FullName -Algorithm SHA256).Hash.ToLowerInvariant()
    }
}

if ((Test-Path -LiteralPath $Path) -and -not $Force.IsPresent) {
    throw "Manifest already exists: '$Path'. Use -Force to replace it."
}
if (-not $PSCmdlet.ShouldProcess($Path, "Select BtbN release '$($candidate.ReleaseTag)'")) {
    return
}

$releaseBaseUrl = "https://github.com/BtbN/FFmpeg-Builds/releases/download/$($candidate.ReleaseTag)/"
$manifest = [ordered]@{
    version        = $candidate.FFmpegAbi
    source         = 'BtbN/FFmpeg-Builds'
    releaseUrl     = $releaseBaseUrl
    checksumsUrl   = "${releaseBaseUrl}checksums.sha256"
    release        = [ordered]@{
        tag         = $candidate.ReleaseTag
        id          = $candidate.ReleaseId
        publishedAt = $candidate.PublishedAt
        commit      = $candidate.BtbNCommit
    }
    ffmpeg         = [ordered]@{
        repository = 'https://github.com/FFmpeg/FFmpeg'
        commit     = $candidate.FFmpegCommit
    }
    autoGenVersion = $candidate.FFmpegAutoGen
    sourceBundle   = $sourceBundle
    artifacts      = [ordered]@{}
}

foreach ($runtimeIdentifier in @('linux-x64', 'linux-arm64', 'win-x64', 'win-arm64')) {
    $nativePaths = if ($runtimeIdentifier.StartsWith('linux-', [StringComparison]::Ordinal)) {
        @('lib/*.so', 'lib/*.so.*')
    } else {
        @('bin/*.dll')
    }
    $manifest.artifacts[$runtimeIdentifier] = [ordered]@{
        lgpl = ConvertTo-ManifestArtifact -CandidateAsset (Get-CandidateAsset -Asset $candidate.Assets -RuntimeIdentifier $runtimeIdentifier -License 'lgpl') -NativePath $nativePaths
        gpl  = ConvertTo-ManifestArtifact -CandidateAsset (Get-CandidateAsset -Asset $candidate.Assets -RuntimeIdentifier $runtimeIdentifier -License 'gpl') -NativePath $nativePaths
    }
}

$manifestDirectory = Split-Path -Parent $Path
if (-not [string]::IsNullOrWhiteSpace($manifestDirectory)) {
    $null = New-Item -ItemType Directory -Path $manifestDirectory -Force
}
$manifest | ConvertTo-Json -Depth 8 | Set-Content -LiteralPath $Path

Write-Output ([PSCustomObject]@{
        Status        = 'Updated'
        Path          = [System.IO.Path]::GetFullPath($Path)
        ReleaseTag    = $candidate.ReleaseTag
        FFmpegCommit  = $candidate.FFmpegCommit
        ArtifactCount = @($candidate.Assets).Count
    })