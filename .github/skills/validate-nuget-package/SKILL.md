---
name: validate-nuget-package
description: 'Validate Joshooaj.FFmpeg.Packages archives with repository scripts and required smoke tests after packaging, MSBuild, dependency, runtime, buildTransitive, or assets/sources.json changes.'
argument-hint: '<project path, package ID, changed, or all>'
user-invocable: true
disable-model-invocation: false
---

# Validate NuGet Package

Validate package archives and behavior, not only `dotnet pack` exit status. Follow `AGENTS.md`.

## Scope

Interpret the argument as:

- A `.csproj` path: validate that project.
- A package ID: find the unique project whose `<PackageId>` matches it.
- `changed`: validate package projects changed relative to `HEAD`; include owning package projects when changed files are under `src/`, `assets/`, or `scripts/`.
- `all`: validate every checked-in package project under `src/`.
- No argument: validate the package implied by the request or changed files; if ambiguous, ask for a project or `all`.

Never validate deleted or generated artifacts as active package sources.
Confirm each selected project exists in the working tree.

## Procedure

1. Pack selected targets into `./artifacts`.
   - Project scope: `dotnet pack <project> -c Release -o ./artifacts`
   - Full set: `dotnet pack ./Joshooaj.FFmpeg.sln -c Release -o ./artifacts`
2. Run validator: `./scripts/Test-NuGetPackages.ps1 -PackagePath ./artifacts -Strict -JsonReportPath ./artifacts/validation-report.json`
3. In scoped runs, report selected-package findings first and cross-package graph failures as out-of-scope impact.
4. Run smoke tests when `.props`, `.targets`, dependency composition, or native copy behavior changed.
5. Do not modify product files unless the user asked for fixes.

## Required checks

Treat these as failures:

- The archive is missing, corrupt, empty, or does not match the expected package ID and version.
- The `.nuspec` is missing, duplicated, malformed, or disagrees with project ID/version/license metadata.
- Archive names are absolute, contain `..`, use backslashes, or collide after case-insensitive normalization.
- A declared packed file, package README, license file, `.props`, or `.targets` file is absent.
- A pure MSBuild package unexpectedly contains managed assemblies under `lib/` or `ref/`.
- An internal `Joshooaj.FFmpeg.*` dependency has no current project and is not explicitly documented as an external published dependency.
- An internal dependency version disagrees with the corresponding checked-in project version.
- Any GPL package depends on any LGPL package.

Warnings (unless policy elevates):

- Package versions are inconsistent across the selected package graph.
- The package contains unexplained root entries or files not declared by the project.
- Documentation describes a package ID, RID, version, or layout that the archive does not provide.
- Package size increased materially from a comparable existing artifact. Always report compressed archive size and total uncompressed size; do not invent a hard limit.

## RID-native checks

For `Joshooaj.FFmpeg.<LGPL|GPL>.<rid>` packages, require:

- Exactly one payload root at `runtimes/<rid>/native/`, matching the RID suffix in the package ID.
- At least one native library with the platform-appropriate extension: `.so` or `.so.*` for Linux, `.dll` for Windows.
- No native payload for any other RID.
- `lib/netstandard2.0/_._` and no managed assembly.
- The package-specific MSBuild asset under `build/` when declared by the project.
- A matching RID and license entry in `assets/sources.json`, with a 64-character hexadecimal SHA-256 value and extraction glob capable of selecting the packaged library type.

Report unversioned/major/fully-versioned `.so` name families when present; do not fail for having all variants.

## Entry and AutoGen checks

- Thin entry packages (`Joshooaj.FFmpeg.LGPL`, `Joshooaj.FFmpeg.GPL`) must contain no native payload.
- Validate `.props` and `.targets` filenames and package paths exactly, including case.
- AutoGen packages must contain declared buildTransitive assets and required dependency composition.
- Resolve every internal dependency against current checked-in package IDs and versions.

## Consumer smoke test

Required when `.props`, `.targets`, dependency composition, or native copy behavior changed.
Optional for metadata-only or native-payload-only changes.

Use repository scripts:

- `./scripts/Test-ConsumerPackage.ps1 -PackagePath ./artifacts -PackageId <AutoGen package> -PackageVersion <version> -RuntimeIdentifier <rid> -LicenseFamily <LGPL|GPL>`
- `./scripts/Test-NetFrameworkConsumerPackage.ps1 -PackagePath ./artifacts -PackageId <AutoGen package> -PackageVersion <version> -LicenseFamily <LGPL|GPL>` when net48 behavior is in scope.

Do not substitute a successful package build for this consumer check when transitive dependencies or MSBuild copy behavior are under test. A required smoke-test failure makes the package validation fail.

## Result format

Lead with an overall `PASS`, `WARN`, or `FAIL`, then include one row per package:

| Package | Version | Archive | Size | Result |
|---|---:|---|---:|---|

After the table, list failures first, then warnings, each with the relevant project or archive path and the expected versus actual value. End with the commands run and whether the consumer smoke test was required and performed.

A package passes only when pack succeeds, metadata and layout checks pass, expected assets are present, required smoke tests pass, and no failure remains. Warnings do not change `PASS` to `FAIL`, but the overall result must be `WARN` when any warning remains.
