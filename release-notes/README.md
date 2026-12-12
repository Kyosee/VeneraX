# Release Notes (multi-language)

Each release ships **two** changelog files in this directory, one per language:

- `v<X.Y.Z>.en.md` — English (fallback for any non-Chinese locale)
- `v<X.Y.Z>.zh-CN.md` — Simplified Chinese

The file name version **must** match the git tag exactly (e.g. tag `v2.0.7`
→ `v2.0.7.en.md`). The app reads these at the tag-pinned raw URL:

```
https://raw.githubusercontent.com/Kyosee/VeneraX/<tag>/release-notes/<tag>.<lang>.md
```

## How the app uses them

Commit both files **before tagging**. The update dialog fetches the new
version's notes from the tag (`_fetchChangelog` in `about.dart`). The offline
reader under **Settings → About & help → Version and updates → Changelog**
opens the installed version's bundled notes directly. Earlier stable versions
and dates come from the bundled `CHANGELOG.md`, not from a directory listing:
the index is generated after publication and may not include this build yet.

Both readers use `zh-CN` for Chinese and `en` otherwise, with English as the
fallback. `parseAppChangelog` in `lib/foundation/app_update.dart` keeps section
headings and list items but omits the document title and comparison footer.
Write one user-facing change per `- ` bullet. Skip unrelated README or repository
maintenance; include changes to the User Agreement or Disclaimer.

After setting the candidate version in `pubspec.yaml`, run
`flutter test --no-pub test/changelog_page_test.dart test/app_update_changelog_test.dart`
to verify the bundled notes and parsing before release.

## CHANGELOG.md

`CHANGELOG.md` (Chinese) and `CHANGELOG_EN.md` (English) at the repo root are
generated from these files by `.github/scripts/gen-changelog.mjs`, in the
`Update_Changelog` job after each stable release. Only published stable
releases are listed. Edit the files here, never the generated ones; the next
stable release rewrites both.

## GitHub prerelease titles

Use `v<version> <stage> <number> (<platforms>)`, for example
`v3.0.2 Beta 2 (Android & HarmonyOS)` or
`v2.3.12 Test 1 (HarmonyOS)`. Write Alpha, Beta, RC or Test as
indicated by the version. Omit the number if the prerelease has none.
List platforms with an installable package in the order Android, HarmonyOS,
iOS, Windows, macOS, Linux. Both release workflows use the same formatter.
For manual previews, pass the version and the package paths to the formatter.

```sh
node .github/scripts/prerelease-title.mjs 3.0.2-beta.2 release-assets/*
```

## GitHub Release body

The release body should link to both language files so users on the web can
switch language. See the `venera-release` skill for the exact body template and
publishing flow.
