# Joshooaj.FFmpeg.Packages Agent Instructions

This file is the canonical instruction entrypoint for this repository across agents and harnesses.
All paths in this file are repository-relative.

## Overview

- This is an active .NET Standard 2.0 NuGet packaging repository.
- The checked-in projects, `README.md`, and `assets/sources.json` describe the current architecture.
- Keep changes focused on packaging, MSBuild, provenance, validation, and documentation.
- Package projects use `Microsoft.Build.NoTargets` and do not produce managed assemblies.

## Build, test, and validation commands

Use PowerShell (`pwsh`) for repository scripts.
Run the following commands from the repository root.

```powershell
# Stage checksum-verified native FFmpeg assets from assets/sources.json
./scripts/Download-Sources.ps1

# Build NuGet packages (all active projects)
dotnet pack ./Joshooaj.FFmpeg.sln -c Release -o ./artifacts

# Validate package metadata/layout/dependencies
./scripts/Test-NuGetPackages.ps1 -PackagePath ./artifacts -Strict -JsonReportPath ./artifacts/validation-report.json
```

Single-scenario smoke test commands (instead of the full matrix):

```powershell
# Single RID/license smoke test (net10 consumer)
./scripts/Test-ConsumerPackage.ps1 `
  -PackagePath ./artifacts `
  -PackageId Joshooaj.FFmpeg.AutoGen `
  -PackageVersion <version from Directory.Build.props> `
  -RuntimeIdentifier linux-x64 `
  -LicenseFamily LGPL

# Single .NET Framework smoke test (Windows only)
./scripts/Test-NetFrameworkConsumerPackage.ps1 `
  -PackagePath ./artifacts `
  -PackageId Joshooaj.FFmpeg.AutoGen `
  -PackageVersion <version from Directory.Build.props> `
  -LicenseFamily LGPL
```

There is no dedicated lint command in this repository. Quality gates are package validation and consumer smoke tests.

## Current package model

- Native packages are split by license and RID under `src/Joshooaj.FFmpeg.<LGPL|GPL>.<rid>/`.
- Supported RIDs are `linux-x64`, `linux-arm64`, `win-x64`, and `win-arm64`.
- `Joshooaj.FFmpeg.LGPL` and `Joshooaj.FFmpeg.GPL` are thin cross-platform entry packages depending on their four RID payloads.
- `Joshooaj.FFmpeg.AutoGen` composes `FFmpeg.AutoGen` with LGPL; `Joshooaj.FFmpeg.AutoGen.GPL` composes it with GPL.
- GPL packages must never depend on LGPL packages.
- `Joshooaj.FFmpeg.Shared` and `Joshooaj.FFmpeg.BuildTools` are retired and must not be reintroduced without an explicit architecture change.
- Native assets belong at `runtimes/<rid>/native/`; `_._` belongs at `lib/netstandard2.0/`.
- Keep the family version, exact internal dependency versions, FFmpeg ABI, and `FFmpeg.AutoGen` version synchronized.

## Validation and packaging conventions

- Inspect nupkg archives as structured ZIP/XML data, not only pack exit codes.
- RID payloads must contain one runtime root, native libraries, README, license, and `lib/netstandard2.0/_._`.
- Entry packages must contain no runtime payload and must use exact internal dependency ranges.
- Validate AutoGen no-RID build/run and explicit-RID publish/run behavior after bootstrap or dependency changes.
- Do not edit generated `bin/`, `obj/`, `.cache/`, or `artifacts/` output.
- Internal `ProjectReference` dependencies are converted to exact NuGet dependency ranges (`[version]`) by `Directory.Build.targets` (`SetExactPackageVersionForProjectReference`).

## AutoGen bootstrap behavior

- `src/buildTransitive/Joshooaj.FFmpeg.AutoGen.targets` injects bootstrap behavior for executable consumers.
- .NET (Core/5+) gets a module initializer that sets `ffmpeg.RootPath`.
- SDK-style `net48` executable consumers are supported on `win-x64` via native DLL copy targets.

## Asset provenance

- `assets/sources.json` is authoritative for BtbN archive URLs, SHA-256 values, extraction roots, licenses, native globs, and source bundle hash.
- Never accept an asset whose SHA-256 does not match the manifest.
- Keep LGPL and GPL artifacts distinct.
- `scripts/Download-Sources.ps1` is the supported staging implementation and must reject checksum mismatches.

## Agent skills

### Issue tracker

Issues live in GitHub Issues for this repo. See `docs/agents/issue-tracker.md`.

### Triage labels

Default triage label vocabulary: `needs-triage`, `needs-info`, `ready-for-agent`, `ready-for-human`, `wontfix`. See `docs/agents/triage-labels.md`.

### Domain docs

Single-context layout — `CONTEXT.md` and `docs/adr/` at the repo root. See `docs/agents/domain.md`.
