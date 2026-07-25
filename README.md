# slowprint

slowprint is a native macOS Tahoe virtual printer that cools laser-printed media between physical sheets.

Some synthetic waterproof media can leave a laser printer warm enough that freshly fused toner blocks against the next sheet in the output tray. Toner is a thermoplastic: pressure and retained heat can make neighboring toner layers adhere even though each image is normally durable after cooling. slowprint prevents a large hot stack from forming. It receives one PDF, emits one tiny destination job per sheet, waits for that job to finish, pauses, then emits the next.

The app is designed for TerraSlate and similar synthetic laser media, but it is printer- and media-agnostic.

## Status

slowprint is a working alpha. Target platform is macOS 26 Tahoe with stable Swift 6.3.3. No compatibility work targets older systems.

The listener, permanent local-queue registration, PDF slicing, configured-printer enumeration, capability UI, paced coordinator, cancellation, user app bundle, DMG, and PKG paths are implemented. Automated tests never emit a physical page.

## Why Swift, not Rust

This decision was made before implementation. slowprint’s difficult boundaries are Apple-native: SwiftUI, PDFKit, ServiceManagement, hardened-runtime app packaging, and macOS’s bundled CUPS/Core Printing APIs. Swift calls those APIs directly with strict concurrency and ownership checking. Rust would still need substantial C and Objective-C bridging, while Slint would replace a native settings UI without improving IPP or print-system integration.

SwiftNIO is the only non-system runtime dependency. It supplies a maintained, nonblocking HTTP transport; SwiftPM pins and resolves its exact reviewed version. PDF handling and destination submission stay in Apple/system APIs.

## Why a virtual IPP printer

Automator print plug-ins can add a PDF workflow to the print panel, but they receive an exported PDF after the original print workflow and cannot reliably preserve or control printer capabilities, duplex sheet boundaries, destination completion, or a single stable virtual queue. A custom CUPS backend or executable filter would need privileged installation and depend on deprecated driver infrastructure.

slowprint instead runs a driverless IPP endpoint in a per-user background agent:

1. Launch slowprint; it registers a local `slowprint` queue with macOS automatically.
2. Select a real destination and pacing settings in slowprint.
3. Print to `slowprint` from Preview or any other PDF-capable app.
4. macOS sends the source document once.
5. slowprint slices the next one- or two-page child PDF in memory.
6. slowprint submits that child with in-process CUPS APIs, waits for terminal job state, delays, and repeats.

Queue registration uses CUPS administration APIs in process to create a permanent, unshared queue at `ipp://127.0.0.1:8631/ipp/print`. The agent asks CUPS for the selected destination’s paper dimensions and hardware imageable areas, then generates the PDF-only queue descriptor that Core Printing uses. This makes Preview’s **Print Entire Image** scaling match the real printer instead of applying slowprint-specific margins. Changing destinations refreshes that descriptor automatically. It is not a vendor driver and has no executable filter or backend. macOS may request printer-administration authorization. No runtime shell script, `lp`, `lpadmin`, `osascript`, Python process, custom backend, kernel extension, or privileged daemon is involved.

The agent is registered with Apple’s `SMAppService` framework and starts for the signed-in user at login. The configuration app communicates with it over a same-user XPC service. Quitting the app—or closing its last window—leaves printing active because only the GUI exits. Choosing **Stop slowprint** performs a graceful shutdown, removes the virtual queue, and unregisters the agent, so the queue exists exactly while its processor is available.

Configuration is saved per user in `~/Library/Application Support/slowprint/configuration.json`. Controls update immediately, disk writes are serialized in edit order, and the GUI waits for the latest pending write before exiting. Packaging uses a hidden scratch directory so development bundles do not appear as extra applications in Spotlight or Launch Services.

## Duplex pacing

`Per sheet` applies one configured delay after each completed physical sheet.

`Per impression` applies one delay unit per printed side. A two-sided child therefore waits twice the configured duration before the next sheet. Standard AirPrint/IPP gives software no way to stop an automatic duplexer between front and back; both delay units necessarily occur after that sheet exits. slowprint does not claim otherwise. If a printer later exposes a safe vendor-specific inter-side control, a printer adapter may add it.

## Printer settings

The generic AirPrint adapter exposes:

- destination printer
- simplex or long-/short-edge duplex
- input tray / media source
- paper / media type
- print quality, including printer-reported draft/economy, normal, and high/best values

Values come from the destination’s CUPS/IPP capabilities. Unknown values remain raw pass-through values instead of being guessed. HP aliases are localized by the HP adapter while preserving their original wire value. Destination submission goes through the macOS CUPS scheduler, so configured USB, shared, legacy driver-backed, and driverless IPP printers can all participate.

slowprint excludes itself from destination choices by stable ID, queue name, URI, service name, and make/model checks.

## Architecture

| Module | Responsibility |
|---|---|
| `SlowprintCore` | Typed jobs/config, pacing plans, adapter registry, persistence contracts |
| `SlowprintIPP` | Binary IPP codec, nonblocking HTTP server, job/service operations |
| `SlowprintPDF` | Memory/file source payloads and PDFKit child-document slicing |
| `SlowprintCUPS` | Destination discovery, capabilities, media geometry, queue descriptor generation, submission, and status |
| `CCUPSBridge` | Small ownership-audited C bridge over system libcups |
| `SlowprintAgentControl` | `SMAppService` lifecycle and same-user XPC contracts |
| `SlowprintAgentKit` | Agent-owned listener, coordinator, queue, and graceful shutdown |
| `SlowprintAgent` | Embedded per-user agent executable |
| `SlowprintApp` | SwiftUI configuration and live agent/job controls |
| `packaging/assets` | Original 1024×1024 app-icon master used to generate the release ICNS |

Strict Swift 6 concurrency checking is enabled. UI state stays on `MainActor`; listener, CUPS, PDF work, polling, and pacing use actors and asynchronous tasks.

## Build

### New Mac

Run:

```sh
./scripts/bootstrap.sh
```

The bootstrapper installs or requests Apple Command Line Tools when absent, installs a pinned official `just` binary in the user account, resolves SwiftPM dependencies, and runs tests. Xcode is recommended for development and required for complete Developer ID packaging/notarization tools.

### Existing development Mac

```sh
just resolve
just test
just bundle
```

SwiftPM resolves exact SwiftNIO 2.101.3 automatically, including its resolved transitive versions in `Package.resolved`. All other runtime dependencies are Apple frameworks or system libraries.

Useful recipes:

```sh
just build
just check
just install-user
just dmg
just pkg
```

`just install-user` copies the app to `~/Applications` and needs no administrator access. A PKG installs to `/Applications` and may request administrator authorization.

## Signed and notarized releases

Store notarization credentials outside the repository:

```sh
xcrun notarytool store-credentials "slowprint-notary"
```

Packaging automatically discovers a Developer ID Application identity and, when present, a Developer ID Installer identity in the current keychain. Environment variables override discovery:

```sh
export SLOWPRINT_CODESIGN_IDENTITY='Developer ID Application: …'
export SLOWPRINT_INSTALLER_IDENTITY='Developer ID Installer: …'
export SLOWPRINT_NOTARY_PROFILE='slowprint-notary'
just release 0.1.7
```

`just notarize 0.1.7` needs the Application identity and notary profile; it produces a signed, notarized, stapled app and DMG. If an Installer identity is also present, it includes the PKG.

`just release 0.1.7` requires all three identities/profile values, whether discovered or explicitly supplied, and produces both notarized containers. The release path generates a complete multi-resolution ICNS from the checked-in 1024×1024 master, embeds and validates it, signs with hardened runtime and timestamp, verifies, submits with `notarytool --wait`, staples tickets, validates staples, and runs Gatekeeper assessment. No credentials or developer identity are hard-coded.

An ad-hoc bundle can still be built on a Mac without a signing identity, but Tahoe may reject its managed `SMAppService` agent. `just install-user` automatically uses an available Developer ID or Apple Development identity so local agent testing works when either certificate is installed.

Apple notarization also requires the Developer team’s current legal agreements to be accepted. `notarytool` reports that account-side condition directly; the build cannot bypass it.

## First run

1. Launch slowprint and select a real destination.
2. Choose duplex, tray, paper type, quality, delay, and pacing basis.
3. Wait for the sidebar to report that the virtual printer is running.
4. Print to `slowprint` from Preview. It is added to the macOS printer list automatically on first launch.
5. Quit the configuration app if desired. The background agent and printer remain available.

The background agent starts at login after it is enabled. Reopen the app to change settings, inspect or cancel jobs, or choose **Stop slowprint**. Stopping unregisters the agent and removes the virtual printer; starting restores both. Slowprint uses a fixed loopback address so the same permanent macOS queue remains valid across agent restarts. If another, unrelated queue already owns the exact name `slowprint`, the agent reports the conflict instead of replacing it.

## Current intentional limits

- Source jobs must be PDF. slowprint advertises only `application/pdf`.
- Copies are advertised as one because duplicating source copies has not yet been added to the scheduler.
- Automatic duplex hardware cannot pause between front and back; impression mode scales the post-sheet pause.
- slowprint routes to printers already configured in macOS. Printer discovery/setup remains Apple’s job.

## Add printer-specific support

Most printers need no code: the generic adapter renders any standard IPP capability descriptor.

For better names or vendor controls:

1. Add a type under `Sources/SlowprintCore/PrinterAdapters/`.
2. Conform to `PrinterSettingAdapter`.
3. Match only stable make/model or device-ID evidence.
4. Return standard descriptors first, then vendor descriptors with exact wire names and values.
5. Set adapter priority above generic only as narrowly as needed.
6. Register it in `PrinterAdapterRegistry.standard`.
7. Add fixture-driven tests covering match, labels, defaults, pass-through values, and conflicts.
8. Document hardware behavior and whether option is safe with tiny jobs.

Adapters describe settings; they do not submit jobs, parse IPP, own C pointers, or mutate UI. New wire types belong in generic capability models and codec tests first.

## Testing

```sh
just test
```

Tests use protocol mocks for destinations, capability and media-geometry providers, queue refreshes, submitters, job monitors, PDF slicers, clocks, persistence, and service handlers. The V24 regression tests require generated imageable areas to match mocked destination hardware margins exactly. Loopback IPP tests do not print physical pages. Default CUPS tests enumerate only; they never submit. Live physical-print tests are intentionally absent from the default suite.

## Security and privacy

Source documents stay local. Small documents remain in memory; larger jobs spill to an owner-readable temporary file that is deleted at terminal completion or cancellation. slowprint does not upload documents or telemetry. The IPP service binds only to loopback and validates operation, content type, declared sizes, and configured limits.

## Contributing

Read [AGENTS.md](AGENTS.md) and [SPEC.md](SPEC.md). Keep changes modular, update tests with behavior, and preserve the runtime no-subprocess rule.

## License

Apache License 2.0. See [LICENSE](LICENSE) and [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md).
