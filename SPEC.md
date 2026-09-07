# slowprint System Specification

## §G Goals

1. Provide macOS 26 Tahoe virtual IPP printer named `slowprint`.
2. Accept PDF print job once. Slice one destination job per physical sheet. Never resend full source PDF.
3. Pace destination jobs with user delay. Keep UI responsive.
4. Route to any configured macOS printer except slowprint instances.
5. Expose duplex, input tray, media type, and quality. Allow printer adapters to add settings.
6. Install per user without admin when possible. Produce signed, notarized DMG and PKG.
7. Use Swift 6.3 stable, strict concurrency, typed models, SwiftUI, PDFKit, CUPS, and nonblocking network I/O.
8. Register the slowprint queue automatically so it appears in standard macOS print dialogs without a manual System Settings step.
9. Keep printing available after the configuration app quits by running the print service as a per-user background agent.

## §C Constraints

1. Target macOS 26 only. No compatibility code for older macOS or Swift.
2. Runtime must not invoke `lp`, `lpr`, `lpstat`, `osascript`, shell, or Python.
3. Runtime dependencies limited to Apple/system frameworks and exact SwiftNIO 2.101.3.
4. Source PDF remains in memory through configurable limit, then spills to owned temporary file. Each child PDF contains only next sheet pages.
5. Automatic duplex hardware cannot pause between front and back. `impression` pacing charges one delay unit per side after sheet exits; `sheet` pacing charges one unit per sheet.
6. Slowprint server accepts PDF only. Unsupported document formats receive IPP client error.
7. Queue executes serially to preserve page order and thermal delay.
8. Signing credentials come only from keychain or environment. Repository contains no identity, team ID, password, or API key.
9. Long work runs outside `MainActor`. UI updates run on `MainActor`.
10. Repository changes preserve Apache-2.0 licensing and SwiftPM reproducibility.
11. Runtime queue registration uses in-process CUPS administration APIs and may request macOS printer-administration authorization. Runtime never spawns `lpadmin`; package installation does not create a queue without a live agent.
12. Background execution uses an embedded `SMAppService` LaunchAgent. It never installs a privileged daemon or launches a script.

## §I Invariants

1. Destination catalog excludes queue/service whose stable ID, name, URI, or make/model identifies slowprint.
2. Simplex plan contains one source page per child. Duplex plan contains two consecutive source pages per child except final odd page.
3. Every child is submitted once, reaches terminal destination state, then next child may start.
4. Delay occurs only between children, never after final child. Sheet delay = configured delay. Impression delay = configured delay multiplied by child page count.
5. Cancellation stops future child submission, cancels active destination job when possible, and deletes owned temporary payload.
6. IPP response preserves request ID and emits operation attributes before job/printer attributes.
7. Configuration rejects unavailable destination or unsupported selected capability before source job enters printing state.
8. Printer setting adapter selection is deterministic: highest priority matching adapter wins; generic adapter always exists.
9. CUPS bridge owns and frees every copied destination, capability, option, HTTP connection, and job array.
10. App can start, stop, and restart listener without blocking main thread or leaving bound port/service registration.
11. Persisted config decodes defensively. Invalid or obsolete choices fall back to supported defaults.
12. Release pipeline verifies signature, submits notarization, staples ticket, and assesses artifact before success.
13. Configuration app bundle declares and contains slowprint ICNS; running GUI assigns it for Dock and window identity. Background-only helper requires no icon.
14. Pause duration uses one native numeric Stepper labeled `Seconds`, aligned as a standard Form row, constrained to 0–3,600 seconds, with no duplicate visible unit label.
15. The IPP listener uses fixed loopback address `127.0.0.1:8631`. Registration creates or repairs one permanent, unshared `slowprint` queue using the bundled driverless queue descriptor. An unrelated conflicting queue produces an actionable error and is never overwritten.
16. Standard Core Printing must instantiate the registered queue, and Preview’s printer popup must expose it as `slowprint`. A temporary/discovered CUPS destination or `lpstat` visibility alone does not satisfy registration.
17. The LaunchAgent solely owns the IPP listener, print coordinator, source payloads, and virtual queue. Closing or quitting the SwiftUI app does not interrupt it.
18. Agent start binds the listener before adding the queue. Controlled stop removes the queue before agent termination. If the agent is unreachable, the app unregisters it and removes an owned stale queue as fallback.
19. App and agent exchange health, job snapshots, cancellation, and graceful-stop requests through a same-user native XPC service. Runtime control never uses shell commands or polling files.
20. Start/stop intent persists. A stopped agent stays stopped across app launches; an enabled agent starts at login and loads shared persisted print configuration for each accepted source job.
21. Packaging scratch app bundles live only under a hidden build directory, and the shipped app prohibits multiple simultaneous GUI instances so one installed slowprint app is the only user-visible configuration surface.
22. Closing the last configuration window terminates the GUI process without stopping or unregistering the background agent.
23. Configuration controls remain disabled until saved settings load, then mutate observable state synchronously. Persistence writes execute in edit order off main thread; termination flushes latest queued write.
24. Outer bundle declares `LSUIElement`; GUI restores regular activation only while windows remain open. Agent sources import no AppKit; nested helper bundle declares distinct identifier and `LSBackgroundOnly`, including after PDFKit initializes. Helper preserves existing printer UUID and shared configuration path across migration.

## §V Verification

1. Unit test destination filtering with name, URI, model, and stable-ID variants.
2. Unit test simplex, even duplex, odd duplex, sheet delay, impression delay, zero delay, and no trailing delay.
3. Unit test coordinator ordering, completion wait, failure stop, cancellation, and mock sleeper timing.
4. Unit test IPP encode/decode round trips, repeated values, request-ID preservation, truncated input, bad tags, and PDF validation.
5. Unit test memory payload and spill payload cleanup.
6. PDFKit tests assert child page counts and source order for simplex and duplex.
7. Capability tests cover generic AirPrint mapping, HP aliases, quality enum labels, adapter priority, defaults, and unknown vendor values.
8. Persistence tests cover round trip, corrupt JSON, missing destination, and obsolete setting.
9. Integration test starts listener on loopback, sends Get-Printer-Attributes and Print-Job, and observes accepted job.
10. `swift test`, release build, strict-concurrency compile, app bundle validation, and shell lint pass.
11. Packaging dry run produces app, DMG, and PKG without secrets. Signed release path requires environment identities and notary profile.
12. Notarize mode without an Installer identity removes any same-version PKG before release work and leaves no PKG at that path; with an Installer identity it produces the signed, stapled PKG.
13. Packaging test converts the checked-in 1024×1024 icon master into a multi-resolution ICNS, installs it in a temporary app bundle, and validates the declared icon resource.
14. Source regression test requires the formatted, bounded native Stepper and rejects the nested titled TextField or a separate lowercase `seconds` label.
15. Mocked tests cover first registration, duplicate registration, retry after failure, and changed registration. An installed-app test verifies one permanent queue remains usable across an app restart on the fixed port.
16. `TestV16_CorePrintingQueue` rejects `CUPS-Create-Local-Printer`, requires permanent `CUPS-Add-Modify-Printer` registration with the bundled descriptor, and live release verification requires non-nil `NSPrinter(name: "slowprint")` plus a `slowprint` item in Preview’s printer popup.
17. `SlowprintAgentRuntimeTests` mock listener and queue dependencies to prove bind-before-add, remove-before-stop, failed-start cleanup, and idempotent stop.
18. `SlowprintAgentControllerTests` mock service registration, XPC, and queue removal to prove persistent start intent, graceful stop, and stale-queue fallback.
19. `TestV19_LaunchAgentPackaging` requires the embedded helper executable, LaunchAgent plist, `BundleProgram`, same-user Mach service, nested signing, and no package-time queue creation.
20. Live release verification proves the agent, loopback listener, and queue survive UI termination; stopping through the UI removes the queue and terminates the agent; restarting restores both without printing a page.
21. `SlowprintAgentControllerTests.firstRegistrationAcceptsTahoeNotFoundStatus` proves an unregistered Tahoe agent reporting `.notFound` still attempts registration before declaring the bundle invalid.
22. `TestV22_SigningIdentityDiscovery` proves packaging selects available Developer ID Application and Installer identities from the keychain without embedding a developer name or team ID, and warns when falling back to an ad-hoc signature that Tahoe cannot launch as an `SMAppService` agent.
23. `XPCRequestDeadlineTests` prove an unresponsive registered agent cannot indefinitely block graceful stop, unregister, or stale-queue cleanup.
24. `TestV24_DestinationImageableArea` proves the virtual queue PPD derives every advertised media dimension and imageable rectangle from the configured destination, and a destination change refreshes the registered queue geometry without fixed slowprint margins.
25. `TestV25_SingleVisibleApplication` requires hidden packaging scratch output, cleanup of the obsolete visible build bundle, and the `LSMultipleInstancesProhibited` app declaration.
26. `TestV26_ApplicationTermination` requires last-window close termination and a delayed termination reply that flushes configuration without stopping the background service.
27. Persistence tests use a delayed mock store to prove queued snapshots save in edit order and flush leaves the latest Seconds value on disk; a source regression test rejects an asynchronously scheduled delay binding.
28. `TestV28_BackgroundAgentDockPolicy` requires the `LSUIElement` bundle declaration, the GUI's explicit promotion to regular activation plus activation at launch, and no AppKit import anywhere in agent sources.
29. A live `SlowprintCUPSTests` scaffold test decodes capabilities and media geometry for a configured destination through the Swift CUPS bridge, exercising scheduler connection, destination info, and fixed-size media-name decoding.
30. `TestV30_AgentBundleIdentity` checks nested helper identity, background policy, LaunchAgent executable path, synchronized versions, and built-bundle signatures. Live release check initializes agent PDFKit without printing, then repeatedly opens/closes GUI through Launch Services; agent keeps distinct identity, listener, queue, and no Dock tile.
31. `TestV31_PersistedPacing` saves ordered UI-style snapshots to JSON, reads through separate agent store, and checks actual coordinator event order for zero/fractional/180/3,600-second delays, all duplex modes, both pause bases, completion-before-delay, and no trailing pause. Edits after acceptance affect future jobs only.
32. `TestV32_ConfigurationStartup` suspends initial load, verifies loading state, then edits model and flushes termination; fresh model reloads latest delay, duplex, and pause basis. View regression requires controls disabled during loading.
33. Built helper retains `slowprint-agent` code-signing identifier while its bundle identifier differs from GUI. `TestV30_AgentBundleIdentity` checks signature identifier; live upgrade verifies existing SMAppService launch constraints still accept helper.

## §T Tasks

| ID | Status | Goal |
|---|---|---|
| T1 | x | Create SwiftPM scaffold, system bridge, policy docs, license, and repo tooling. |
| T2 | x | Implement typed core models, settings adapters, scheduling, payload ownership, and persistence. |
| T3 | x | Implement IPP codec, HTTP server, and job registry. |
| T4 | x | Implement PDFKit slicing, CUPS discovery/submission, and paced coordinator. |
| T5 | x | Implement SwiftUI configuration, job monitoring, lifecycle, and destination controls. |
| T6 | x | Implement mocks and full unit/integration test suite. |
| T7 | x | Implement bootstrap, user install, app/DMG/PKG build, signing, notarization, and release checks. |
| T8 | x | Verify clean build/tests/artifacts and finish user/contributor documentation. |
| T9 | x | Implement automatic queue-registration foundations and stable listener addressing. (§I15, §V15) |
| T10 | x | Replace temporary discovery with permanent Core Printing registration. (§I15, §I16, §V16) |
| T11 | x | Move listener and queue ownership to a persistent per-user LaunchAgent with native XPC lifecycle control. (§I17–§I20, §V17–§V20) |
| T12 | x | Mirror the selected destination’s media geometry in the virtual queue and refresh it when the destination changes. (§I16, §V24) |
| T13 | x | Eliminate duplicate indexed app copies, make GUI termination deterministic, and persist the latest settings edit before exit. (§I21–§I23, §V25–§V27) |
| T14 | x | Keep the background agent out of the Dock while the GUI claims Dock and menu-bar presence only for its own lifetime. (§I24, §V28) |
| T15 | x | Rewrite the C CUPS bridge as memory-safe Swift in `SlowprintCUPS` over a `CCUPS` system-library import of system libcups, preserving bridge ownership semantics. (§I9, §V29) |
| T16 | x | Isolate LaunchAgent bundle identity, preserve invisible background printing, and verify settings from UI model through disk to coordinator. (§I20–§I24, §V30–§V33) |

## §B Bugs

| ID | Date | Root cause | Recurrence guard |
|---|---|---|---|
| B1 | 2026-07-24 | Optional-PKG notarization skipped creation but did not remove a stale unsigned same-version PKG from `dist`. | V12 |
| B2 | 2026-07-24 | The bundle declared no app icon and packaging copied no icon resource, so macOS used its generic executable icon. | V13 |
| B3 | 2026-07-24 | A titled TextField nested inside LabeledContent rendered a second label in the value column, wrapping `Seconds` and duplicating a separate unit string. | V14 |
| B4 | 2026-07-24 | Bonjour advertisement alone did not create a configured macOS print destination, so Preview had no guaranteed `slowprint` queue to enumerate. | V15 |
| B5 | 2026-07-24 | `CUPS-Create-Local-Printer` produced a discovered temporary destination that Preview filtered and CUPS later garbage-collected; verification checked only `lpstat`, not Core Printing. | V16 |
| B6 | 2026-07-24 | Tahoe reported an embedded agent with no Background Task Management record as `.notFound`; the controller rejected it before attempting first registration. | V21 |
| B7 | 2026-07-24 | Replacing an already registered app with an ad-hoc signed development bundle passed static signature verification but left Tahoe’s embedded `SMAppService` helper unable to satisfy its managed launch constraint. | V22 |
| B8 | 2026-07-24 | A registered Mach service that launchd could not spawn left the XPC request pending forever, so Stop never advanced to unregistering the agent or removing its stale queue. | V23 |
| B9 | 2026-07-24 | The static virtual-queue PPD advertised 18-point side and 36-point vertical margins instead of the selected destination’s imageable area, so Preview shrank Letter pages to about 92 percent or cropped them in fill mode. | V24 |
| B10 | 2026-07-24 | Release packaging assembled `build/slowprint.app` in a non-hidden repository directory, so Spotlight and Launch Services indexed it alongside the installed app. | V25 |
| B11 | 2026-07-24 | Two independently launchable app copies made quitting one GUI appear ineffective, while closing its last window intentionally left the configuration process alive with no visible distinction from the background agent. | V26 |
| B12 | 2026-07-24 | The Seconds binding deferred both its observable mutation and whole-configuration save into unordered unstructured tasks, and termination did not flush pending work, allowing an older/default snapshot to reappear after edits or relaunch. | V27 |
| B13 | 2026-08-05 | The agent executable ran inside the `APPL` bundle whose Info.plist lacked `LSUIElement`; its first print job pulled AppKit in through PDFKit, checked the process into Launch Services as a Foreground app, and the KeepAlive daemon held that Dock tile permanently. | V28 |
| B14 | 2026-09-07 | PDFKit registered agent under GUI bundle identifier; Launch Services redirected app opens to background process and returned -600, displaying “The application ‘slowprint.app’ is not open anymore.” | V30 |
| B15 | 2026-09-07 | Settings controls accepted edits before asynchronous initial load returned; loaded snapshot could overwrite those edits. Existing ordered persistence and pacing arithmetic verified correct. | V31, V32 |
| B16 | 2026-09-07 | Nested helper signing defaulted to new bundle identifier, but macOS retained old signing identifier in SMAppService launch constraint and rejected upgraded executable. | V33 |
| B17 | 2026-09-07 | Signature regression check used early-exiting `rg -q` under `pipefail`; producer could receive SIGPIPE despite matching identifier. Consume complete signature output. | V33 |
