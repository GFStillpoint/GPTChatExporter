# Architecture

Composition: SwiftUI RootView → ExportState (task orchestration) → ConversationCore (contracts / parser), ArchiveSource (read-only local inputs), ExportEngine (format/packaging). BrowserSession owns WebKit and is isolated from the core. No module except BrowserSession uses WebKit. Local archive resolution is injected as a closure; ExportEngine never accesses network. DebugJournal accepts a closed set of enum events, bounded integer counts/status and enumerated failure codes, and elapsed seconds. It never accepts arbitrary strings or payloads.

All input conversion funnels through ConversationParser; export uses one Exporter pipeline for single/multiple/merged selections. Source data are untrusted. No archive-controlled paths are extracted, and source size limits are explicit. Use official ZIP or JSON independently of browser sessions.

Roadmap/verification: physical login tests; authorized data-source interface compatibility; attachment reference fidelity; batch/project catalog support where authorized; improve streaming, cancellation during compression, cleanup after process death, localization, split output, recovery and schema validation. No claims of full remote history verification; the current implementation checks local structural integrity only. No raw export until credential/hidden-field policy is settled.

Upstream research: https://github.com/pionxzh/chatgpt-exporter (data tree vocabulary, no code copied); https://github.com/unixwzrd/LogGPT (archive design, no code copied); https://github.com/weichsel/ZIPFoundation (linked dependency, MIT); https://github.com/yonaskolb/XcodeGen (build tool, MIT). Apple's WebKit and SwiftUI are system frameworks. All samples are synthetic.

0.1.1: ConversationCapture observes ordinary same-origin fetch responses only when enabled. BrowserSession requests a bounded snapshot; flat responses with outstanding pagination are rejected by ConversationCore. Localization resources are independent of the exporter. No auth replay or token handling.

0.1.2: debug share presentation is driven by an identifiable, validated file rather than separate URL and Boolean state. PaginationAssembler is isolated in ConversationCore and accepts only a uniquely connected, consistent chain of normally loaded pages with both endpoints confirmed. Disjoint pages are rejected; no requests are replayed.

0.1.3: replaces overlap-only web capture with cursor-linked, user-initiated pagination (existing website request context, no independent authentication). The legacy mapping path remains. The JS adapter has isolated synthetic tests, and the Swift parser/exporter remains shared. Reference: https://github.com/ThierryAbalea/chatgpt-conversation-export (extension/popup.js and docs/format.md; independently implemented; no code copied). No real conversation fixtures.

0.1.4: introduces read-only metadata preflight, explicit confirmation, phase-driven export task, in-app minimization and restoration, progress by pages/records/files, and stage-aware error handling. Browser navigation is locked only while reading the web source to prevent invalidating the request context. No fabricated total. Completed scan data are reused. Retry does not resume partial remote pages; parsed complete data are retained after a file-writing failure.

0.1.5: MessageVisibility centralizes role/recipient/channel and conservative connector-envelope filtering. Legacy standardized files can be cleaned on import; new output carries a visibility policy marker so legitimate final JSON is not reclassified. Compact JSON retains text verbatim. ExportTaskView separates task presentation from orchestration; unsupported web attachment toggles are hidden. The icon is original, deterministic, and generated locally by the build script. No real user export is used in tests or committed.

0.1.6: replaces the previous geometric icon with the approved AI-and-dialogue artwork. The checked-in 320 px monochrome JPEG is derived from the approved image; the build converts it to an opaque 1024 px icon. The icon script does not change export behavior. No user data included.

0.1.7: separates native document saving from sharing, records save completion without logging paths, uses a compact task entry and expandable task sheet, and protects unsaved artifacts against replacement. The approved icon is unchanged. GitHub CI publishes a versioned unsigned Debug prerelease only after tests and build succeed.
