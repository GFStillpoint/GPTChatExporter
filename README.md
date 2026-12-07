# GPTChatExporter

Native, local-first iOS conversation export utility. Development preview (0.1.7); no signed binary is supplied. Download the unsigned Debug IPA from [GitHub Releases](https://github.com/GFStillpoint/GPTChatExporter/releases).

## Use
- Open ChatGPT in the embedded WebKit browser. Authentication is managed by the website.
- Import an official ChatGPT data export (ZIP or conversations JSON), or compatible JSON; select conversations, choose attachment options, export to Files or share.
- Experimental current-conversation export is disabled by default. Enable only if you have authorization for programmatic extraction under applicable service terms. After refreshing the conversation, the web source uses a request context already established by normal website navigation, and retrieves earlier pages sequentially when the export is explicitly started. The request context stays in the page; it is never logged, persisted, or transferred to the native app. No login bypass or independent token acquisition. It stops on permission, rate-limit, schema, size, cursor, or timeout errors. Simplified Chinese is the default app interface; English is available in Settings.
- Debug builds include **Export diagnostics** in the menu. Diagnostic JSON contains only enumerated events, status codes and counts, never URLs, conversation text, titles, identifiers, cookies, tokens or raw errors.

- Export first checks the current conversation without fetching earlier pages. Choose Start export or Scan full history first. The scan reuses the results, reports exact totals only when established, and the task may be minimized within the app. While web history is being read, keep the current page open; iOS background suspension is not supported. Errors retain their stage and counts; retry begins from the initial page unless a complete scan is already available.

- The default visible transcript excludes internal tool calls and tool output. Legacy exports are cleaned using a conservative connector-envelope signature; visible final replies and user code are kept. JSON is compact; results report file size. The app icon uses the approved monochrome AI-and-dialogue artwork in Design/AppIcon.jpg, converted to an opaque 1024 px PNG during build. The development artwork source is a reduced-resolution copy.

- The task sheet can expand from medium to large, and the browser toolbar shows one task entry while busy. Save to Files uses the native document picker; sharing is separate. Successful saves are acknowledged, and only unsaved artifacts require replacement confirmation.

## Build
iOS 17+, Xcode, XcodeGen. Run `swift Scripts/generate-app-icon.swift` and `xcodegen generate` then build the GPTChatExporter scheme. `swift test` tests the platform-neutral packages. GitHub Actions builds an unsigned Debug IPA; it must be signed before device installation. The workflow also runs unit tests.

## Preview limitations
Live login and endpoint compatibility require real-device testing; private endpoints are not public supported APIs. Official archive import is independent. Live export does not enumerate the account or fetch attachment bytes. For local archive attachments, only exact exporter-relative paths or unambiguous filename matches are included; missing assets are explicitly recorded. The preview exports standard JSON and optional ZIP; raw JSON, project enumeration, resumable downloads, split files and advanced legacy formats are not implemented yet. A JSON export is not a complete account backup, and hidden reasoning/system messages are deliberately excluded.

No analytics, backend, third-party model or persistent conversation library. User-selected iCloud storage is controlled by iOS. See Docs/Architecture.md and Docs/Privacy.md.
