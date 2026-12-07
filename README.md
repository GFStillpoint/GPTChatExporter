# GPTChatExporter

Native, local-first iOS conversation export utility. Development preview (0.1.2); no signed binary is supplied. Download the unsigned Debug IPA from the latest successful Actions run.

## Use
- Open ChatGPT in the embedded WebKit browser. Authentication is managed by the website.
- Import an official ChatGPT data export (ZIP or conversations JSON), or compatible JSON; select conversations, choose attachment options, export to Files or share.
- Experimental current-conversation export is disabled by default. Enable only if you have authorization for programmatic extraction under applicable service terms. It observes successful same-origin conversation responses already loaded by the website, without replaying requests or extracting tokens. Refresh the target conversation after enabling. For paginated captures, scroll up in the same conversation and retry. Only a complete response or a uniquely connected, consistent overlapping page chain is accepted; disjoint/ambiguous pages are rejected. Simplified Chinese is the default app interface; English is available in Settings.
- Debug builds include **Export diagnostics** in the menu. Diagnostic JSON contains only enumerated events, status codes and counts, never URLs, conversation text, titles, identifiers, cookies, tokens or raw errors.

## Build
iOS 17+, Xcode, XcodeGen. Run `xcodegen generate` then build the GPTChatExporter scheme. `swift test` tests the platform-neutral packages. GitHub Actions builds an unsigned Debug IPA; it must be signed before device installation. The workflow also runs unit tests.

## Preview limitations
Live login and endpoint compatibility require real-device testing; private endpoints are not public supported APIs. Official archive import is independent. Live export does not enumerate the account or fetch attachment bytes. For local archive attachments, only exact exporter-relative paths or unambiguous filename matches are included; missing assets are explicitly recorded. The preview exports standard JSON and optional ZIP; raw JSON, project enumeration, resumable downloads, split files and advanced legacy formats are not implemented yet. A JSON export is not a complete account backup, and hidden reasoning/system messages are deliberately excluded.

No analytics, backend, third-party model or persistent conversation library. User-selected iCloud storage is controlled by iOS. See Docs/Architecture.md and Docs/Privacy.md.
