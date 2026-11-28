# IPA Finder (iOS)

Paste or share **any app link** and IPA Finder finds a **legit, sideloadable IPA** – or **builds one from open source** with your free [IPA Factory](https://github.com/Bobbykelvin11/ipa-factory) on GitHub Actions. Download it to Files, share it, or open it in AltStore / SideStore.

Bundle id `com.bobbymedia.ipafinder` · iOS 16+ · unsigned IPA for AltStore / SideStore / Sideloadly · Bobby Media Co.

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
| GitHub repo / release | Lists `.ipa` assets from Releases. If none and the repo has iOS source (Xcode project/workspace, XcodeGen `project.yml`, Flutter, React Native, `.swiftpm`) → **Build IPA**. |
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
- `IPAFinder` – SwiftUI app (Find, Builds, History, Settings).
- `ShareExtension` – share sheet → `ipafinder://open?url=…` (no App Group needed).
- `Probe` – `swift run ipafinder-probe <link>` live smoke test.

CI: `.github/workflows/build-ipa.yml` (macos-15, XcodeGen, `CODE_SIGNING_ALLOWED=NO`) → artifact `IPAFinder-ipa`.
