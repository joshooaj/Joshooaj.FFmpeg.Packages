# Joshooaj.FFmpeg.Packages Architecture

## Implemented package model

The release family uses version `8.1.2`, with `FFmpeg.AutoGen` 8.1.0 and the FFmpeg 8.1 ABI.

- Eight independent native payload packages: LGPL and GPL for `linux-x64`, `linux-arm64`, `win-x64`, and `win-arm64`.
- Two thin native entry packages: `Joshooaj.FFmpeg.LGPL` and `Joshooaj.FFmpeg.GPL`.
- Two binding entry packages: `Joshooaj.FFmpeg.AutoGen` and `Joshooaj.FFmpeg.AutoGen.GPL`.
- Exact internal dependency ranges prevent mixing package-family versions.
- GPL payloads do not depend on or overlap with LGPL payloads.
- Native files use `runtimes/<rid>/native/`; packages contain no managed assemblies.
- AutoGen entry packages provide transitive bootstrap source that selects the portable RID folder for no-RID builds and the output root for RID-specific publishes.
- Native entry packages copy the selected LGPLv3 or GPLv3 license to `licenses/FFmpeg/` in build and publish outputs.

## Dependency graph

```text
Joshooaj.FFmpeg.AutoGen
  -> FFmpeg.AutoGen [8.1.0]
  -> Joshooaj.FFmpeg.LGPL [8.1.2]
    -> four LGPL RID payloads [8.1.2]

Joshooaj.FFmpeg.AutoGen.GPL
  -> FFmpeg.AutoGen [8.1.0]
  -> Joshooaj.FFmpeg.GPL [8.1.2]
    -> four GPL RID payloads [8.1.2]
```

## Asset provenance

`assets/sources.json` is authoritative for the immutable BtbN release, exact FFmpeg and BtbN commits, archive names and URLs, SHA-256 values, extraction roots, native globs, license variants, and source evidence bundle hash. `scripts/Download-Sources.ps1` must verify every archive before extraction and stage only the ABI-major Linux library names needed by FFmpeg.AutoGen.

The current release selects BtbN autobuild `autobuild-2026-06-30-13-34`, FFmpeg commit `ce3c09c101c83add623774d414a9f9498caf5c25`, and BtbN commit `7a83528ea3431e9eca982a712bc3a7cd0789d5d0`. `scripts/New-FFmpegSourceBundle.ps1` preserves exact snapshots of those two repositories and maps them to all eight binary hashes. Its inventory records that external dependency sources, build logs, generated configuration, and toolchain identities remain missing; do not describe it as complete corresponding source or a reproducible build.

The current release uses checksum-pinned BtbN FFmpeg 8.1 shared builds. A future controlled-build pipeline should replace third-party archives only when it records, for every RID and license variant:

- FFmpeg commit and submodule/source revisions.
- Configure flags and enabled external libraries.
- Compiler, linker, SDK, and container/toolchain versions.
- Build logs, source archive, corresponding-source offer, and reproducible artifact hashes.
- Automated license and binary dependency reports.

Controlled builds and legal review remain release-hardening goals; do not describe the current BtbN-based artifacts as reproducibly built by this repository.

## Monthly update policy

The scheduled workflow runs on the second day of each month and selects the final BtbN autobuild from the previous UTC calendar month. Manual dispatch accepts an explicit `YYYY-MM` month for recovery and backfill. Selection is based on release timestamps rather than mutable `latest` asset names.

Discovery must produce an immutable release tag, exact FFmpeg and BtbN commits, a stable FFmpeg.AutoGen version, and all eight required assets with SHA-256 digests. Failure produces a structured blocked report, a retained discovery artifact, and an open blocker issue instead of changing package metadata. An already-applied release is a successful no-op.

A ready candidate advances the synchronized family version, generates the immutable manifest and source evidence bundle, updates constrained documentation fields, stages checksum-verified binaries, packs and strictly validates all packages, and exercises both license families on Linux x64. The candidate report, nupkgs, validation report, and evidence ZIP are retained as workflow artifacts for 90 days. The workflow opens or refreshes a review PR and explicitly dispatches the full four-RID CI matrix.

After that PR passes CI and is merged, `.github/workflows/release.yml` provides the separate reviewed publication action. Manual dispatch must identify the exact version and originating monthly workflow run. The workflow rebuilds from `main`, repeats strict package validation and the complete four-RID consumer matrix, and requires approval through the `nuget-production` GitHub environment. NuGet.org trusted publishing provides a short-lived credential; no long-lived API key is stored. The workflow verifies the retained source evidence hash, publishes payloads before entry packages, confirms all 12 versions on NuGet.org, and creates a matching GitHub Release with packages and provenance artifacts.

## Release validation

Before publishing a version:

1. Verify all manifest checksums.
2. Pack all 12 projects in Release configuration.
3. Parse every nupkg and validate ID, version, license, dependency ranges, `_._`, README, runtime root, and native file count.
4. Test both AutoGen entry packages in a no-RID executable.
5. Publish both AutoGen entry packages for the current RID and execute them.
6. Verify native-only entry packages restore all four payload dependencies and RID publish selects one payload.
7. Push payload packages first, then native entry packages, then AutoGen entry packages.
8. Query the hosted feed and verify all package IDs and versions are present.

## Supported scope

Supported RIDs are `linux-x64`, `linux-arm64`, `win-x64`, and `win-arm64`. macOS is not supported until matching projects, manifest artifacts, downloader behavior, consumer tests, and documentation are added.

Retired `Joshooaj.FFmpeg.Shared` and `Joshooaj.FFmpeg.BuildTools` projects are not part of the release graph. Standard NuGet runtime assets and the AutoGen bootstrap replace their obsolete copy targets.
