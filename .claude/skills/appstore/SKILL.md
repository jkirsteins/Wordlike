---
name: appstore
description: "Investigate App Store Connect and Xcode Cloud build failures, check build status, query provisioning profiles, and perform any App Store Connect API operations. Use this skill whenever the user mentions a build number that failed, asks about Xcode Cloud CI status, wants to check App Store Connect, asks about provisioning or signing issues, or needs to query the ASC API. Also triggers for: 'why did build X fail', 'check build status', 'what happened to my CI build', 'ASC API', 'Xcode Cloud logs'."
---

# App Store Connect Operations

This skill provides tools and procedures for investigating Xcode Cloud build failures, querying App Store Connect, and diagnosing CI/CD issues.

## Prerequisites

- **API Key**: An App Store Connect API key (.p8 file) at `~/.appstoreconnect/private_keys/AuthKey_<KeyID>.p8`
- **Environment variable**: `ASC_ISSUER_ID` must be set (or you can hardcode it inline)
- For this project, Issuer ID is `7c4a2934-306b-4167-b087-30af3e9dea1c` and the app is "Wordlike" (bundle ID: `org.janiskirsteins.SimpleWordGame`, app ID: `1619500618`, Xcode Cloud CI product ID: `929D7111-08ED-4A5A-9A17-5B0787664275`)

## The `asc-api.swift` CLI tool

A bundled script at `scripts/asc-api.swift` (relative to this skill) handles JWT generation and ASC API calls. Use it instead of writing inline Swift for JWT auth every time.

```bash
# Set the issuer ID
export ASC_ISSUER_ID="7c4a2934-306b-4167-b087-30af3e9dea1c"

# Basic usage — pass any ASC API endpoint path
swift <skill-dir>/scripts/asc-api.swift /v1/apps --pretty

# Query with filters (quote the URL because of shell special chars)
swift <skill-dir>/scripts/asc-api.swift "/v1/builds?filter[app]=APP_ID&filter[version]=55" --pretty

# PATCH/POST — use --method and --body for mutations
swift <skill-dir>/scripts/asc-api.swift /v1/appStoreVersionLocalizations/LOCALIZATION_ID \
  --method PATCH \
  --body '{"data":{"type":"appStoreVersionLocalizations","id":"LOCALIZATION_ID","attributes":{"whatsNew":"Release notes here"}}}' \
  --pretty
```

Replace `<skill-dir>` with the actual path to this skill's directory (`.agents/skills/appstore` from the repo root).

## Investigating a failed Xcode Cloud build

When a user says something like "build 55 failed" or "why did build X fail", follow this procedure:

### Step 1: Find the app

```
/v1/apps?filter[bundleId]=org.janiskirsteins.SimpleWordGame&fields[apps]=name,bundleId
```

This returns the app ID (`1619500618` for Wordlike). For this project, you already know it.

### Step 2: Find the CI product

```
/v1/ciProducts?filter[app]=APP_ID&fields[ciProducts]=name,productType
```

Returns the CI product ID (`929D7111-08ED-4A5A-9A17-5B0787664275` for Wordlike).

### Step 3: Find the build run by number

```
/v1/ciProducts/PRODUCT_ID/buildRuns?fields[ciBuildRuns]=number,executionProgress,completionStatus,startedDate,finishedDate,sourceBranchOrTag,sourceCommit&sort=-number&limit=10
```

Look for the build with the matching `number`. Note the build run ID and `completionStatus`.

### Step 4: Get the build actions

```
/v1/ciBuildRuns/BUILD_RUN_ID/actions?fields[ciBuildActions]=name,actionType,executionProgress,completionStatus,startedDate,finishedDate,issueCounts
```

This shows which step failed (e.g., "Archive - iOS" with `completionStatus: FAILED`).

### Step 5: Get issues

```
/v1/ciBuildActions/ACTION_ID/issues
```

This returns high-level error messages. They're often generic (e.g., "Exporting for App Store Distribution failed. Please download the logs artifact for more information.") — you usually need the logs for the real cause.

### Step 6: Get artifacts and download logs

```
/v1/ciBuildActions/ACTION_ID/artifacts
```

This returns download URLs for:
- **XCResult bundle** (`.xcresult.zip`) — build results
- **Log bundle** (logs `.zip`) — the actual build/export logs with detailed errors
- **Archive** (`.xcarchive.zip`) — the built archive
- **Crash logs** — if any

Download the **log bundle** — it contains the real error details:

```bash
curl -sL -o /tmp/build_logs.zip "DOWNLOAD_URL"
unzip -o /tmp/build_logs.zip -d /tmp/build_logs
```

### Step 7: Find the root cause in logs

The log bundle has subdirectories for each export type (`app-store-export-archive-logs/`, `development-export-archive-logs/`, `ad-hoc-export-archive-logs/`). Each contains:

- `xcodebuild-export-archive.log` — **Check the last ~30 lines of this file first.** The actual error is usually at the end (e.g., `error: exportArchive ...`).
- `*.xcdistributionlogs/` subdirectories with:
  - `IDEDistribution.critical.log` — Authentication/signing failures
  - `IDEDistributionProvisioning.log` — Provisioning profile issues (verbose)
  - `IDEDistribution.standard.log` — General distribution steps

**Priority order for reading logs:**
1. `xcodebuild-export-archive.log` (tail) — the actual error message
2. `IDEDistribution.critical.log` — auth failures
3. `IDEDistributionProvisioning.log` (grep for "error\|fail\|couldn't find") — profile issues

## Common failure patterns

### "Automatic signing cannot register bundle identifier"
**Cause**: Xcode Cloud can't register a new App ID in the developer portal (common when adding new targets like widget extensions).
**Fix**: Manually register the bundle ID at developer.apple.com, or re-authorize the Apple ID connection in App Store Connect.

### "No profiles for 'bundle.id' were found"
**Cause**: No distribution provisioning profile exists for the bundle ID.
**Fix**: Register the App ID first, then Xcode Cloud will auto-generate the profile on the next build.

### "Unable to authenticate with App Store Connect"
**Cause**: The session proxy in Xcode Cloud failed to authenticate. Usually transient.
**Fix**: Re-run the build. If persistent, check the Apple ID connection in ASC settings.

### Build compiles but export fails for all distribution methods
**Cause**: Usually a signing/provisioning issue affecting all export types.
**Fix**: Check that all target bundle IDs are registered and have valid profiles.

## Managing App Store versions and release notes

### Check pending versions
```
/v1/apps/APP_ID/appStoreVersions?fields[appStoreVersions]=versionString,appStoreState,appVersionState&limit=5
```

Look for versions with `appStoreState: PREPARE_FOR_SUBMISSION`.

### Get localizations for a version (including What's New)
```
/v1/appStoreVersions/VERSION_ID/appStoreVersionLocalizations?fields[appStoreVersionLocalizations]=locale,whatsNew
```

Returns an array of localizations with their IDs. Use the localization ID to update.

### Set What's New (release notes)

Use `--method PATCH` with the localization ID:

```bash
swift <skill-dir>/scripts/asc-api.swift /v1/appStoreVersionLocalizations/LOCALIZATION_ID \
  --method PATCH \
  --body '{"data":{"type":"appStoreVersionLocalizations","id":"LOCALIZATION_ID","attributes":{"whatsNew":"- New feature\n- Bug fixes"}}}' \
  --pretty
```

The response will include the updated `whatsNew` field to confirm it was set. Repeat for each locale.

## Other useful queries

### List recent builds (uploaded to ASC, not CI)
```
/v1/builds?filter[app]=APP_ID&sort=-uploadedDate&limit=5&fields[builds]=version,processingState,uploadedDate
```

### Check app versions
```
/v1/apps/APP_ID/appStoreVersions?fields[appStoreVersions]=versionString,appStoreState&limit=5
```

### List CI workflows
```
/v1/ciProducts/PRODUCT_ID/workflows?fields[ciWorkflows]=name,isEnabled
```

### Get build run details with source commit
```
/v1/ciBuildRuns/BUILD_RUN_ID?fields[ciBuildRuns]=number,executionProgress,completionStatus,sourceCommit,sourceBranchOrTag
```
