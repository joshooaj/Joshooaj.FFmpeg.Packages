<#
.SYNOPSIS
Creates a source and provenance evidence bundle for a monthly FFmpeg candidate.

.DESCRIPTION
Downloads exact source snapshots for the FFmpeg and BtbN commits recorded by
Get-MonthlyRelease.ps1, validates their archive paths and roots, records hashes,
and creates a ZIP bundle containing both snapshots and a provenance inventory.

The result is evidence that helps package consumers preserve source provenance.
It is not a legal compliance guarantee and does not claim to contain every source
or tool required to reproduce the BtbN binaries.

.PARAMETER CandidatePath
Path to a ready JSON candidate report produced by Get-MonthlyRelease.ps1.

.PARAMETER OutputPath
Directory in which to create the source evidence bundle. Defaults to
artifacts/source-bundles under the repository root.

.PARAMETER FFmpegArchivePath
Optional local FFmpeg source archive used instead of downloading from GitHub.
Intended for deterministic tests and offline operation.

.PARAMETER BtbNArchivePath
Optional local BtbN source archive used instead of downloading from GitHub.
Intended for deterministic tests and offline operation.

.PARAMETER Force
Replaces an existing bundle with the same identity.

.EXAMPLE
./scripts/New-FFmpegSourceBundle.ps1 -CandidatePath ./artifacts/monthly-candidate.json

.OUTPUTS
PSCustomObject describing the generated bundle and its SHA-256 value.

.NOTES
Requires PowerShell 7 or later and tar.
#>
[CmdletBinding(SupportsShouldProcess = $true)]
param(
    [Parameter(Mandatory)]
    [ValidateNotNullOrEmpty()]
    [string]$CandidatePath,

    [Parameter()]
    [ValidateNotNullOrEmpty()]
    [string]$OutputPath = (Join-Path (Split-Path -Parent $PSScriptRoot) 'artifacts/source-bundles'),

    [Parameter()]
    [ValidateNotNullOrEmpty()]
    [string]$FFmpegArchivePath,

    [Parameter()]
    [ValidateNotNullOrEmpty()]
    [string]$BtbNArchivePath,

    [Parameter()]
    [switch]$Force
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

function Copy-OrDownloadArchive {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [uri]$Uri,

        [Parameter()]
        [string]$SourcePath,

        [Parameter(Mandatory)]
        [string]$DestinationPath
    )

    if ([string]::IsNullOrWhiteSpace($SourcePath)) {
        Invoke-WebRequest -Uri $Uri -OutFile $DestinationPath
        return
    }

    if (-not (Test-Path -LiteralPath $SourcePath -PathType Leaf)) {
        throw "Source archive does not exist: '$SourcePath'."
    }
    Copy-Item -LiteralPath $SourcePath -Destination $DestinationPath
}

function Test-SourceArchive {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [string]$Path,

        [Parameter(Mandatory)]
        [string]$ExpectedRoot
    )

    $entries = @(& tar -tzf $Path)
    if ($LASTEXITCODE -ne 0) {
        throw "tar could not read source archive '$Path'."
    }
    if ($entries.Count -eq 0) {
        throw "Source archive '$Path' is empty."
    }

    foreach ($entry in $entries) {
        if ([string]::IsNullOrWhiteSpace($entry) -or
            $entry.StartsWith('/', [StringComparison]::Ordinal) -or
            $entry.StartsWith('\', [StringComparison]::Ordinal) -or
            $entry -match '^[A-Za-z]:' -or
            @($entry -split '[\\/]' | Where-Object { $_ -eq '..' }).Count -gt 0) {
            throw "Source archive '$Path' contains unsafe entry '$entry'."
        }
        if ($entry -ne $ExpectedRoot -and -not $entry.StartsWith("$ExpectedRoot/", [StringComparison]::Ordinal)) {
            throw "Source archive '$Path' contains entry '$entry' outside expected root '$ExpectedRoot'."
        }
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
if (@($candidate.Assets).Count -ne 8) {
    throw "Candidate report must contain eight binary assets, actual $(@($candidate.Assets).Count)."
}

$ffmpegCommit = $candidate.FFmpegCommit.ToLowerInvariant()
$btbNCommit = $candidate.BtbNCommit.ToLowerInvariant()
$bundleIdentity = "ffmpeg-$($candidate.FFmpegAbi)-$($ffmpegCommit.Substring(0, 12))-$($candidate.ReleaseTag)"
$bundlePath = Join-Path $OutputPath "$bundleIdentity.zip"
$workingPath = Join-Path $OutputPath "$bundleIdentity.working"

if ((Test-Path -LiteralPath $bundlePath) -and -not $Force.IsPresent) {
    throw "Bundle already exists: '$bundlePath'. Use -Force to replace it."
}
if (-not $PSCmdlet.ShouldProcess($bundlePath, 'Create FFmpeg source provenance bundle')) {
    return
}

$null = New-Item -ItemType Directory -Path $OutputPath -Force
if (Test-Path -LiteralPath $workingPath) {
    Remove-Item -LiteralPath $workingPath -Recurse -Force
}
$null = New-Item -ItemType Directory -Path $workingPath

$ffmpegFileName = "FFmpeg-$ffmpegCommit.tar.gz"
$btbNFileName = "FFmpeg-Builds-$btbNCommit.tar.gz"
$ffmpegDestination = Join-Path $workingPath $ffmpegFileName
$btbNDestination = Join-Path $workingPath $btbNFileName
$ffmpegUri = [uri]"https://codeload.github.com/FFmpeg/FFmpeg/tar.gz/$ffmpegCommit"
$btbNUri = [uri]"https://codeload.github.com/BtbN/FFmpeg-Builds/tar.gz/$btbNCommit"

try {
    Copy-OrDownloadArchive -Uri $ffmpegUri -SourcePath $FFmpegArchivePath -DestinationPath $ffmpegDestination
    Copy-OrDownloadArchive -Uri $btbNUri -SourcePath $BtbNArchivePath -DestinationPath $btbNDestination
    Test-SourceArchive -Path $ffmpegDestination -ExpectedRoot "FFmpeg-$ffmpegCommit"
    Test-SourceArchive -Path $btbNDestination -ExpectedRoot "FFmpeg-Builds-$btbNCommit"

    $ffmpegSha256 = (Get-FileHash -LiteralPath $ffmpegDestination -Algorithm SHA256).Hash.ToLowerInvariant()
    $btbNSha256 = (Get-FileHash -LiteralPath $btbNDestination -Algorithm SHA256).Hash.ToLowerInvariant()
    $inventory = [ordered]@{
        SchemaVersion = 1
        Status        = 'EvidenceOnly'
        Notice        = 'This bundle preserves source provenance evidence. It is not legal advice, a compliance guarantee, or a claim that the included material is sufficient to reproduce the binaries.'
        Release       = [ordered]@{
            Month       = $candidate.Month
            Tag         = $candidate.ReleaseTag
            Id          = $candidate.ReleaseId
            PublishedAt = $candidate.PublishedAt
        }
        Versions      = [ordered]@{
            FFmpegAutoGen = $candidate.FFmpegAutoGen
            FFmpegAbi     = $candidate.FFmpegAbi
        }
        Sources       = @(
            [ordered]@{
                Repository = 'https://github.com/FFmpeg/FFmpeg'
                Commit    = $ffmpegCommit
                Archive   = $ffmpegFileName
                Uri       = $ffmpegUri.AbsoluteUri
                Sha256    = $ffmpegSha256
            },
            [ordered]@{
                Repository = 'https://github.com/BtbN/FFmpeg-Builds'
                Commit    = $btbNCommit
                Archive   = $btbNFileName
                Uri       = $btbNUri.AbsoluteUri
                Sha256    = $btbNSha256
            }
        )
        BinaryAssets = @($candidate.Assets)
        MissingEvidence = @(
            'External dependency source archives and revisions used by BtbN',
            'Build logs and generated configure output',
            'Compiler, linker, SDK, container image, and toolchain identities'
        )
    }
    $inventory | ConvertTo-Json -Depth 8 | Set-Content -LiteralPath (Join-Path $workingPath 'provenance.json')

    @"
FFmpeg source provenance evidence

This archive contains exact FFmpeg and BtbN repository snapshots identified by
the immutable monthly BtbN build filenames and release tag. See provenance.json
for commit IDs, source archive hashes, and binary asset mappings.

This material is provided to make source preservation easier. It is not legal
advice, a compliance guarantee, or a claim that these files alone are sufficient
to satisfy LGPL, GPL, or third-party license obligations or reproduce the builds.
"@ | Set-Content -LiteralPath (Join-Path $workingPath 'README.txt')

    if (Test-Path -LiteralPath $bundlePath) {
        Remove-Item -LiteralPath $bundlePath -Force
    }
    Compress-Archive -Path (Join-Path $workingPath '*') -DestinationPath $bundlePath -CompressionLevel Optimal
    $bundleSha256 = (Get-FileHash -LiteralPath $bundlePath -Algorithm SHA256).Hash.ToLowerInvariant()

    Write-Output ([PSCustomObject]@{
            Status       = 'Created'
            Bundle       = $bundlePath
            Sha256       = $bundleSha256
            FFmpegCommit = $ffmpegCommit
            BtbNCommit   = $btbNCommit
            AssetCount   = @($candidate.Assets).Count
        })
} finally {
    if (Test-Path -LiteralPath $workingPath) {
        Remove-Item -LiteralPath $workingPath -Recurse -Force
    }
}