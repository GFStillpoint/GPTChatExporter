# Privacy

No application telemetry, analytics, developer service or account credentials in source. WebKit manages website data. The experimental web source never reads cookies, local storage, session tokens or auth headers, does not initiate conversation requests, and only retains bounded conversation responses in web-page memory when explicitly enabled. The user should comply with service terms: https://openai.com/policies/terms-of-use/.

Imported copies and exports are temporary local files; Clear temporary data removes the current imported copy and current output. iOS may purge temporary files. Do not publish or attach exported conversation files to GitHub issues. Debug diagnostics are opt-in, local-only, separate from conversation exports and restricted to enums, allowlisted failure codes, counts, coarse OS version, build version and elapsed time. Review diagnostics before sharing. Website traffic goes directly to the website and its own services. Files saved to a cloud provider are governed by that provider.

Known development limitations: temp files from prior tasks can persist until OS cleanup; strict cleanup on relaunch is a pending improvement. No real user data is used in CI.
