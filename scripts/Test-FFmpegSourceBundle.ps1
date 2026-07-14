<#
.SYNOPSIS
Tests FFmpeg source provenance bundle creation without network access.

.DESCRIPTION
Creates local source archive fixtures for exact commits, invokes
New-FFmpegSourceBundle.ps1, and validates the resulting ZIP and provenance JSON.

.EXAMPLE
./scripts/Test-FFmpegSourceBundle.ps1

.OUTPUTS
None. Throws when a test fails.

.NOTES
Requires PowerShell 7 or later and tar.
#>
[CmdletBinding()]
param()

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$bundleScript = Join-Path $PSScriptRoot 'New-FFmpegSourceBundle.ps1'
$temporaryRoot = Join-Path ([System.IO.Path]::GetTempPath()) "ffmpeg-source-bundle-$([guid]::NewGuid().ToString('N'))"
$ffmpegCommit = 'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa'
$btbNCommit = 'bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb'

function Assert-Equal {
    [CmdletBinding()]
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
    $ffmpegRoot = Join-Path $temporaryRoot "FFmpeg-$ffmpegCommit"
    $btbNRoot = Join-Path $temporaryRoot "FFmpeg-Builds-$btbNCommit"
    $null = New-Item -ItemType Directory -Path $ffmpegRoot
    $null = New-Item -ItemType Directory -Path $btbNRoot
    Set-Content -LiteralPath (Join-Path $ffmpegRoot 'COPYING.LGPLv2.1') -Value 'fixture license'
    Set-Content -LiteralPath (Join-Path $btbNRoot 'build.sh') -Value '# fixture build recipe'

    $ffmpegArchive = Join-Path $temporaryRoot 'ffmpeg.tar.gz'
    $btbNArchive = Join-Path $temporaryRoot 'btbn.tar.gz'
    & tar -czf $ffmpegArchive -C $temporaryRoot (Split-Path -Leaf $ffmpegRoot)
    if ($LASTEXITCODE -ne 0) { throw 'Could not create the FFmpeg source fixture.' }
    & tar -czf $btbNArchive -C $temporaryRoot (Split-Path -Leaf $btbNRoot)
    if ($LASTEXITCODE -ne 0) { throw 'Could not create the BtbN source fixture.' }

    $candidatePath = Join-Path $temporaryRoot 'candidate.json'
    [ordered]@{
        Status         = 'Ready'
        Month          = '2026-06'
        ReleaseTag     = 'autobuild-2026-06-30-12-00'
        ReleaseId      = 1002
        PublishedAt    = '2026-06-30T14:00:00Z'
        FFmpegAutoGen  = '8.1.0'
        FFmpegAbi      = '8.1'
        FFmpegCommit   = $ffmpegCommit
        BtbNCommit     = $btbNCommit
        Assets         = @(1..8 | ForEach-Object {
                [ordered]@{
                    RuntimeIdentifier = "fixture-$_"
                    License           = if ($_ % 2) { 'lgpl' } else { 'gpl' }
                    Name              = "asset-$_.zip"
                    AssetId           = $_
                    Url               = "https://example.invalid/$($_)"
                    Sha256            = $_.ToString() * 64
                }
            })
    } | ConvertTo-Json -Depth 6 | Set-Content -LiteralPath $candidatePath

    $outputPath = Join-Path $temporaryRoot 'output'
    $result = & $bundleScript -CandidatePath $candidatePath -OutputPath $outputPath -FFmpegArchivePath $ffmpegArchive -BtbNArchivePath $btbNArchive
    Assert-Equal -Actual $result.Status -Expected 'Created' -Message 'The bundle was not created.'
    Assert-Equal -Actual $result.AssetCount -Expected 8 -Message 'The binary asset mapping is incomplete.'
    Assert-Equal -Actual (Test-Path -LiteralPath $result.Bundle -PathType Leaf) -Expected $true -Message 'The bundle ZIP does not exist.'
    Assert-Equal -Actual $result.Sha256.Length -Expected 64 -Message 'The bundle SHA-256 is invalid.'

    Add-Type -AssemblyName System.IO.Compression
    $zip = [System.IO.Compression.ZipFile]::OpenRead($result.Bundle)
    try {
        $entryNames = @($zip.Entries.FullName)
        Assert-Equal -Actual ($entryNames -contains 'provenance.json') -Expected $true -Message 'The bundle has no provenance inventory.'
        Assert-Equal -Actual ($entryNames -contains 'README.txt') -Expected $true -Message 'The bundle has no consumer notice.'
        Assert-Equal -Actual ($entryNames -contains "FFmpeg-$ffmpegCommit.tar.gz") -Expected $true -Message 'The bundle has no FFmpeg source snapshot.'
        Assert-Equal -Actual ($entryNames -contains "FFmpeg-Builds-$btbNCommit.tar.gz") -Expected $true -Message 'The bundle has no BtbN source snapshot.'

        $provenanceEntry = $zip.GetEntry('provenance.json')
        $reader = [System.IO.StreamReader]::new($provenanceEntry.Open())
        try {
            $provenance = $reader.ReadToEnd() | ConvertFrom-Json
        } finally {
            $reader.Dispose()
        }
        Assert-Equal -Actual $provenance.Status -Expected 'EvidenceOnly' -Message 'The inventory overstates the bundle status.'
        Assert-Equal -Actual $provenance.Sources.Count -Expected 2 -Message 'The source inventory is incomplete.'
        Assert-Equal -Actual $provenance.BinaryAssets.Count -Expected 8 -Message 'The inventory asset mapping is incomplete.'
        Assert-Equal -Actual $provenance.MissingEvidence.Count -Expected 3 -Message 'Known missing build evidence is not recorded.'
    } finally {
        $zip.Dispose()
    }

    Write-Output 'PASS: FFmpeg source bundle fixture tests completed.'
} finally {
    if (Test-Path -LiteralPath $temporaryRoot) {
        Remove-Item -LiteralPath $temporaryRoot -Recurse -Force
    }
}