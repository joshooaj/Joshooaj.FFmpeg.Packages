---
name: Fix NuGet Validation Findings
description: 'Repair FAIL or WARN findings from the repository validator and smoke tests with minimal, root-cause edits.'
argument-hint: '<validation report, package ID, project path, changed, or all>'
agent: agent
---

# Fix NuGet Validation Findings

Repair actionable findings from [validate-nuget-package](../skills/validate-nuget-package/SKILL.md) while following `AGENTS.md`.

Use the validation report in the current conversation or invocation arguments.
If absent and a package target is supplied, run validator plus required smoke tests first.
If neither exists, ask for a report or target.

## Repair workflow

1. Extract each failure and warning (package, path, expected, actual, smoke-test requirement).
2. Confirm each referenced project still exists in the current working tree. Ignore stale search-index results and generated `bin/`, `obj/`, `.cache/`, or `artifacts/` files as implementation sources.
3. Group findings by root cause. Failures are required scope; include warnings only when they share that root cause.
4. For the first group, identify the code path that controls the defect, state one falsifiable local hypothesis, and choose the cheapest check that could disprove it.
5. Make the smallest grounded edit. Preserve unrelated user changes and avoid broad version, package-graph, or documentation refactors.
6. Immediately run the focused check. If it fails, repair the same local slice and rerun before moving to another group.
7. Repeat for remaining in-scope groups, then rerun validator plus required smoke tests for all affected packages.
8. Run the required repository smoke-test scripts when dependency composition, `.props`, `.targets`, or native copy behavior changed.

Prefer repository scripts over ad-hoc validation commands:

- `./scripts/Test-NuGetPackages.ps1 -PackagePath ./artifacts -Strict -JsonReportPath ./artifacts/validation-report.json`
- `./scripts/Test-ConsumerPackage.ps1 ...`
- `./scripts/Test-NetFrameworkConsumerPackage.ps1 ...` when net48 behavior is in scope.

## Finding-specific rules

- **Package metadata or archive layout:** Fix the declaring project XML or owning build asset. Never patch a generated `.nuspec` or `.nupkg`.
- **Missing or misplaced native libraries:** Verify the RID and license entry in `assets/sources.json` before changing package items. Do not fabricate, rename, or download binaries without matching provenance and SHA-256 metadata.
- **Internal dependency mismatch:** Resolve package IDs against current checked-in projects and align explicit versions with the intended package graph. Do not restore a removed all-in-one package merely to silence validation.
- **MSBuild behavior:** Change the owning `.props` or `.targets`, preserve design-time and no-`RuntimeIdentifier` behavior, and validate both build and publish outputs.
- **Unexpected managed assembly:** Remove the source of the packed `lib/` or `ref/` assembly; retain `lib/netstandard2.0/_._` for assembly-free RID packages.
- **Documentation drift:** Update only documentation directly made inaccurate by the repair. Treat the current tree and recent Git history as authoritative over stale plans.
- **Size regression:** Identify which archive entries account for the increase. Remove only unintended duplication or payload; do not invent an arbitrary size threshold.

## Stop and ask

Ask one concise blocking question before editing when a finding requires a product decision the repository does not settle, including:

- Choosing a new selector or dependency architecture.
- Choosing which package version should become authoritative when no source of truth exists.
- Adding a new RID, license variant, or upstream artifact.
- Waiving a validator failure or checksum mismatch.

Present the smallest viable options and explain the concrete package-graph or compatibility consequence of each.

## Completion criteria

Do not report completion until:

- Every targeted failure is fixed or explicitly blocked by a user decision.
- Warnings related to a targeted failure are fixed; unrelated warnings are listed with a clear reason for deferral.
- All affected packages pack successfully.
- The validator reports no remaining targeted failure.
- Every required consumer smoke test passes.
- `git diff --check` passes and no generated output is included in the change.

## Result format

Lead with the new overall validator result. Summarize repaired root causes, affected source files, commands run, and smoke-test coverage. List deferred warnings or blockers separately.
