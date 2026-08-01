<#
.SYNOPSIS
Runs the FFmpeg.AutoGen consumer smoke test against locally packed packages.

.DESCRIPTION
Restores a parameterized consumer project from an isolated NuGet cache. Internal
Joshooaj.FFmpeg packages are resolved only from PackagePath, while FFmpeg.AutoGen
is resolved from nuget.org. The test runs once as a portable no-RID build and once
as an explicit-RID framework-dependent publish.

.PARAMETER PackagePath
Directory containing the complete locally packed Joshooaj.FFmpeg.Packages package graph.

.PARAMETER PackageId
AutoGen entry package to test.

.PARAMETER PackageVersion
Exact Joshooaj.FFmpeg.Packages package family version to test.

.PARAMETER RuntimeIdentifier
RID used for the explicit publish and expected for the current host.

.PARAMETER LicenseFamily
License family whose output license must be present.

.EXAMPLE
pwsh ./scripts/Test-ConsumerPackage.ps1 -PackagePath ./artifacts -PackageId Joshooaj.FFmpeg.AutoGen -PackageVersion 8.1.1 -RuntimeIdentifier linux-x64 -LicenseFamily LGPL

.OUTPUTS
None.

.NOTES
Requires PowerShell 7 and a .NET 10 SDK and runtime.
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory)]
    [ValidateNotNullOrEmpty()]
    [string]$PackagePath,

    [Parameter(Mandatory)]
    [ValidateSet('Joshooaj.FFmpeg.AutoGen', 'Joshooaj.FFmpeg.AutoGen.GPL')]
    [string]$PackageId,

    [Parameter(Mandatory)]
    [ValidateNotNullOrEmpty()]
    [string]$PackageVersion,

    [Parameter(Mandatory)]
    [ValidateSet('linux-x64', 'linux-arm64', 'win-x64', 'win-arm64')]
    [string]$RuntimeIdentifier,

    [Parameter(Mandatory)]
    [ValidateSet('LGPL', 'GPL')]
    [string]$LicenseFamily
)

Set-StrictMode -Version 3.0
$ErrorActionPreference = 'Stop'

$repositoryRoot = Split-Path -Path $PSScriptRoot -Parent
$projectPath = Join-Path -Path $repositoryRoot -ChildPath 'tests/FFmpegSmokeTest/FFmpegSmokeTest.csproj'
$resolvedPackagePath = [System.IO.Path]::GetFullPath($PackagePath)
$workPath = Join-Path -Path ([System.IO.Path]::GetTempPath()) -ChildPath "ffmpeg-bundle-smoke-$([guid]::NewGuid().ToString('N'))"
$nugetCachePath = Join-Path -Path $workPath -ChildPath 'packages'
$nugetConfigPath = Join-Path -Path $workPath -ChildPath 'NuGet.Config'
$previousNuGetPackages = $env:NUGET_PACKAGES

if (-not (Test-Path -LiteralPath $resolvedPackagePath -PathType Container)) {
    throw "Package directory does not exist: $resolvedPackagePath"
}

$expectedPackage = Join-Path -Path $resolvedPackagePath -ChildPath "$PackageId.$PackageVersion.nupkg"
if (-not (Test-Path -LiteralPath $expectedPackage -PathType Leaf)) {
    throw "Package does not exist: $expectedPackage"
}

try {
    $null = New-Item -Path $workPath -ItemType Directory
    $env:NUGET_PACKAGES = $nugetCachePath

    $configuration = [System.Xml.XmlDocument]::new()
    $configuration.LoadXml('<configuration><packageSources><clear /></packageSources><packageSourceMapping /></configuration>')
    $sources = $configuration.SelectSingleNode('/configuration/packageSources')
    $mapping = $configuration.SelectSingleNode('/configuration/packageSourceMapping')

    foreach ($source in @(
            @{ Key = 'local'; Value = $resolvedPackagePath },
            @{ Key = 'nuget.org'; Value = 'https://api.nuget.org/v3/index.json' }
        )) {
        $sourceNode = $configuration.CreateElement('add')
        $sourceNode.SetAttribute('key', $source.Key)
        $sourceNode.SetAttribute('value', $source.Value)
        $null = $sources.AppendChild($sourceNode)
    }

    foreach ($sourceMapping in @(
            @{ Key = 'local'; Pattern = @('Joshooaj.FFmpeg.*') },
            @{ Key = 'nuget.org'; Pattern = @('FFmpeg.AutoGen', 'Microsoft.*') }
        )) {
        $sourceNode = $configuration.CreateElement('packageSource')
        $sourceNode.SetAttribute('key', $sourceMapping.Key)
        foreach ($pattern in $sourceMapping.Pattern) {
            $packageNode = $configuration.CreateElement('package')
            $packageNode.SetAttribute('pattern', $pattern)
            $null = $sourceNode.AppendChild($packageNode)
        }
        $null = $mapping.AppendChild($sourceNode)
    }

    $configuration.Save($nugetConfigPath)

    $commonProperties = @(
        "-p:FFmpegPackageId=$PackageId",
        "-p:FFmpegPackageVersion=$PackageVersion"
    )

    $portablePath = Join-Path -Path $workPath -ChildPath 'portable'
    $portableProperties = $commonProperties + @(
        "-p:BaseOutputPath=$portablePath/output/",
        "-p:BaseIntermediateOutputPath=$portablePath/obj/"
    )
    $restoreArguments = @('restore', $projectPath, '--configfile', $nugetConfigPath, '--no-cache') + $portableProperties
    & dotnet @restoreArguments
    if ($LASTEXITCODE -ne 0) {
        throw 'Portable consumer restore failed.'
    }

    $runArguments = @('run', '--project', $projectPath, '-c', 'Release', '--no-restore') +
        $portableProperties + @('--', 'portable', $LicenseFamily)
    & dotnet @runArguments
    if ($LASTEXITCODE -ne 0) {
        throw 'Portable consumer smoke test failed.'
    }

    $publishPath = Join-Path -Path $workPath -ChildPath 'publish'
    $publishProperties = $commonProperties + @(
        "-p:BaseOutputPath=$publishPath/output/",
        "-p:BaseIntermediateOutputPath=$publishPath/obj/"
    )
    $restoreArguments = @(
        'restore',
        $projectPath,
        '--configfile',
        $nugetConfigPath,
        '--no-cache',
        '--runtime',
        $RuntimeIdentifier
    ) + $publishProperties
    & dotnet @restoreArguments
    if ($LASTEXITCODE -ne 0) {
        throw 'Explicit-RID consumer restore failed.'
    }

    $publishedApplicationPath = Join-Path -Path $publishPath -ChildPath 'application'
    $publishArguments = @(
        'publish',
        $projectPath,
        '-c',
        'Release',
        '--no-restore',
        '--runtime',
        $RuntimeIdentifier,
        '--self-contained',
        'false',
        '--output',
        $publishedApplicationPath
    ) + $publishProperties
    & dotnet @publishArguments
    if ($LASTEXITCODE -ne 0) {
        throw 'Explicit-RID consumer publish failed.'
    }

    $applicationName = if ($RuntimeIdentifier.StartsWith('win-')) { 'FFmpegSmokeTest.exe' } else { 'FFmpegSmokeTest' }
    $applicationPath = Join-Path -Path $publishedApplicationPath -ChildPath $applicationName
    & $applicationPath publish $LicenseFamily
    if ($LASTEXITCODE -ne 0) {
        throw 'Explicit-RID published consumer smoke test failed.'
    }

    # Source copy tests
    $sourceCopyTestPath = Join-Path -Path $workPath -ChildPath 'source-copy-test'
    $expectedTarballPattern = "ffmpeg-*-src.tar.gz"

    # Test 1: CopyFFmpegSource=false (default) - tarball should NOT be copied
    $disabledSourceCopyPath = Join-Path -Path $sourceCopyTestPath -ChildPath 'disabled'
    $disabledOutputPath = Join-Path -Path $disabledSourceCopyPath -ChildPath 'output'
    $disabledObjPath = Join-Path -Path $disabledSourceCopyPath -ChildPath 'obj'
    $disabledProperties = $commonProperties + @(
        "-p:BaseOutputPath=$disabledOutputPath/",
        "-p:BaseIntermediateOutputPath=$disabledObjPath/",
        "-p:CopyFFmpegSource=false"
    )
    $restoreArguments = @('restore', $projectPath, '--configfile', $nugetConfigPath, '--no-cache') + $disabledProperties
    & dotnet @restoreArguments
    if ($LASTEXITCODE -ne 0) {
        throw 'Disabled source copy restore failed.'
    }
    $buildArguments = @('build', $projectPath, '-c', 'Release', '--no-restore') + $disabledProperties
    & dotnet @buildArguments
    if ($LASTEXITCODE -ne 0) {
        throw 'Disabled source copy build failed.'
    }
    $disabledTarballs = Get-ChildItem -Path $disabledOutputPath -Filter $expectedTarballPattern -Recurse -File -ErrorAction SilentlyContinue
    if ($disabledTarballs.Count -gt 0) {
        throw "Source tarball was copied when CopyFFmpegSource=false: $($disabledTarballs.FullName -join ', ')."
    }

    # Test 2: CopyFFmpegSource=true - tarball should be copied to default output
    $enabledSourceCopyPath = Join-Path -Path $sourceCopyTestPath -ChildPath 'enabled'
    $enabledOutputPath = Join-Path -Path $enabledSourceCopyPath -ChildPath 'output'
    $enabledObjPath = Join-Path -Path $enabledSourceCopyPath -ChildPath 'obj'
    $enabledProperties = $commonProperties + @(
        "-p:BaseOutputPath=$enabledOutputPath/",
        "-p:BaseIntermediateOutputPath=$enabledObjPath/",
        "-p:CopyFFmpegSource=true"
    )
    $restoreArguments = @('restore', $projectPath, '--configfile', $nugetConfigPath, '--no-cache') + $enabledProperties
    & dotnet @restoreArguments
    if ($LASTEXITCODE -ne 0) {
        throw 'Enabled source copy restore failed.'
    }
    $buildArguments = @('build', $projectPath, '-c', 'Release', '--no-restore') + $enabledProperties
    & dotnet @buildArguments
    if ($LASTEXITCODE -ne 0) {
        throw 'Enabled source copy build failed.'
    }
    $expectedSourceOutputDir = Join-Path -Path $enabledOutputPath -ChildPath 'ffmpeg-src'
    $enabledTarballs = Get-ChildItem -LiteralPath $expectedSourceOutputDir -Filter $expectedTarballPattern -File -ErrorAction SilentlyContinue
    if ($enabledTarballs.Count -ne 1) {
        throw "Expected exactly one source tarball in '$expectedSourceOutputDir' with CopyFFmpegSource=true, found $($enabledTarballs.Count)."
    }

    # Test 3: CopyFFmpegSource=true with custom FFmpegSourceOutputDir
    $customSourceCopyPath = Join-Path -Path $sourceCopyTestPath -ChildPath 'custom-dir'
    $customOutputPath = Join-Path -Path $customSourceCopyPath -ChildPath 'output'
    $customObjPath = Join-Path -Path $customSourceCopyPath -ChildPath 'obj'
    $customSourceDir = Join-Path -Path $customSourceCopyPath -ChildPath 'custom-ffmpeg-src'
    $customProperties = $commonProperties + @(
        "-p:BaseOutputPath=$customOutputPath/",
        "-p:BaseIntermediateOutputPath=$customObjPath/",
        "-p:CopyFFmpegSource=true",
        "-p:FFmpegSourceOutputDir=$customSourceDir"
    )
    $restoreArguments = @('restore', $projectPath, '--configfile', $nugetConfigPath, '--no-cache') + $customProperties
    & dotnet @restoreArguments
    if ($LASTEXITCODE -ne 0) {
        throw 'Custom source dir restore failed.'
    }
    $buildArguments = @('build', $projectPath, '-c', 'Release', '--no-restore') + $customProperties
    & dotnet @buildArguments
    if ($LASTEXITCODE -ne 0) {
        throw 'Custom source dir build failed.'
    }
    $customTarballs = Get-ChildItem -LiteralPath $customSourceDir -Filter $expectedTarballPattern -File -ErrorAction SilentlyContinue
    if ($customTarballs.Count -ne 1) {
        throw "Expected exactly one source tarball in custom dir '$customSourceDir', found $($customTarballs.Count)."
    }
} finally {
    $env:NUGET_PACKAGES = $previousNuGetPackages
    if (Test-Path -LiteralPath $workPath) {
        Remove-Item -LiteralPath $workPath -Recurse -Force
    }
}