<#
.SYNOPSIS
Advances synchronized package versions for a ready monthly FFmpeg candidate.

.DESCRIPTION
Keeps the package-family major and minor aligned with the selected FFmpeg ABI.
For the same ABI, increments the family patch. For a new ABI, starts at patch
zero. Updates Directory.Build.props, every exact internal central version, and
the exact FFmpeg.AutoGen central version as one rollback-protected operation.

.PARAMETER CandidatePath
Path to a ready monthly candidate JSON report.

.PARAMETER RepositoryPath
Repository root containing Directory.Build.props and Directory.Packages.props.

.EXAMPLE
./scripts/Set-MonthlyVersion.ps1 -CandidatePath ./artifacts/monthly-candidate.json

.OUTPUTS
PSCustomObject containing the old and new synchronized versions.
#>
[CmdletBinding(SupportsShouldProcess = $true)]
param(
    [Parameter(Mandatory)]
    [ValidateNotNullOrEmpty()]
    [string]$CandidatePath,

    [Parameter()]
    [ValidateNotNullOrEmpty()]
    [string]$RepositoryPath = (Split-Path -Parent $PSScriptRoot)
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

function Get-ExactVersion {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [string]$Value
    )

    if ($Value -notmatch '^\[(?<version>\d+\.\d+\.\d+(?:\.\d+)?)\]$') {
        throw "Expected exact bracketed package version, actual '$Value'."
    }
    return [version]$Matches.version
}

function Save-XmlDocument {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [xml]$Document,

        [Parameter(Mandatory)]
        [string]$Path
    )

    $settings = [System.Xml.XmlWriterSettings]::new()
    $settings.Encoding = [System.Text.UTF8Encoding]::new($false)
    $settings.Indent = $false
    $settings.OmitXmlDeclaration = $Document.FirstChild -isnot [System.Xml.XmlDeclaration]
    $settings.NewLineChars = "`n"
    $settings.NewLineHandling = [System.Xml.NewLineHandling]::Replace
    $writer = [System.Xml.XmlWriter]::Create($Path, $settings)
    try {
        $Document.Save($writer)
    } finally {
        $writer.Dispose()
    }
}

if (-not (Test-Path -LiteralPath $CandidatePath -PathType Leaf)) {
    throw "Candidate report does not exist: '$CandidatePath'."
}
$candidate = Get-Content -LiteralPath $CandidatePath -Raw | ConvertFrom-Json
if ($candidate.Status -ne 'Ready') {
    throw "Candidate report status must be 'Ready', actual '$($candidate.Status)'."
}
if ($candidate.FFmpegAbi -notmatch '^(?<major>\d+)\.(?<minor>\d+)$') {
    throw "Candidate FFmpeg ABI '$($candidate.FFmpegAbi)' is invalid."
}
$abiMajor = [int]$Matches.major
$abiMinor = [int]$Matches.minor
$autoGenVersion = [version]$candidate.FFmpegAutoGen
if ($autoGenVersion.Major -ne $abiMajor -or $autoGenVersion.Minor -ne $abiMinor) {
    throw "FFmpeg.AutoGen $autoGenVersion does not match FFmpeg ABI $($candidate.FFmpegAbi)."
}

$buildPath = Join-Path $RepositoryPath 'Directory.Build.props'
$packagesPath = Join-Path $RepositoryPath 'Directory.Packages.props'
if (-not (Test-Path -LiteralPath $buildPath -PathType Leaf) -or -not (Test-Path -LiteralPath $packagesPath -PathType Leaf)) {
    throw "Repository path '$RepositoryPath' does not contain both central version files."
}

$buildDocument = [System.Xml.XmlDocument]::new()
$buildDocument.PreserveWhitespace = $true
$buildDocument.Load($buildPath)
$packagesDocument = [System.Xml.XmlDocument]::new()
$packagesDocument.PreserveWhitespace = $true
$packagesDocument.Load($packagesPath)
$familyNode = $buildDocument.SelectSingleNode('/Project/PropertyGroup/Version')
if ($null -eq $familyNode) {
    throw "No family Version was found in '$buildPath'."
}
$currentVersion = [version]$familyNode.InnerText
$newVersion = if ($currentVersion.Major -eq $abiMajor -and $currentVersion.Minor -eq $abiMinor) {
    [version]::new($abiMajor, $abiMinor, $currentVersion.Build + 1)
} else {
    [version]::new($abiMajor, $abiMinor, 0)
}

$internalNodes = @($packagesDocument.SelectNodes('/Project/ItemGroup/PackageVersion[starts-with(@Include, "Joshooaj.FFmpeg.")]'))
if ($internalNodes.Count -eq 0) {
    throw 'No internal central package versions were found.'
}
foreach ($internalNode in $internalNodes) {
    $internalVersion = Get-ExactVersion -Value $internalNode.GetAttribute('Version')
    if ($internalVersion -ne $currentVersion) {
        throw "Internal package '$($internalNode.GetAttribute('Include'))' uses $internalVersion instead of family version $currentVersion."
    }
}
$autoGenNode = $packagesDocument.SelectSingleNode('/Project/ItemGroup/PackageVersion[@Include="FFmpeg.AutoGen"]')
if ($null -eq $autoGenNode) {
    throw 'FFmpeg.AutoGen does not have a central package version.'
}

if (-not $PSCmdlet.ShouldProcess($RepositoryPath, "Advance package family from $currentVersion to $newVersion")) {
    return
}

$familyNode.InnerText = $newVersion.ToString()
foreach ($internalNode in $internalNodes) {
    $internalNode.SetAttribute('Version', "[$newVersion]")
}
$autoGenNode.SetAttribute('Version', "[$autoGenVersion]")

$buildBackup = "$buildPath.monthly-backup"
$packagesBackup = "$packagesPath.monthly-backup"
Copy-Item -LiteralPath $buildPath -Destination $buildBackup
Copy-Item -LiteralPath $packagesPath -Destination $packagesBackup
try {
    Save-XmlDocument -Document $buildDocument -Path $buildPath
    Save-XmlDocument -Document $packagesDocument -Path $packagesPath
} catch {
    Copy-Item -LiteralPath $buildBackup -Destination $buildPath -Force
    Copy-Item -LiteralPath $packagesBackup -Destination $packagesPath -Force
    throw
} finally {
    Remove-Item -LiteralPath $buildBackup, $packagesBackup -Force -ErrorAction SilentlyContinue
}

Write-Output ([PSCustomObject]@{
        Status            = 'Updated'
        PreviousVersion   = $currentVersion.ToString()
        PackageVersion    = $newVersion.ToString()
        FFmpegAutoGen     = $autoGenVersion.ToString()
        InternalPackages  = $internalNodes.Count
    })