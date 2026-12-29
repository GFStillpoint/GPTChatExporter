# GPTChatExporter

A native iPhone and iPad utility for saving a visible ChatGPT conversation as JSON. Version 0.3.1 introduces a new indigo Home Screen icon with two quotation marks. The in-app interface and export behavior are unchanged from 0.3.0. Sign the [unsigned development preview](https://github.com/GFStillpoint/GPTChatExporter/releases) before installing it.

## Export a conversation

1. Sign in through the embedded website. Web export is off by default. In Settings, enable it only for authorized use under the applicable service terms.
2. Open the conversation and let any active reply finish. Tap **Export current chat**. The bottom bar shows progress and lets you cancel. Keep the current page open while history is read.
3. Tap the file name to rename it, use **Save to Files**, or share the file. The information button shows counts, elapsed time, and a short first/last message excerpt. Closing the result keeps an unsaved file accessible from the bottom bar. Confirmed saves clear when you close the result.

The app uses the page's existing same-origin request context for a read-only sequence of earlier pages. It stops on authorization or rate-limit responses. A changed snapshot or a detected in-progress reply can require a refresh. Data already loaded in the page can be reused on an explicit retry within two minutes after a timeout or server error. No background downloads or automatic retries. Sign-in, private endpoint compatibility and performance depend on the website and network.

## Import a local archive

Use the folder button or **Import backup** in the menu. Select an official ZIP or a supported JSON file. Choose chats, enable merging if desired, and select available attachment categories for ZIP sources. An archive is indexed once for the export. Only exact exporter-relative paths and unambiguous file names are eligible. Missing files and unsupported content are reported separately. The current implementation reads up to 200 MiB per conversation JSON file and up to 500 MiB per attachment.

The visible transcript deliberately excludes hidden system content, tool traffic and private reasoning. Archived branches outside the current path are excluded. A website export includes known attachment names only. This tool does not keep a conversation library or back up an entire account.

## Build and verify

Requires iOS 17+, Xcode, XcodeGen and the packages in Package.swift. Run `swift Scripts/generate-app-icon.swift` and `xcodegen generate`, then build the GPTChatExporter scheme. The original 1024 px artwork is in Design/AppIcon.png.

Run `swift test` and `node --test Tests/WebAdapter/pagination.test.cjs`. On a macOS runner with an iPhone Simulator, `bash Scripts/check-simulator.sh` runs a synthetic 15-page offline export, verifies all 660 message IDs after saving the JSON, and captures screenshots. The offline driver is excluded from device builds. Only successful pushes to main can publish a new version. Checksums accompany releases.

Diagnostics are opt-in and local to Debug builds. See [privacy](Docs/Privacy.md) and [architecture](Docs/Architecture.md).
