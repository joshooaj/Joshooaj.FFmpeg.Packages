<#
.SYNOPSIS
Runs the .NET Framework 4.8 FFmpeg.AutoGen consumer smoke test against locally packed packages.

.DESCRIPTION
Restores a parameterized SDK-style net48 consumer project from an isolated NuGet cache.
Internal Joshooaj.FFmpeg packages are resolved only from PackagePath, while FFmpeg.AutoGen
is resolved from nuget.org. The test verifies that win-x64 native libraries are copied
to the application output and that FFmpeg.AutoGen calls execute without runtime errors.

.PARAMETER PackagePath
Directory containing the complete locally packed Joshooaj.FFmpeg.Packages package graph.

.PARAMETER PackageId
AutoGen entry package to test.

.PARAMETER PackageVersion
Exact Joshooaj.FFmpeg.Packages package family version to test.

.PARAMETER LicenseFamily
License family whose output license must be present.

.EXAMPLE
pwsh ./scripts/Test-NetFrameworkConsumerPackage.ps1 -PackagePath ./artifacts -PackageId Joshooaj.FFmpeg.AutoGen -PackageVersion 8.1.1 -LicenseFamily LGPL

.OUTPUTS
None.

.NOTES
Requires PowerShell 7, Windows, and a .NET SDK capable of building net48 projects.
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
    [ValidateSet('LGPL', 'GPL')]
    [string]$LicenseFamily
)

Set-StrictMode -Version 3.0
$ErrorActionPreference = 'Stop'

if (-not $IsWindows) {
    throw 'The .NET Framework consumer smoke test must run on Windows.'
}

$repositoryRoot = Split-Path -Path $PSScriptRoot -Parent
$projectPath = Join-Path -Path $repositoryRoot -ChildPath 'tests/FFmpegSmokeTest.NetFramework/FFmpegSmokeTest.NetFramework.csproj'
$resolvedPackagePath = [System.IO.Path]::GetFullPath($PackagePath)
$workPath = Join-Path -Path ([System.IO.Path]::GetTempPath()) -ChildPath "ffmpeg-netfx-smoke-$([guid]::NewGuid().ToString('N'))"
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

    $buildPath = Join-Path -Path $workPath -ChildPath 'build'
    $commonProperties = @(
        "-p:FFmpegPackageId=$PackageId",
        "-p:FFmpegPackageVersion=$PackageVersion",
        "-p:BaseOutputPath=$buildPath/output/"
    )

    $restoreArguments = @('restore', $projectPath, '--configfile', $nugetConfigPath, '--no-cache') + $commonProperties
    & dotnet @restoreArguments
    if ($LASTEXITCODE -ne 0) {
        throw '.NET Framework consumer restore failed.'
    }

    $buildArguments = @('build', $projectPath, '-c', 'Release', '--no-restore') + $commonProperties
    & dotnet @buildArguments
    if ($LASTEXITCODE -ne 0) {
        throw '.NET Framework consumer build failed.'
    }

    $applicationPath = Join-Path -Path $buildPath -ChildPath 'output/Release/net48/FFmpegSmokeTest.NetFramework.exe'
    if (-not (Test-Path -LiteralPath $applicationPath -PathType Leaf)) {
        throw "Could not find built net48 application: $applicationPath"
    }

    $avutilPaths = @(Get-ChildItem -LiteralPath (Split-Path -Path $applicationPath -Parent) -Filter 'avutil-*.dll' -File)
    if ($avutilPaths.Count -eq 0) {
        throw "No FFmpeg native libraries were copied to net48 output: $(Split-Path -Path $applicationPath -Parent)"
    }

    & $applicationPath $LicenseFamily
    if ($LASTEXITCODE -ne 0) {
        throw '.NET Framework consumer smoke test failed.'
    }
} finally {
    $env:NUGET_PACKAGES = $previousNuGetPackages
    if (Test-Path -LiteralPath $workPath) {
        Remove-Item -LiteralPath $workPath -Recurse -Force
    }
}
