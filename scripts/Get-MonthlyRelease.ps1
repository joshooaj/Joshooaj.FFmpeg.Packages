<#
.SYNOPSIS
Selects and validates a monthly BtbN FFmpeg release candidate.

.DESCRIPTION
Selects the final completed BtbN autobuild in a UTC calendar month, resolves the
latest stable FFmpeg.AutoGen version, validates the expected shared LGPL and GPL
asset matrix, and requires an exact full FFmpeg commit from provenance metadata.
The command is read-only and writes a structured candidate report.

.PARAMETER Month
UTC calendar month to select in YYYY-MM format. Defaults to the previous UTC
calendar month.

.PARAMETER ReleaseDataPath
Optional JSON fixture containing GitHub release objects. When omitted, releases
are queried from the GitHub API.

.PARAMETER AutoGenDataPath
Optional JSON fixture containing the NuGet flat-container version response. When
omitted, versions are queried from NuGet.org.

.PARAMETER ProvenancePath
JSON metadata containing the exact FFmpeg and BtbN commit SHAs. This is required
until BtbN publishes equivalent machine-readable metadata with each release.

.PARAMETER OutputPath
Optional path for the structured JSON candidate report.

.EXAMPLE
./scripts/Get-MonthlyRelease.ps1 -Month 2026-06 -ProvenancePath ./provenance.json

.OUTPUTS
PSCustomObject describing the validated monthly release candidate.

.NOTES
Requires PowerShell 7 or later. This command does not update repository files.
#>
[CmdletBinding()]
param(
    [Parameter()]
    [ValidatePattern('^\d{4}-(0[1-9]|1[0-2])$')]
    [string]$Month,

    [Parameter()]
    [ValidateNotNullOrEmpty()]
    [string]$ReleaseDataPath,

    [Parameter()]
    [ValidateNotNullOrEmpty()]
    [string]$AutoGenDataPath,

    [Parameter()]
    [ValidateNotNullOrEmpty()]
    [string]$ProvenancePath,

    [Parameter()]
    [ValidateNotNullOrEmpty()]
    [string]$OutputPath
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

function Get-PreviousUtcMonth {
    [CmdletBinding()]
    param()

    return [DateTime]::UtcNow.Date.AddDays(1 - [DateTime]::UtcNow.Day).AddMonths(-1).ToString('yyyy-MM')
}

function Get-JsonData {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [string]$Path
    )

    if (-not (Test-Path -LiteralPath $Path -PathType Leaf)) {
        throw "JSON data file does not exist: '$Path'."
    }

    return Get-Content -LiteralPath $Path -Raw | ConvertFrom-Json
}

function Get-BtbNReleaseData {
    [CmdletBinding()]
    param(
        [Parameter()]
        [string]$Path
    )

    if (-not [string]::IsNullOrWhiteSpace($Path)) {
        return @(Get-JsonData -Path $Path)
    }

    $releases = [System.Collections.Generic.List[object]]::new()

    for ($page = 1; ; $page++) {
        $uri = "https://api.github.com/repos/BtbN/FFmpeg-Builds/releases?per_page=100&page=$page"
        $response = @(Invoke-GitHubRequest -Uri $uri)
        foreach ($release in $response) {
            $releases.Add($release)
        }
        if ($response.Count -lt 100) {
            break
        }
    }

    return $releases.ToArray()
}

function Invoke-GitHubRequest {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [uri]$Uri
    )

    $headers = @{
        Accept                 = 'application/vnd.github+json'
        'X-GitHub-Api-Version' = '2022-11-28'
        'User-Agent'           = 'Joshooaj.FFmpeg.Packages-monthly-discovery'
    }
    if (-not [string]::IsNullOrWhiteSpace($env:GITHUB_TOKEN)) {
        $headers.Authorization = "Bearer $($env:GITHUB_TOKEN)"
    }

    return Invoke-RestMethod -Uri $Uri -Headers $headers
}

function Get-AutoGenVersionData {
    [CmdletBinding()]
    param(
        [Parameter()]
        [string]$Path
    )

    if (-not [string]::IsNullOrWhiteSpace($Path)) {
        return Get-JsonData -Path $Path
    }

    return Invoke-RestMethod -Uri 'https://api.nuget.org/v3-flatcontainer/ffmpeg.autogen/index.json'
}

function Get-LatestStableVersion {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [object[]]$Version
    )

    $stableVersions = @($Version |
            Where-Object { $_ -match '^\d+\.\d+\.\d+(?:\.\d+)?$' } |
            ForEach-Object { [version]$_ } |
            Sort-Object -Descending)

    if ($stableVersions.Count -eq 0) {
        throw 'No stable FFmpeg.AutoGen versions were returned by NuGet.'
    }

    return $stableVersions[0]
}

function Get-MonthlyReleaseCandidate {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [object[]]$Release,

        [Parameter(Mandatory)]
        [string]$CalendarMonth
    )

    $tagPattern = '^autobuild-(?<timestamp>\d{4}-\d{2}-\d{2}-\d{2}-\d{2})$'
    $candidates = foreach ($item in $Release) {
        if ($item.draft -eq $true -or $item.prerelease -eq $true -or $item.tag_name -notmatch $tagPattern) {
            continue
        }

        $timestamp = [DateTime]::ParseExact(
            $Matches.timestamp,
            'yyyy-MM-dd-HH-mm',
            [Globalization.CultureInfo]::InvariantCulture,
            [Globalization.DateTimeStyles]::AssumeUniversal -bor [Globalization.DateTimeStyles]::AdjustToUniversal
        )
        if ($timestamp.ToString('yyyy-MM') -ne $CalendarMonth) {
            continue
        }

        [PSCustomObject]@{
            Release   = $item
            Timestamp = $timestamp
        }
    }

    $selected = $candidates | Sort-Object -Property Timestamp -Descending | Select-Object -First 1
    if ($null -eq $selected) {
        throw "No completed BtbN autobuild release was found for UTC month '$CalendarMonth'."
    }

    return $selected
}

function Get-ExpectedAssetMatrix {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [string]$AbiVersion
    )

    $targets = [ordered]@{
        'linux-x64'   = @{ BtbN = 'linux64'; Extension = 'tar\.xz' }
        'linux-arm64' = @{ BtbN = 'linuxarm64'; Extension = 'tar\.xz' }
        'win-x64'     = @{ BtbN = 'win64'; Extension = 'zip' }
        'win-arm64'   = @{ BtbN = 'winarm64'; Extension = 'zip' }
    }

    foreach ($runtimeIdentifier in $targets.Keys) {
        foreach ($license in @('lgpl', 'gpl')) {
            [PSCustomObject]@{
                RuntimeIdentifier = $runtimeIdentifier
                License           = $license
                Pattern           = "^ffmpeg-.+-$($targets[$runtimeIdentifier].BtbN)-$license-shared-$([regex]::Escape($AbiVersion))\.$($targets[$runtimeIdentifier].Extension)$"
            }
        }
    }
}

function Resolve-AssetMatrix {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [object[]]$Asset,

        [Parameter(Mandatory)]
        [string]$AbiVersion
    )

    $resolved = [System.Collections.Generic.List[object]]::new()
    foreach ($expected in Get-ExpectedAssetMatrix -AbiVersion $AbiVersion) {
        $matchingAssets = @($Asset | Where-Object { [regex]::IsMatch([string]$_.name, $expected.Pattern) })
        if ($matchingAssets.Count -ne 1) {
            throw "Expected exactly one $($expected.License.ToUpperInvariant()) shared asset for '$($expected.RuntimeIdentifier)' and FFmpeg $AbiVersion, but found $($matchingAssets.Count)."
        }

        $selectedAsset = $matchingAssets[0]
        $digestMatch = [regex]::Match($selectedAsset.digest, '^sha256:(?<sha256>[0-9a-fA-F]{64})$')
        if (-not $digestMatch.Success) {
            throw "Asset '$($selectedAsset.name)' does not provide a valid GitHub SHA-256 digest."
        }

        $resolved.Add([PSCustomObject]@{
                RuntimeIdentifier = $expected.RuntimeIdentifier
                License           = $expected.License
                Name              = $selectedAsset.name
                AssetId           = $selectedAsset.id
                Url               = $selectedAsset.browser_download_url
                Sha256            = $digestMatch.Groups['sha256'].Value.ToLowerInvariant()
            })
    }

    return $resolved.ToArray()
}

function Write-JsonReport {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [object]$InputObject,

        [Parameter()]
        [string]$Path
    )

    if ([string]::IsNullOrWhiteSpace($Path)) {
        return
    }

    $outputDirectory = Split-Path -Parent $Path
    if (-not [string]::IsNullOrWhiteSpace($outputDirectory)) {
        $null = New-Item -ItemType Directory -Path $outputDirectory -Force
    }
    $InputObject | ConvertTo-Json -Depth 6 | Set-Content -LiteralPath $Path
}

function Get-OnlineProvenance {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [string]$ReleaseTag,

        [Parameter(Mandatory)]
        [object[]]$Asset
    )

    $shortCommits = @($Asset.Name |
            ForEach-Object {
                $commitMatch = [regex]::Match($_, '-g(?<commit>[0-9a-fA-F]{7,40})-')
                if ($commitMatch.Success) {
                    $commitMatch.Groups['commit'].Value.ToLowerInvariant()
                }
            } |
            Sort-Object -Unique)
    if ($shortCommits.Count -ne 1) {
        throw "ExactFfmpegRevisionUnavailable: expected all selected assets to identify one FFmpeg git commit, but found $($shortCommits.Count)."
    }

    $ffmpegCommitData = Invoke-GitHubRequest -Uri "https://api.github.com/repos/FFmpeg/FFmpeg/commits/$($shortCommits[0])"
    $btbNCommitData = Invoke-GitHubRequest -Uri "https://api.github.com/repos/BtbN/FFmpeg-Builds/commits/$ReleaseTag"
    if ($ffmpegCommitData.sha -notmatch '^[0-9a-fA-F]{40}$' -or -not $ffmpegCommitData.sha.StartsWith($shortCommits[0], [StringComparison]::OrdinalIgnoreCase)) {
        throw "ExactFfmpegRevisionUnavailable: GitHub did not resolve FFmpeg revision '$($shortCommits[0])' to a matching full commit SHA."
    }
    if ($btbNCommitData.sha -notmatch '^[0-9a-fA-F]{40}$') {
        throw "GitHub did not resolve BtbN release tag '$ReleaseTag' to a full commit SHA."
    }

    return [PSCustomObject]@{
        releaseTag   = $ReleaseTag
        ffmpegCommit = $ffmpegCommitData.sha
        btbNCommit   = $btbNCommitData.sha
    }
}

$selectedMonth = if ([string]::IsNullOrWhiteSpace($Month)) { Get-PreviousUtcMonth } else { $Month }
$releaseData = Get-BtbNReleaseData -Path $ReleaseDataPath
$autoGenData = Get-AutoGenVersionData -Path $AutoGenDataPath
$autoGenVersion = Get-LatestStableVersion -Version @($autoGenData.versions)
$abiVersion = "$($autoGenVersion.Major).$($autoGenVersion.Minor)"
$candidate = Get-MonthlyReleaseCandidate -Release $releaseData -CalendarMonth $selectedMonth
$assets = Resolve-AssetMatrix -Asset @($candidate.Release.assets) -AbiVersion $abiVersion

$provenance = if ([string]::IsNullOrWhiteSpace($ProvenancePath)) {
    try {
        Get-OnlineProvenance -ReleaseTag $candidate.Release.tag_name -Asset $assets
    } catch {
        Write-JsonReport -Path $OutputPath -InputObject ([PSCustomObject]@{
                Status         = 'Blocked'
                Code           = 'ExactFfmpegRevisionUnavailable'
                Message        = $_.Exception.Message
                Month          = $selectedMonth
                ReleaseTag     = $candidate.Release.tag_name
                ReleaseId      = $candidate.Release.id
                PublishedAt    = $candidate.Release.published_at
                FFmpegAutoGen  = $autoGenVersion.ToString()
                FFmpegAbi      = $abiVersion
                Assets         = $assets
            })
        throw
    }
} else {
    Get-JsonData -Path $ProvenancePath
}
if ($provenance.releaseTag -ne $candidate.Release.tag_name) {
    throw "Provenance release tag '$($provenance.releaseTag)' does not match selected release '$($candidate.Release.tag_name)'."
}
if ($provenance.ffmpegCommit -notmatch '^[0-9a-fA-F]{40}$') {
    throw 'ExactFfmpegRevisionUnavailable: provenance metadata must contain a full 40-character FFmpeg commit SHA.'
}
if ($provenance.btbNCommit -notmatch '^[0-9a-fA-F]{40}$') {
    throw 'Provenance metadata must contain a full 40-character BtbN commit SHA.'
}

$result = [PSCustomObject]@{
    Status            = 'Ready'
    Month             = $selectedMonth
    ReleaseTag        = $candidate.Release.tag_name
    ReleaseId         = $candidate.Release.id
    PublishedAt       = $candidate.Release.published_at
    FFmpegAutoGen     = $autoGenVersion.ToString()
    FFmpegAbi         = $abiVersion
    FFmpegCommit      = $provenance.ffmpegCommit.ToLowerInvariant()
    BtbNCommit        = $provenance.btbNCommit.ToLowerInvariant()
    Assets            = $assets
}

Write-JsonReport -InputObject $result -Path $OutputPath

Write-Output $result