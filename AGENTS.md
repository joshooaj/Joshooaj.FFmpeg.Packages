# Joshooaj.FFmpeg.Packages Agent Instructions

## Source of truth

- This is an active .NET Standard 2.0 NuGet packaging repository.
- The checked-in projects, `README.md`, `PLAN.md`, and `assets/sources.json` describe the current architecture.
- Keep changes focused on packaging, MSBuild, provenance, validation, and documentation.
- Package projects use `Microsoft.Build.NoTargets` and do not produce managed assemblies.

## Current package model

- Native packages are split by license and RID under `src/Joshooaj.FFmpeg.<LGPL|GPL>.<rid>/`.
- Supported RIDs are `linux-x64`, `linux-arm64`, `win-x64`, and `win-arm64`.
- `Joshooaj.FFmpeg.LGPL` and `Joshooaj.FFmpeg.GPL` are thin cross-platform entry packages depending on their four RID payloads.
- `Joshooaj.FFmpeg.AutoGen` composes `FFmpeg.AutoGen` with LGPL; `Joshooaj.FFmpeg.AutoGen.GPL` composes it with GPL.
- GPL packages must never depend on LGPL packages.
- `Joshooaj.FFmpeg.Shared` and `Joshooaj.FFmpeg.BuildTools` are retired and must not be reintroduced without an explicit architecture change.
- Native assets belong at `runtimes/<rid>/native/`; `_._` belongs at `lib/netstandard2.0/`.
- Keep the family version, exact internal dependency versions, FFmpeg ABI, and `FFmpeg.AutoGen` version synchronized.

## Build and validation

Pack all active projects with:

```bash
dotnet pack Joshooaj.FFmpeg.sln -c Release -o artifacts
```

- Inspect nupkg archives as structured ZIP/XML data, not only pack exit codes.
- RID payloads must contain one runtime root, native libraries, README, license, and `lib/netstandard2.0/_._`.
- Entry packages must contain no runtime payload and must use exact internal dependency ranges.
- Validate AutoGen no-RID build/run and explicit-RID publish/run behavior after bootstrap or dependency changes.
- Do not edit generated `bin/`, `obj/`, `.cache/`, or `artifacts/` output.

## Asset provenance

- `assets/sources.json` is authoritative for BtbN archive URLs, SHA-256 values, extraction roots, licenses, and native globs.
- Never accept an asset whose SHA-256 does not match the manifest.
- Keep LGPL and GPL artifacts distinct.
- `scripts/Download-Sources.ps1` is the supported staging implementation. Keep the shell script aligned or remove it if it ceases to be maintained.
- Do not claim controlled or reproducible builds until the repository records and executes the full source/toolchain pipeline described in `PLAN.md`.
