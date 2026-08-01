<#[
.SYNOPSIS
Validates Joshooaj.FFmpeg.Packages NuGet package metadata, dependencies, and archive layout.

.DESCRIPTION
Derives the expected package graph from the checked-in projects and central package
versions, then inspects freshly packed .nupkg files as ZIP archives and parses their
.nuspec files as XML. The command exits with a nonzero status when validation fails.

.PARAMETER PackagePath
Directory containing the non-symbol .nupkg files to validate.

.PARAMETER RepositoryPath
Repository root containing Directory.Build.props, Directory.Packages.props, and src.

.PARAMETER JsonReportPath
Optional path for a machine-readable JSON validation report.

.PARAMETER Strict
Treat validation warnings as failures.

.EXAMPLE
pwsh ./scripts/Test-NuGetPackages.ps1 -PackagePath ./artifacts -Strict

.OUTPUTS
Validation result objects are written as a formatted table and optionally as JSON.

.NOTES
Requires PowerShell 7 or later.
#>
[CmdletBinding()]
param(
    [Parameter()]
    [ValidateNotNullOrEmpty()]
    [string]$PackagePath = (Join-Path -Path $PSScriptRoot -ChildPath '../artifacts'),

    [Parameter()]
    [ValidateNotNullOrEmpty()]
    [string]$RepositoryPath = (Join-Path -Path $PSScriptRoot -ChildPath '..'),

    [Parameter()]
    [ValidateNotNullOrEmpty()]
    [string]$JsonReportPath,

    [Parameter()]
    [switch]$Strict
)

Set-StrictMode -Version 3.0
$ErrorActionPreference = 'Stop'

function Add-Finding {
    param(
        [Parameter(Mandatory)]
        [AllowEmptyCollection()]
        [System.Collections.Generic.List[object]]$Finding,

        [Parameter(Mandatory)]
        [ValidateSet('Error', 'Warning')]
        [string]$Severity,

        [Parameter(Mandatory)]
        [string]$PackageId,

        [Parameter(Mandatory)]
        [string]$Message
    )

    $Finding.Add([PSCustomObject]@{
            Severity = $Severity
            Package  = $PackageId
            Message  = $Message
        })
}

function Get-XmlValue {
    param(
        [Parameter(Mandatory)]
        [xml]$Document,

        [Parameter(Mandatory)]
        [string]$XPath
    )

    $node = $Document.SelectSingleNode($XPath)
    if ($null -eq $node) {
        return $null
    }

    return $node.InnerText
}

function Get-ExpectedArchivePath {
    param(
        [Parameter(Mandatory)]
        [System.Xml.XmlElement]$Item
    )

    $include = $Item.GetAttribute('Include')
    $rawPackagePath = $Item.GetAttribute('PackagePath').Replace('\\', '/')
    $packagePath = $rawPackagePath.Trim('/')
    $fileName = [System.IO.Path]::GetFileName($include.Replace('\\', '/'))

    if ([string]::IsNullOrWhiteSpace($packagePath)) {
        return $fileName
    }

    # PackagePath can be a folder (common case) or an explicit destination file path.
    $packagePathLeaf = [System.IO.Path]::GetFileName($packagePath)
    $isExplicitFilePath =
        -not [string]::IsNullOrWhiteSpace($packagePathLeaf) -and
        $packagePathLeaf.Contains('.') -and
        -not $rawPackagePath.EndsWith('/')

    if ($isExplicitFilePath) {
        return $packagePath
    }

    return "$packagePath/$fileName"
}

$repositoryRoot = [System.IO.Path]::GetFullPath($RepositoryPath)
$packageRoot = [System.IO.Path]::GetFullPath($PackagePath)

if (-not (Test-Path -LiteralPath $packageRoot -PathType Container)) {
    throw "Package directory does not exist: $packageRoot"
}

[xml]$buildProperties = Get-Content -LiteralPath (Join-Path $repositoryRoot 'Directory.Build.props') -Raw
[xml]$packageProperties = Get-Content -LiteralPath (Join-Path $repositoryRoot 'Directory.Packages.props') -Raw
$familyVersion = Get-XmlValue -Document $buildProperties -XPath '/Project/PropertyGroup/Version'

$centralVersions = @{}
foreach ($packageVersion in $packageProperties.SelectNodes('/Project/ItemGroup/PackageVersion')) {
    $centralVersions[$packageVersion.Include] = $packageVersion.Version
}

$projectById = @{}
$projectFiles = Get-ChildItem -LiteralPath (Join-Path $repositoryRoot 'src') -Filter '*.csproj' -File -Recurse
foreach ($projectFile in $projectFiles) {
    [xml]$project = Get-Content -LiteralPath $projectFile.FullName -Raw
    $packageId = Get-XmlValue -Document $project -XPath '/Project/PropertyGroup/PackageId'
    if ([string]::IsNullOrWhiteSpace($packageId)) {
        continue
    }

    $dependencies = [System.Collections.Generic.List[string]]::new()
    foreach ($packageReference in $project.SelectNodes('/Project/ItemGroup/PackageReference')) {
        $dependencies.Add($packageReference.Include)
    }
    foreach ($projectReference in $project.SelectNodes('/Project/ItemGroup/ProjectReference')) {
        $referencedPath = [System.IO.Path]::GetFullPath((Join-Path $projectFile.DirectoryName $projectReference.Include))
        if (-not (Test-Path -LiteralPath $referencedPath -PathType Leaf)) {
            throw "Project reference does not exist: '$referencedPath'."
        }
        [xml]$referencedProject = Get-Content -LiteralPath $referencedPath -Raw
        $referencedPackageId = Get-XmlValue -Document $referencedProject -XPath '/Project/PropertyGroup/PackageId'
        if ([string]::IsNullOrWhiteSpace($referencedPackageId)) {
            throw "Project reference '$referencedPath' does not define PackageId."
        }
        $dependencies.Add($referencedPackageId)
    }

    $projectById[$packageId] = [PSCustomObject]@{
        Id          = $packageId
        Path        = $projectFile.FullName
        Document    = $project
        License     = Get-XmlValue -Document $project -XPath '/Project/PropertyGroup/PackageLicenseExpression'
        Readme      = Get-XmlValue -Document $project -XPath '/Project/PropertyGroup/PackageReadmeFile'
        Repository  = Get-XmlValue -Document $project -XPath '/Project/PropertyGroup/RepositoryUrl'
        Dependencies = $dependencies.ToArray()
        PackedItems = @($project.SelectNodes('/Project/ItemGroup/None[@Pack="true"]'))
    }
}

$findings = [System.Collections.Generic.List[object]]::new()
$results = [System.Collections.Generic.List[object]]::new()
$archives = @(Get-ChildItem -LiteralPath $packageRoot -Filter '*.nupkg' -File |
        Where-Object { $_.Name -notlike '*.symbols.nupkg' })

if ($archives.Count -ne $projectById.Count) {
    Add-Finding -Finding $findings -Severity Error -PackageId '<package-set>' -Message "Expected $($projectById.Count) packages but found $($archives.Count) in $packageRoot."
}

$expectedArchiveNames = @{}
foreach ($packageId in $projectById.Keys) {
    $expectedArchiveNames["$packageId.$familyVersion.nupkg"] = $packageId
}

foreach ($archive in $archives) {
    if (-not $expectedArchiveNames.ContainsKey($archive.Name)) {
        Add-Finding -Finding $findings -Severity Error -PackageId '<package-set>' -Message "Unexpected package archive: $($archive.Name)."
    }
}

foreach ($packageId in ($projectById.Keys | Sort-Object)) {
    $projectInfo = $projectById[$packageId]
    $archivePath = Join-Path $packageRoot "$packageId.$familyVersion.nupkg"
    $packageErrorsBefore = @($findings | Where-Object { $_.Severity -eq 'Error' -and $_.Package -eq $packageId }).Count
    $packageWarningsBefore = @($findings | Where-Object { $_.Severity -eq 'Warning' -and $_.Package -eq $packageId }).Count

    if (-not (Test-Path -LiteralPath $archivePath -PathType Leaf)) {
        Add-Finding -Finding $findings -Severity Error -PackageId $packageId -Message "Missing archive $archivePath."
        $results.Add([PSCustomObject]@{ Package = $packageId; Version = $familyVersion; SizeMiB = 0; ExpandedMiB = 0; Result = 'FAIL' })
        continue
    }

    $archiveFile = Get-Item -LiteralPath $archivePath
    $zip = $null
    try {
        $zip = [System.IO.Compression.ZipFile]::OpenRead($archivePath)
        $entries = @($zip.Entries | Where-Object { -not [string]::IsNullOrEmpty($_.Name) })
        $entryNames = @($entries | ForEach-Object { $_.FullName.Replace('\', '/') })
        $expandedLength = ($entries | Measure-Object -Property Length -Sum).Sum
        if ($null -eq $expandedLength) {
            $expandedLength = 0
        }

        if ($archiveFile.Length -eq 0) {
            Add-Finding -Finding $findings -Severity Error -PackageId $packageId -Message 'Archive is empty.'
        }

        if ($archiveFile.Length -gt 250MB) {
            Add-Finding -Finding $findings -Severity Error -PackageId $packageId -Message "Archive exceeds the nuget.org package size limit: $([math]::Round($archiveFile.Length / 1MB, 2)) MiB."
        }

        foreach ($entryName in $entryNames) {
            if ($entryName.StartsWith('/') -or $entryName -match '^[A-Za-z]:' -or $entryName.Split('/') -contains '..') {
                Add-Finding -Finding $findings -Severity Error -PackageId $packageId -Message "Unsafe archive path: $entryName."
            }
        }

        $caseInsensitiveNames = @($entryNames | Group-Object { $_.ToLowerInvariant() } | Where-Object Count -gt 1)
        foreach ($collision in $caseInsensitiveNames) {
            Add-Finding -Finding $findings -Severity Error -PackageId $packageId -Message "Case-insensitive archive path collision: $($collision.Group -join ', ')."
        }

        $nuspecEntries = @($entries | Where-Object { $_.FullName -like '*.nuspec' })
        if ($nuspecEntries.Count -ne 1) {
            Add-Finding -Finding $findings -Severity Error -PackageId $packageId -Message "Expected exactly one nuspec but found $($nuspecEntries.Count)."
        } else {
            $reader = [System.IO.StreamReader]::new($nuspecEntries[0].Open())
            try {
                [xml]$nuspec = $reader.ReadToEnd()
            } finally {
                $reader.Dispose()
            }

            $actualId = Get-XmlValue -Document $nuspec -XPath '/*[local-name()="package"]/*[local-name()="metadata"]/*[local-name()="id"]'
            $actualVersion = Get-XmlValue -Document $nuspec -XPath '/*[local-name()="package"]/*[local-name()="metadata"]/*[local-name()="version"]'
            $actualLicense = Get-XmlValue -Document $nuspec -XPath '/*[local-name()="package"]/*[local-name()="metadata"]/*[local-name()="license"]'
            $actualReadme = Get-XmlValue -Document $nuspec -XPath '/*[local-name()="package"]/*[local-name()="metadata"]/*[local-name()="readme"]'
            $repositoryNode = $nuspec.SelectSingleNode('/*[local-name()="package"]/*[local-name()="metadata"]/*[local-name()="repository"]')

            if ($actualId -ne $packageId) {
                Add-Finding -Finding $findings -Severity Error -PackageId $packageId -Message "Nuspec ID is '$actualId'; expected '$packageId'."
            }
            if ($actualVersion -ne $familyVersion) {
                Add-Finding -Finding $findings -Severity Error -PackageId $packageId -Message "Nuspec version is '$actualVersion'; expected '$familyVersion'."
            }
            if ($actualLicense -ne $projectInfo.License) {
                Add-Finding -Finding $findings -Severity Error -PackageId $packageId -Message "Nuspec license is '$actualLicense'; expected '$($projectInfo.License)'."
            }
            if ($actualReadme -ne $projectInfo.Readme) {
                Add-Finding -Finding $findings -Severity Error -PackageId $packageId -Message "Nuspec readme is '$actualReadme'; expected '$($projectInfo.Readme)'."
            }
            if ($null -eq $repositoryNode -or $repositoryNode.url -ne $projectInfo.Repository) {
                Add-Finding -Finding $findings -Severity Error -PackageId $packageId -Message "Nuspec repository URL does not match '$($projectInfo.Repository)'."
            }

            $actualDependencies = @{}
            foreach ($dependency in $nuspec.SelectNodes('//*[local-name()="dependency"]')) {
                $actualDependencies[$dependency.id] = $dependency.version
            }

            foreach ($dependencyId in $projectInfo.Dependencies) {
                if (-not $actualDependencies.ContainsKey($dependencyId)) {
                    Add-Finding -Finding $findings -Severity Error -PackageId $packageId -Message "Missing dependency '$dependencyId'."
                    continue
                }

                $expectedVersion = $centralVersions[$dependencyId]
                if ($actualDependencies[$dependencyId] -ne $expectedVersion) {
                    Add-Finding -Finding $findings -Severity Error -PackageId $packageId -Message "Dependency '$dependencyId' uses '$($actualDependencies[$dependencyId])'; expected '$expectedVersion'."
                }
            }

            foreach ($dependencyId in $actualDependencies.Keys) {
                if ($dependencyId -like 'Joshooaj.FFmpeg.*' -and -not $projectById.ContainsKey($dependencyId)) {
                    Add-Finding -Finding $findings -Severity Error -PackageId $packageId -Message "Internal dependency '$dependencyId' has no checked-in project."
                }
                if ($packageId -like 'Joshooaj.FFmpeg.GPL*' -and $dependencyId -like 'Joshooaj.FFmpeg.LGPL*') {
                    Add-Finding -Finding $findings -Severity Error -PackageId $packageId -Message "GPL package must not depend on LGPL package '$dependencyId'."
                }
            }
        }

        if ($entryNames -notcontains 'lib/netstandard2.0/_._') {
            Add-Finding -Finding $findings -Severity Error -PackageId $packageId -Message 'Missing lib/netstandard2.0/_._.'
        }
        if ($entryNames -notcontains 'README.md') {
            Add-Finding -Finding $findings -Severity Error -PackageId $packageId -Message 'Missing README.md.'
        }

        $managedAssemblies = @($entryNames | Where-Object { $_ -match '^(lib|ref)/.+\.dll$' })
        if ($managedAssemblies.Count -gt 0) {
            Add-Finding -Finding $findings -Severity Error -PackageId $packageId -Message "Unexpected managed assemblies: $($managedAssemblies -join ', ')."
        }

        foreach ($packedItem in $projectInfo.PackedItems) {
            if ($packedItem.Include -match '[*?]') {
                continue
            }

            $expectedPath = Get-ExpectedArchivePath -Item $packedItem
            if ($entryNames -notcontains $expectedPath) {
                Add-Finding -Finding $findings -Severity Error -PackageId $packageId -Message "Missing declared packed file '$expectedPath'."
            }
        }

        $ridMatch = [regex]::Match($packageId, '\.(linux-(?:x64|arm64)|win-(?:x64|arm64))$')
        $runtimeRoots = @($entryNames |
                Where-Object { $_ -match '^runtimes/[^/]+/native/.+' } |
                ForEach-Object { ($_ -split '/')[1] } |
                Sort-Object -Unique)

        if ($ridMatch.Success) {
            $rid = $ridMatch.Groups[1].Value
            $expectedRoot = "runtimes/$rid/native/"
            $nativeEntries = @($entryNames | Where-Object { $_.StartsWith($expectedRoot, [System.StringComparison]::Ordinal) })
            if ($runtimeRoots.Count -ne 1 -or $runtimeRoots[0] -ne $rid) {
                Add-Finding -Finding $findings -Severity Error -PackageId $packageId -Message "Expected only runtime root '$rid'; found '$($runtimeRoots -join ', ')'."
            }
            if ($nativeEntries.Count -eq 0) {
                Add-Finding -Finding $findings -Severity Error -PackageId $packageId -Message "No native files found under '$expectedRoot'."
            }

            $expectedExtension = if ($rid.StartsWith('linux-')) { '\.so(?:\..+)?$' } else { '\.dll$' }
            if (@($nativeEntries | Where-Object { $_ -match $expectedExtension }).Count -eq 0) {
                Add-Finding -Finding $findings -Severity Error -PackageId $packageId -Message "No platform-native libraries found under '$expectedRoot'."
            }
            if ($entryNames -notcontains 'LICENSE') {
                Add-Finding -Finding $findings -Severity Error -PackageId $packageId -Message 'RID payload is missing LICENSE.'
            }

            $bundle = if ($packageId -like 'Joshooaj.FFmpeg.LGPL.*') { 'lgpl' } else { 'gpl' }
            $manifestPath = Join-Path $repositoryRoot 'assets/sources.json'
            $manifest = Get-Content -LiteralPath $manifestPath -Raw | ConvertFrom-Json
            $manifestArtifact = $manifest.artifacts.$rid.$bundle
            if ($null -eq $manifestArtifact) {
                Add-Finding -Finding $findings -Severity Error -PackageId $packageId -Message "Manifest has no $bundle artifact for $rid."
            } elseif ($manifestArtifact.sha256 -notmatch '^[0-9a-fA-F]{64}$') {
                Add-Finding -Finding $findings -Severity Error -PackageId $packageId -Message "Manifest SHA-256 is invalid for $bundle/$rid."
            }
        } elseif ($runtimeRoots.Count -gt 0) {
            Add-Finding -Finding $findings -Severity Error -PackageId $packageId -Message "Entry package unexpectedly contains runtime payloads for '$($runtimeRoots -join ', ')'."
        }

        if ($packageId -eq 'Joshooaj.FFmpeg.LGPL' -or $packageId -eq 'Joshooaj.FFmpeg.GPL') {
            $sourceTarballEntries = @($entryNames | Where-Object { $_ -match '^buildTransitive/ffmpeg-[\d.]+-[0-9a-f]+-src\.tar\.gz$' })
            if ($sourceTarballEntries.Count -eq 0) {
                Add-Finding -Finding $findings -Severity Error -PackageId $packageId -Message 'Missing FFmpeg source tarball at buildTransitive/ffmpeg-*-src.tar.gz.'
            } elseif ($sourceTarballEntries.Count -gt 1) {
                Add-Finding -Finding $findings -Severity Error -PackageId $packageId -Message "Multiple FFmpeg source tarballs found: $($sourceTarballEntries -join ', ')."
            } else {
                $sourceTarballName = [System.IO.Path]::GetFileName($sourceTarballEntries[0])
                $manifestPath = Join-Path $repositoryRoot 'assets/sources.json'
                $manifest = Get-Content -LiteralPath $manifestPath -Raw | ConvertFrom-Json
                $shortCommit = $manifest.ffmpeg.commit.Substring(0, 7)
                $expectedTarballName = "ffmpeg-$($manifest.version)-$shortCommit-src.tar.gz"
                if ($sourceTarballName -ne $expectedTarballName) {
                    Add-Finding -Finding $findings -Severity Error -PackageId $packageId -Message "Source tarball name is '$sourceTarballName'; expected '$expectedTarballName'."
                }
            }
        }

        $packageErrors = @($findings | Where-Object { $_.Severity -eq 'Error' -and $_.Package -eq $packageId }).Count - $packageErrorsBefore
        $packageWarnings = @($findings | Where-Object { $_.Severity -eq 'Warning' -and $_.Package -eq $packageId }).Count - $packageWarningsBefore
        $result = if ($packageErrors -gt 0) { 'FAIL' } elseif ($packageWarnings -gt 0) { 'WARN' } else { 'PASS' }
        $results.Add([PSCustomObject]@{
                Package     = $packageId
                Version     = $familyVersion
                SizeMiB     = [math]::Round($archiveFile.Length / 1MB, 2)
                ExpandedMiB = [math]::Round($expandedLength / 1MB, 2)
                Result      = $result
            })
    } catch {
        Add-Finding -Finding $findings -Severity Error -PackageId $packageId -Message "Could not inspect archive: $($_.Exception.Message)"
        $results.Add([PSCustomObject]@{ Package = $packageId; Version = $familyVersion; SizeMiB = [math]::Round($archiveFile.Length / 1MB, 2); ExpandedMiB = 0; Result = 'FAIL' })
    } finally {
        if ($null -ne $zip) {
            $zip.Dispose()
        }
    }
}

$results | Format-Table -AutoSize

foreach ($finding in ($findings | Sort-Object Severity, Package, Message)) {
    $prefix = if ($finding.Severity -eq 'Error') { 'ERROR' } else { 'WARNING' }
    Write-Output "$prefix [$($finding.Package)] $($finding.Message)"
}

$errorCount = @($findings | Where-Object Severity -eq 'Error').Count
$warningCount = @($findings | Where-Object Severity -eq 'Warning').Count
$overallResult = if ($errorCount -gt 0 -or ($Strict.IsPresent -and $warningCount -gt 0)) { 'FAIL' } elseif ($warningCount -gt 0) { 'WARN' } else { 'PASS' }
$report = [PSCustomObject]@{
    Result       = $overallResult
    Version      = $familyVersion
    PackageCount = $results.Count
    ErrorCount   = $errorCount
    WarningCount = $warningCount
    Packages     = $results
    Findings     = $findings
}

if (-not [string]::IsNullOrWhiteSpace($JsonReportPath)) {
    $resolvedReportPath = [System.IO.Path]::GetFullPath($JsonReportPath)
    $reportDirectory = Split-Path -Path $resolvedReportPath -Parent
    if (-not (Test-Path -LiteralPath $reportDirectory)) {
        $null = New-Item -Path $reportDirectory -ItemType Directory -Force
    }
    $report | ConvertTo-Json -Depth 6 | Set-Content -LiteralPath $resolvedReportPath -Encoding utf8NoBOM
}

Write-Output "${overallResult}: validated $($results.Count) packages with $errorCount error(s) and $warningCount warning(s)."
if ($overallResult -eq 'FAIL') {
    exit 1
}