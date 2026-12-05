# IPA Finder (iOS)

Paste or share **any app link** and IPA Finder finds a **legit, sideloadable IPA** – or **builds one from open source** with your free [IPA Factory](https://github.com/Bobbykelvin11/ipa-factory) on GitHub Actions. Everything downloads **inside the app** (live log, progress, speed, cancel / resume) into Files; then Open in… AltStore / SideStore or send it to Sideloadly.

Bundle id `com.bobbymedia.ipafinder` · iOS 16+ · unsigned IPA for AltStore / SideStore / Sideloadly · Bobby Media Co.

## Downloads inside the app + any GitHub link (v1.2)

Paste a link in Find or Downloads, or share it to IPA Finder from Safari / GitHub – the download starts by itself and you watch every step: `Checking GitHub releases…` → `Found iSH.ipa (4.6 MB) in builds/813` → progress bar, size, speed, time left → `Saved iSH.ipa`. IPA Finder never sends you to Safari, the App Store or another app to download: files come through a background `URLSession` (keeps going when you switch apps, Cancel keeps the partial file so Resume continues), are checked to be real IPAs, and land in `Documents/IPAs` (Files → On My iPhone → IPA Finder). The **Downloads** tab lists them with size, Open in… (share sheet → AltStore / SideStore / AirDrop), Save to Files and delete. Web pages (build logs, token page, App Store pages) open in an in-app browser sheet; links to other apps are ignored.

**Any GitHub link** – repo, `/releases`, a release tag, a `releases/download/…/x.ipa` asset, a `blob/` or `raw/` .ipa, `raw.githubusercontent.com`, an Actions run or an artifact – goes through `GitHubIPAFinder` in this order:

1. **Release assets** – the tag you linked, else the latest stable release, then the others: iPhone `.ipa` files (tvOS / macOS / visionOS builds and `dSYM` zips skipped) and `.zip` assets that contain an IPA (unzipped in the app with ZIPFoundation).
2. **Files in the repo** – the recursive tree is scanned for `.ipa` / `.ipa.zip`, downloaded via the raw link.
3. **Blob / raw links** are converted to direct downloads.
4. **GitHub Actions artifacts** of the latest successful runs (logs / test results skipped). GitHub only serves these to signed-in users, so they need the GitHub token from Settings (a fine-grained token can read public repos); the app gets the signed link and unzips the IPA (or re-packs a bare `.app` into `Payload/`).

One clear file → downloads straight away; several (e.g. Free + Pro in one release) → a picker with version and size. Nothing on GitHub → the normal resolver (other sources, **Build IPA** with IPA Factory). Finished factory builds now download their IPA automatically. The token also lifts GitHub's 60-requests-an-hour limit; when that limit is hit the app says so.

Code: `Shared/Core/{GitHubLink,GitHubIPAFinder}.swift`, `Shared/Zip/IPAExtractor.swift`, `IPAFinder/App/DownloadManager.swift`, `IPAFinder/Views/{DownloadViews,InAppBrowser}.swift`. Try: `swift run ipafinder-probe --github https://github.com/ish-app/ish --get`.

## Ask AI (v1.1)

The Find tab starts with a big **Ask AI: what app do you need?** box. Type a need in plain words (`free video editor`, `Spotify-like music app`, `ad-free YouTube player`) or paste a link and press Return – it searches on its own:

- **Links** go through the resolver described below.
- **Plain text** is turned into search queries (and named apps) by the AI engine, then searched **in parallel** across GitHub (repos with `.ipa` releases and repos with iOS source), the 12 trusted AltStore/SideStore sources, F-Droid (Flutter / React Native apps that can be built for iPhone) and the iTunes lookup (names the official App Store app).
- Results are ranked **ready IPA → can be built → official App Store only**. Each shows a one-line explanation, stars, last update and size, with Download / Build buttons. Progress is live ("Searching GitHub… AltStore sources… found 6").

AI engines, all free, tried in this order: **Groq** (only if you paste a free key in Settings → Ask AI search), **Apple on-device Foundation Models** (iOS 26+ with Apple Intelligence), then the **built-in keyword + synonym engine** (always on, offline). Engine answers are sanitised, and the built-in queries are merged in as a safety net.

Safety: requests for cracked / modded / tweaked / "premium unlocked" apps are refused without any network call; repos and sources with those words, SDKs/libraries, repos without a licence (for IPAs) and native-Android-only apps are filtered out.

Code: `Shared/Core/{QueryPlan,KeywordExpander,SmartSearch,SmartModels,FDroidSearch}.swift`, `IPAFinder/App/AIEngines.swift`, `IPAFinder/Views/SmartViews.swift`; tests in `Tests/IPAFinderCoreTests/SmartSearchTests.swift`. Try it from a terminal: `swift run ipafinder-probe --ask "free video editor"`.

## What each link does

| You paste | IPA Finder does |
|---|---|
| GitHub link (any kind) | Finds the IPA as described above and downloads it. If none and the repo has iOS source (Xcode project/workspace, XcodeGen `project.yml`, Flutter, React Native, `.swiftpm`) → **Build IPA**. |
| App Store link | iTunes Lookup → name, developer, bundle id. Searches the developer's own GitHub, curated AltStore/SideStore sources, look-alike open-source repos with IPA releases, and open-source alternatives. Explains that App Store apps are FairPlay-encrypted and can't be converted. |
| Google Play / F-Droid link | Reads F-Droid metadata for the source code. Flutter / React Native with an iOS folder → **Build IPA**; native Android → explains it can't become an iPhone app and searches for an iOS version / alternatives. |
| Any website | Reads the page title and its `.ipa`, GitHub, App Store and AltStore-source links, then searches by name. |
| AltStore / SideStore source (`altstore://source?url=` or JSON URL) | Lists every app in the source. |
| Plain app name | Same search as above. |

Never fetches cracked / decrypted / "++" IPAs – known piracy sites and words are blocked (`Shared/Core/Blocklist.swift`).

## Building IPAs

1. Settings → **GitHub token** → follow the 6 steps (fine-grained token, only the `ipa-factory` repo, **Actions** and **Contents** = Read and write). Stored in the Keychain.
2. On a result tap **Build IPA**. The app calls `POST /repos/{owner}/ipa-factory/actions/workflows/build-ipa.yml/dispatches` with `repo_url`, `ref`, `scheme`, `project_path`, `project_type`, `build_id`, finds the run by `build_id` in its name, polls the steps, then downloads the IPA from release `build-<build_id>`.

## Layout

- `Shared/Core` – pure Swift resolver (link classifier, GitHub / iTunes / F-Droid / AltStore / HTML parsers, project detector, factory client). Unit-tested with `swift test` (also on Linux).
- `Shared/Zip` – IPA extractor (ZIPFoundation), app target only.
- `IPAFinder` – SwiftUI app (Find, Downloads, Builds, History, Settings).
- `ShareExtension` – share sheet → `ipafinder://open?url=…` (no App Group needed).
- `Probe` – `swift run ipafinder-probe <link>` live smoke test.

CI: `.github/workflows/build-ipa.yml` (macos-15, XcodeGen, `CODE_SIGNING_ALLOWED=NO`) → artifact `IPAFinder-ipa`.
