---
name: validate-nuget-package
description: 'Pack and validate Joshooaj.FFmpeg.Packages NuGet packages. Use when checking a .csproj or .nupkg, verifying NuGet layout, RID native assets, nuspec metadata and dependencies, package size, or release readiness after packaging, MSBuild, version, or runtime changes.'
argument-hint: '<project path, package ID, changed, or all>'
user-invocable: true
disable-model-invocation: false
---

# Validate NuGet Package

Validate package production and archive contents, not only whether MSBuild exits successfully. Follow the current repository constraints in [AGENTS.md](../../../AGENTS.md).

## Scope

Interpret the argument as follows:

- A `.csproj` path: validate that project.
- A package ID: find the unique project whose `<PackageId>` matches it.
- `changed`: validate package projects changed relative to `HEAD`; include projects owning changed `build/`, `runtimes/`, license, or package metadata files.
- `all`: validate every checked-in package project under `src/`.
- No argument: validate the package project implicated by the current request or changed files. If that is ambiguous, ask the user to choose a project or `all`.

Never validate deleted projects found only in stale search indexes, documentation, or generated output. Confirm every selected project exists in the current working tree.

## Procedure

1. Read the selected project files and classify each package:
   - RID-native: package ID ends in a standard RID such as `.linux-x64` or `.win-arm64`.
   - Shared or BuildTools: package contains reusable MSBuild assets and no native payload.
   - AutoGen or integration: package composes bindings and internal package dependencies.
2. Record the expected package ID, version, target framework, package references, build assets, RID, license, and packed files from the project XML. Use an XML parser or MSBuild evaluation where practical; do not infer metadata with fragile line matching.
3. Run `dotnet pack <project> -c Release` for each selected project. Stop validation for a project if restore or pack fails, but continue other explicitly selected projects.
4. Locate the exact non-symbol `.nupkg` produced by that invocation. Prefer the path reported by MSBuild; otherwise select by expected package ID and version under that project's output. Do not inspect an older archive.
5. Open the `.nupkg` as ZIP data using a structured archive API. Do not rely only on formatted `unzip` output.
6. Parse the embedded `.nuspec` as XML and compare it with the evaluated project metadata.
7. Apply the common and package-type checks below.
8. Report results using the required format. Do not modify product files while validating unless the user explicitly asked for fixes.

## Common Checks

Treat these as failures:

- The archive is missing, corrupt, empty, or does not match the expected package ID and version.
- The `.nuspec` is missing, duplicated, malformed, or disagrees with project ID/version/license metadata.
- Archive names are absolute, contain `..`, use backslashes, or collide after case-insensitive normalization.
- A declared packed file, package README, license file, `.props`, or `.targets` file is absent.
- A pure MSBuild package unexpectedly contains managed assemblies under `lib/` or `ref/`.
- An internal `Joshooaj.FFmpeg.*` dependency has no current project and is not explicitly documented as an external published dependency.
- An internal dependency version disagrees with the corresponding checked-in project version.

Treat these as warnings unless repository policy says otherwise:

- Package versions are inconsistent across the selected package graph.
- The package contains unexplained root entries or files not declared by the project.
- Documentation describes a package ID, RID, version, or layout that the archive does not provide.
- Package size increased materially from a comparable existing artifact. Always report compressed archive size and total uncompressed size; do not invent a hard limit.

## RID-Native Checks

For `Joshooaj.FFmpeg.<LGPL|GPL>.<rid>` packages, require:

- Exactly one payload root at `runtimes/<rid>/native/`, matching the RID suffix in the package ID.
- At least one native library with the platform-appropriate extension: `.so` or `.so.*` for Linux, `.dll` for Windows, `.dylib` for macOS.
- No native payload for any other RID.
- `lib/netstandard2.0/_._` and no managed assembly.
- The package-specific MSBuild asset under `build/` when declared by the project.
- A matching RID and license entry in `assets/sources.json`, with a 64-character hexadecimal SHA-256 value and extraction glob capable of selecting the packaged library type.

Also report symlink-like library name families such as unversioned, major-version, and fully-versioned `.so` names. Do not fail merely because all variants are present.

## Shared, BuildTools, And Integration Checks

- Shared and BuildTools packages must contain their declared `build/` assets and must not acquire a `runtimes/` payload accidentally.
- Validate `.props` and `.targets` filenames and package paths exactly, including case.
- AutoGen or integration packages must contain their declared build asset and binding dependency.
- Resolve every internal dependency against current checked-in package IDs. Flag references to removed all-in-one packages or stale versions.

## Consumer Smoke Test

This test is required when `.props`, `.targets`, dependency composition, or native copy behavior changed. It is optional for metadata-only or native-payload-only validation.

1. Create a temporary SDK-style consumer project outside tracked source directories.
2. Add a package source containing the newly packed package and all required newly packed internal dependencies.
3. Reference the package by exact ID and version, then restore, build, and publish with an explicit supported `RuntimeIdentifier`.
4. Verify expected native libraries in build and publish outputs.
5. Repeat without `RuntimeIdentifier` when the targets are expected to tolerate it.
6. Remove the temporary project after collecting results.

Do not substitute a successful package build for this consumer check when transitive dependencies or MSBuild copy behavior are under test. A required smoke-test failure makes the package validation fail.

## Result Format

Lead with an overall `PASS`, `WARN`, or `FAIL`, then include one row per package:

| Package | Version | Archive | Size | Result |
|---|---:|---|---:|---|

After the table, list failures first, then warnings, each with the relevant project or archive path and the expected versus actual value. End with the commands run and whether the consumer smoke test was required and performed.

A package passes only when pack succeeds, metadata and layout checks pass, expected assets are present, and no failure remains. Warnings do not change `PASS` to `FAIL`, but the overall result must be `WARN` when any warning remains.
