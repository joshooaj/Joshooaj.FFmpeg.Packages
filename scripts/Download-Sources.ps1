<#
.SYNOPSIS
Downloads and stages the FFmpeg native libraries used by the RID packages.

.DESCRIPTION
Reads assets/sources.json, verifies every archive checksum, and stages native
libraries in the corresponding RID-specific package. The FFmpeg source version
must match the major and minor version of the centrally referenced
FFmpeg.AutoGen package.

On Linux, only the ABI-major SONAME expected by FFmpeg.AutoGen and by dependent
FFmpeg libraries is staged. This avoids packaging the unversioned and fully
versioned aliases as duplicate files when NuGet dereferences symbolic links.

.PARAMETER Rid
One or more runtime identifiers to process. All supported RIDs are processed by
default.

.PARAMETER Bundle
One or more license bundles to process. LGPL and GPL are processed by default.

.PARAMETER SourcesPath
Path to the source manifest. Defaults to assets/sources.json.

.PARAMETER Force
Downloads archives again instead of using valid cached copies.

.PARAMETER SkipSource
Skips the FFmpeg source acquisition and staging phase.

.EXAMPLE
./scripts/Download-Sources.ps1

.EXAMPLE
./scripts/Download-Sources.ps1 -Rid linux-x64 -Bundle LGPL -Force

.EXAMPLE
./scripts/Download-Sources.ps1 -SkipSource

.OUTPUTS
None.

.NOTES
Requires PowerShell 7.0 or later and tar when processing .tar.xz archives.
#>
[CmdletBinding(SupportsShouldProcess = $true)]
param(
    [Parameter()]
    [ValidateSet('linux-x64', 'linux-arm64', 'win-x64', 'win-arm64')]
    [string[]]$Rid = @('linux-x64', 'linux-arm64', 'win-x64', 'win-arm64'),

    [Parameter()]
    [ValidateSet('LGPL', 'GPL')]
    [string[]]$Bundle = @('LGPL', 'GPL'),

    [Parameter()]
    [ValidateNotNullOrEmpty()]
    [string]$SourcesPath = (Join-Path (Split-Path -Parent $PSScriptRoot) 'assets/sources.json'),

    [Parameter()]
    [switch]$Force,

    [Parameter()]
    [switch]$SkipSource
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$repoRoot = Split-Path -Parent $PSScriptRoot
$packagesPath = Join-Path $repoRoot 'Directory.Packages.props'
$cachePath = Join-Path $repoRoot '.cache/ffmpeg'
$outputPath = Join-Path $repoRoot 'src'
$sourceOutputPath = Join-Path $repoRoot 'assets/ffmpeg-src'

function Get-AutoGenVersion {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [string]$Path
    )

    [xml]$packages = Get-Content -LiteralPath $Path -Raw
    $packageVersion = $packages.Project.ItemGroup.PackageVersion |
        Where-Object { $_.Include -eq 'FFmpeg.AutoGen' } |
        Select-Object -First 1

    if ($null -eq $packageVersion -or [string]::IsNullOrWhiteSpace($packageVersion.Version)) {
        throw "FFmpeg.AutoGen does not have a central version in '$Path'."
    }

    return [version]($packageVersion.Version -replace '^[^\d]*' -replace '[^\d]*$')
}

function Get-Artifact {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [pscustomobject]$Sources,

        [Parameter(Mandatory)]
        [string]$RuntimeIdentifier,

        [Parameter(Mandatory)]
        [string]$LicenseBundle
    )

    $ridProperty = $Sources.artifacts.PSObject.Properties[$RuntimeIdentifier]
    if ($null -eq $ridProperty) {
        throw "No source artifact is defined for RID '$RuntimeIdentifier'."
    }

    $bundleProperty = $ridProperty.Value.PSObject.Properties[$LicenseBundle.ToLowerInvariant()]
    if ($null -eq $bundleProperty) {
        throw "No $LicenseBundle source artifact is defined for RID '$RuntimeIdentifier'."
    }

    return $bundleProperty.Value
}

function Save-VerifiedArchive {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [uri]$Uri,

        [Parameter(Mandatory)]
        [string]$Path,

        [Parameter(Mandatory)]
        [ValidatePattern('^[0-9a-fA-F]{64}$')]
        [string]$Sha256,

        [Parameter()]
        [switch]$ForceDownload
    )

    if ($ForceDownload.IsPresent -and (Test-Path -LiteralPath $Path)) {
        Remove-Item -LiteralPath $Path -Force
    }

    if (-not (Test-Path -LiteralPath $Path)) {
        Write-Verbose "Downloading '$Uri'."
        Invoke-WebRequest -Uri $Uri -OutFile $Path
    } else {
        Write-Verbose "Using cached archive '$Path'."
    }

    $actualSha256 = (Get-FileHash -LiteralPath $Path -Algorithm SHA256).Hash
    if ($actualSha256 -ne $Sha256) {
        Remove-Item -LiteralPath $Path -Force
        throw "Checksum mismatch for '$Path'. Expected $Sha256, actual $actualSha256. The invalid cached file was removed."
    }
}

function Expand-FFmpegArchive {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [string]$ArchivePath,

        [Parameter(Mandatory)]
        [string]$DestinationPath
    )

    if (Test-Path -LiteralPath $DestinationPath) {
        Remove-Item -LiteralPath $DestinationPath -Recurse -Force
    }
    $null = New-Item -ItemType Directory -Path $DestinationPath -Force

    if ($ArchivePath.EndsWith('.zip', [System.StringComparison]::OrdinalIgnoreCase)) {
        Expand-Archive -LiteralPath $ArchivePath -DestinationPath $DestinationPath -Force
        return
    }

    if ($ArchivePath.EndsWith('.tar.xz', [System.StringComparison]::OrdinalIgnoreCase)) {
        & tar -xJf $ArchivePath -C $DestinationPath
        if ($LASTEXITCODE -ne 0) {
            throw "tar failed to extract '$ArchivePath' with exit code $LASTEXITCODE."
        }
        return
    }

    throw "Unsupported archive format: '$ArchivePath'."
}

function Copy-NativeLibrary {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [string]$ExtractedRoot,

        [Parameter(Mandatory)]
        [string]$RuntimeIdentifier,

        [Parameter(Mandatory)]
        [string[]]$NativePath,

        [Parameter(Mandatory)]
        [string]$DestinationPath
    )

    $null = New-Item -ItemType Directory -Path $DestinationPath -Force

    if ($RuntimeIdentifier.StartsWith('linux-', [System.StringComparison]::Ordinal)) {
        $libraryPath = Join-Path $ExtractedRoot 'lib'
        $libraries = Get-ChildItem -LiteralPath $libraryPath -File |
            Where-Object { $_.Name -match '^lib.+\.so\.(?<major>\d+)\.\d+\.\d+$' }

        foreach ($library in $libraries) {
            if ($library.Name -notmatch '^(?<baseName>lib.+\.so)\.(?<major>\d+)\.\d+\.\d+$') {
                continue
            }
            $soname = "$($Matches.baseName).$($Matches.major)"
            Copy-Item -LiteralPath $library.FullName -Destination (Join-Path $DestinationPath $soname) -Force
        }
    } else {
        foreach ($pathPattern in $NativePath) {
            $relativeDirectory = Split-Path -Parent $pathPattern
            $filter = Split-Path -Leaf $pathPattern
            $sourceDirectory = Join-Path $ExtractedRoot $relativeDirectory
            Get-ChildItem -LiteralPath $sourceDirectory -Filter $filter -File |
                Copy-Item -Destination $DestinationPath -Force
        }
    }

    if (-not (Get-ChildItem -LiteralPath $DestinationPath -File | Select-Object -First 1)) {
        throw "No native libraries were staged in '$DestinationPath'."
    }
}

function Test-GitAvailable {
    [CmdletBinding()]
    param()

    $git = Get-Command 'git' -ErrorAction SilentlyContinue
    if ($null -eq $git) {
        throw "git is not available on PATH. FFmpeg source acquisition requires git."
    }

    return $git.Source
}

function Save-FFmpegSource {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [string]$Commit,

        [Parameter(Mandatory)]
        [string]$Repository,

        [Parameter(Mandatory)]
        [string]$Sha256,

        [Parameter(Mandatory)]
        [string]$FFmpegVersion,

        [Parameter(Mandatory)]
        [string]$DestinationPath,

        [Parameter()]
        [switch]$ForceDownload
    )

    $shortCommit = $Commit.Substring(0, 7)
    $fileName = "ffmpeg-$FFmpegVersion-$shortCommit-src.tar.gz"
    $archivePath = Join-Path $DestinationPath $fileName

    if ($ForceDownload.IsPresent -and (Test-Path -LiteralPath $archivePath)) {
        Remove-Item -LiteralPath $archivePath -Force
    }

    if (-not (Test-Path -LiteralPath $archivePath)) {
        Write-Verbose "Acquiring FFmpeg source for commit $shortCommit."

        $null = New-Item -ItemType Directory -Path $cachePath -Force
        $clonePath = Join-Path $cachePath "ffmpeg-src-$Commit"

        try {
            if (Test-Path -LiteralPath $clonePath) {
                Remove-Item -LiteralPath $clonePath -Recurse -Force
            }

            & git clone --filter=blob:none --no-checkout $Repository $clonePath
            if ($LASTEXITCODE -ne 0) {
                throw "git clone failed with exit code $LASTEXITCODE."
            }

            Set-Location $clonePath
            & git sparse-checkout init
            & git fetch origin $Commit
            if ($LASTEXITCODE -ne 0) {
                throw "git fetch failed with exit code $LASTEXITCODE."
            }
            & git checkout $Commit
            if ($LASTEXITCODE -ne 0) {
                throw "git checkout failed with exit code $LASTEXITCODE."
            }

            & git archive --format tar.gz --prefix "ffmpeg-$Commit/" -o $archivePath $Commit
            if ($LASTEXITCODE -ne 0) {
                throw "git archive failed with exit code $LASTEXITCODE."
            }
        } finally {
            if (Test-Path -LiteralPath $clonePath) {
                Remove-Item -LiteralPath $clonePath -Recurse -Force
            }
            Set-Location $PSScriptRoot
        }
    } else {
        Write-Verbose "Using cached FFmpeg source archive '$archivePath'."
    }

    $actualSha256 = (Get-FileHash -LiteralPath $archivePath -Algorithm SHA256).Hash
    if ($actualSha256 -ne $Sha256) {
        Remove-Item -LiteralPath $archivePath -Force
        throw "Checksum mismatch for FFmpeg source archive '$archivePath'. Expected $Sha256, actual $actualSha256. The invalid cached file was removed."
    }

    Write-Verbose "FFmpeg source archive verified: $fileName"
    return $fileName
}

$sources = Get-Content -LiteralPath $SourcesPath -Raw | ConvertFrom-Json
$autoGenVersion = Get-AutoGenVersion -Path $packagesPath
$expectedFFmpegVersion = "$($autoGenVersion.Major).$($autoGenVersion.Minor)"

if ($sources.version -ne $expectedFFmpegVersion) {
    throw "sources.json selects FFmpeg '$($sources.version)', but FFmpeg.AutoGen $autoGenVersion requires FFmpeg $expectedFFmpegVersion builds."
}

$null = New-Item -ItemType Directory -Path $cachePath -Force
Write-Verbose "FFmpeg.AutoGen $autoGenVersion selects FFmpeg $expectedFFmpegVersion native builds."

foreach ($runtimeIdentifier in $Rid) {
    foreach ($licenseBundle in $Bundle) {
        $artifact = Get-Artifact -Sources $sources -RuntimeIdentifier $runtimeIdentifier -LicenseBundle $licenseBundle
        if ($artifact.archive -notmatch "^ffmpeg-n$([regex]::Escape($expectedFFmpegVersion))(?:\.|-).+-shared-$([regex]::Escape($expectedFFmpegVersion))\.(?:zip|tar\.xz)$") {
            throw "Artifact '$($artifact.archive)' does not match FFmpeg $expectedFFmpegVersion."
        }

        $packageName = "Joshooaj.FFmpeg.$licenseBundle.$runtimeIdentifier"
        $packagePath = Join-Path $outputPath $packageName
        $nativeDestination = Join-Path $packagePath "runtimes/$runtimeIdentifier/native"
        $archivePath = Join-Path $cachePath $artifact.archive
        $extractPath = Join-Path $cachePath "$($artifact.extractRoot).extracting"
        $archiveUri = if ($artifact.PSObject.Properties['url']) {
            [uri]$artifact.url
        } else {
            [uri]::new([uri]$sources.releaseUrl, $artifact.archive)
        }

        if (-not $PSCmdlet.ShouldProcess("$runtimeIdentifier/$licenseBundle", 'Download, verify, and stage FFmpeg native libraries')) {
            continue
        }

        Write-Verbose "Processing $runtimeIdentifier/$licenseBundle from '$($artifact.archive)'."
        Save-VerifiedArchive -Uri $archiveUri -Path $archivePath -Sha256 $artifact.sha256 -ForceDownload:$Force

        try {
            Expand-FFmpegArchive -ArchivePath $archivePath -DestinationPath $extractPath
            $extractedRoot = Join-Path $extractPath $artifact.extractRoot
            if (-not (Test-Path -LiteralPath $extractedRoot -PathType Container)) {
                throw "Expected extraction root '$extractedRoot' was not found."
            }

            if (Test-Path -LiteralPath $nativeDestination) {
                Remove-Item -LiteralPath $nativeDestination -Recurse -Force
            }
            Copy-NativeLibrary -ExtractedRoot $extractedRoot -RuntimeIdentifier $runtimeIdentifier -NativePath $artifact.nativePaths -DestinationPath $nativeDestination

            $licenseSource = Join-Path $extractedRoot $artifact.licenseFile
            if (-not (Test-Path -LiteralPath $licenseSource -PathType Leaf)) {
                throw "Expected license file '$licenseSource' was not found."
            }
            Copy-Item -LiteralPath $licenseSource -Destination (Join-Path $packagePath 'LICENSE') -Force
        } finally {
            if (Test-Path -LiteralPath $extractPath) {
                Remove-Item -LiteralPath $extractPath -Recurse -Force
            }
        }

        Write-Verbose "Staged $runtimeIdentifier/$licenseBundle in '$nativeDestination'."
    }
}

if (-not $SkipSource.IsPresent) {
    if (-not $PSCmdlet.ShouldProcess('FFmpeg source', 'Acquire, verify, and stage FFmpeg source archives')) {
        return
    }

    Write-Verbose 'Starting FFmpeg source acquisition.'

    $gitPath = Test-GitAvailable
    Write-Verbose "Using git from '$gitPath'."

    $null = New-Item -ItemType Directory -Path $sourceOutputPath -Force

    if ($null -eq $sources.PSObject.Properties['sourceCommits']) {
        throw "sources.json does not define 'sourceCommits'. Run the source schema update first."
    }

    $processedCommits = [System.Collections.Generic.HashSet[string]]::new()
    foreach ($commitEntry in $sources.sourceCommits.PSObject.Properties) {
        $commit = $commitEntry.Name
        $sourceUrl = $commitEntry.Value.url
        $sourceSha256 = $commitEntry.Value.sha256

        if (-not $processedCommits.Add($commit)) {
            continue
        }

        $fileName = Save-FFmpegSource -Commit $commit -Repository $sources.ffmpeg.repository -Sha256 $sourceSha256 -FFmpegVersion $sources.version -DestinationPath $sourceOutputPath -ForceDownload:$Force
    }

    Write-Verbose "FFmpeg source acquisition complete. Archives staged in '$sourceOutputPath'."
}
