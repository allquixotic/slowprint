import Foundation
import SlowprintCore
import SlowprintIPP

public enum PrintCoordinatorError: Error, LocalizedError, Sendable {
    case noDestinations
    case destinationFailed(DestinationJobState)
    case destinationStopped

    public var errorDescription: String? {
        switch self {
        case .noDestinations: "No eligible real printer destination is configured."
        case let .destinationFailed(state):
            "Destination job ended in \(String(describing: state)) state."
        case .destinationStopped:
            "Destination job stopped and needs printer attention."
        }
    }
}

public actor PrintCoordinator: IPPServiceDelegate {
    private struct QueuedJob: Sendable {
        let job: IncomingPrintJob
        let configuration: SlowprintConfiguration
    }

    private struct ActiveDestination: Sendable {
        let sourceID: SourceJobID
        let printer: PrinterDescriptor
        let jobID: DestinationJobID
    }

    private let configurationStore: any ConfigurationPersisting
    private let catalog: any PrinterCataloging
    private let capabilityProvider: any PrinterCapabilityProviding
    private let destinationPrinter: any DestinationPrinting
    private let slicer: any PDFSlicing
    private let sleeper: any PacingSleeping
    private let adapterRegistry: PrinterAdapterRegistry
    private let ippRegistry: IPPJobRegistry
    private let pollInterval: Duration

    private var queue: [QueuedJob] = []
    private var runner: Task<Void, Never>?
    private var cancelledIDs: Set<SourceJobID> = []
    private var activeSourceID: SourceJobID?
    private var activeDestination: ActiveDestination?
    private var activeSleep: Task<Void, Error>?
    private var snapshotsByID: [SourceJobID: SourceJobSnapshot] = [:]

    public init(
        configurationStore: any ConfigurationPersisting,
        catalog: any PrinterCataloging,
        capabilityProvider: any PrinterCapabilityProviding,
        destinationPrinter: any DestinationPrinting,
        slicer: any PDFSlicing,
        sleeper: any PacingSleeping = SystemPacingSleeper(),
        adapterRegistry: PrinterAdapterRegistry = .standard,
        ippRegistry: IPPJobRegistry,
        pollInterval: Duration = .seconds(1)
    ) {
        self.configurationStore = configurationStore
        self.catalog = catalog
        self.capabilityProvider = capabilityProvider
        self.destinationPrinter = destinationPrinter
        self.slicer = slicer
        self.sleeper = sleeper
        self.adapterRegistry = adapterRegistry
        self.ippRegistry = ippRegistry
        self.pollInterval = pollInterval
    }

    public func accept(
        _ submission: IPPPrintSubmission,
        sourceJobID: SourceJobID
    ) async throws {
        let configuration = await configurationStore.load()
        let document = submission.document
        let memoryLimit = configuration.memorySpoolLimitBytes
        let payload = try await Task.detached(priority: .utility) {
            try SourcePayload.create(
                data: document,
                memoryLimitBytes: memoryLimit
            )
        }.value
        let job = IncomingPrintJob(
            id: sourceJobID,
            title: submission.title,
            owner: submission.owner,
            payload: payload
        )
        queue.append(QueuedJob(job: job, configuration: configuration))
        await update(job: job, state: .queued)
        startRunnerIfNeeded()
    }

    public func cancel(sourceJobID: SourceJobID) async throws {
        cancelledIDs.insert(sourceJobID)
        activeSleep?.cancel()
        if let activeDestination, activeDestination.sourceID == sourceJobID {
            try await destinationPrinter.cancel(
                job: activeDestination.jobID,
                on: activeDestination.printer
            )
        }
        if let snapshot = snapshotsByID[sourceJobID] {
            await update(snapshot: snapshot, state: .cancelled)
        }
    }

    public func snapshots() -> [SourceJobSnapshot] {
        snapshotsByID.values.sorted { $0.receivedAt > $1.receivedAt }
    }

    public func shutdown() async {
        let pending = queue
        queue.removeAll(keepingCapacity: false)
        for queued in pending {
            cancelledIDs.insert(queued.job.id)
            await update(job: queued.job, state: .cancelled)
            try? await queued.job.payload.cleanup()
        }

        if let activeSourceID {
            try? await cancel(sourceJobID: activeSourceID)
        }
        let activeRunner = runner
        activeRunner?.cancel()
        activeSleep?.cancel()
        await activeRunner?.value
    }

    private func startRunnerIfNeeded() {
        guard runner == nil else { return }
        runner = Task {
            await self.drainQueue()
        }
    }

    private func drainQueue() async {
        while !queue.isEmpty {
            let queued = queue.removeFirst()
            await process(queued)
        }
        runner = nil
        if !queue.isEmpty {
            startRunnerIfNeeded()
        }
    }

    private func process(_ queued: QueuedJob) async {
        let job = queued.job
        activeSourceID = job.id
        defer { activeSourceID = nil }
        do {
            if cancelledIDs.contains(job.id) {
                await update(job: job, state: .cancelled)
                try await job.payload.cleanup()
                return
            }

            await update(job: job, state: .validating)
            let context = try await destinationContext(
                configuration: queued.configuration
            )
            let payload = try await job.payload.snapshot()
            let pageCount = try await slicer.pageCount(in: payload)
            let plan = try PacingPlanner.plan(
                pageCount: pageCount,
                duplex: queued.configuration.duplex,
                basis: queued.configuration.pauseBasis,
                delay: queued.configuration.delay
            )

            for sheet in plan {
                try ensureNotCancelled(job.id)
                await update(
                    job: job,
                    state: .slicing(
                        completedSheets: sheet.id,
                        totalSheets: plan.count
                    )
                )
                let childPDF = try await slicer.slice(
                    payload: payload,
                    pages: sheet.pages
                )
                try ensureNotCancelled(job.id)
                await update(
                    job: job,
                    state: .submitting(
                        sheet: sheet.id + 1,
                        totalSheets: plan.count
                    )
                )
                let destinationJob = try await destinationPrinter.submit(
                    pdf: childPDF,
                    title: "\(job.title) — sheet \(sheet.id + 1) of \(plan.count)",
                    to: context.printer,
                    options: context.options
                )
                activeDestination = ActiveDestination(
                    sourceID: job.id,
                    printer: context.printer,
                    jobID: destinationJob
                )
                await update(
                    job: job,
                    state: .waitingForPrinter(
                        sheet: sheet.id + 1,
                        totalSheets: plan.count
                    )
                )
                try await waitForDestination(
                    jobID: destinationJob,
                    printer: context.printer,
                    sourceID: job.id
                )
                activeDestination = nil

                if sheet.delayAfter > .zero {
                    await update(
                        job: job,
                        state: .cooling(
                            sheet: sheet.id + 1,
                            totalSheets: plan.count,
                            milliseconds: sheet.delayAfter.milliseconds
                        )
                    )
                    try await sleep(
                        for: sheet.delayAfter.duration,
                        sourceID: job.id
                    )
                }
            }

            try ensureNotCancelled(job.id)
            await update(job: job, state: .completed)
        } catch is CancellationError {
            await update(job: job, state: .cancelled)
        } catch {
            if cancelledIDs.contains(job.id) {
                await update(job: job, state: .cancelled)
            } else {
                await update(
                    job: job,
                    state: .failed(message: error.localizedDescription)
                )
            }
        }

        activeDestination = nil
        do {
            try await job.payload.cleanup()
        } catch {
            if !cancelledIDs.contains(job.id) {
                await update(
                    job: job,
                    state: .failed(
                        message: "Print finished, but payload cleanup failed: \(error.localizedDescription)"
                    )
                )
            }
        }
    }

    private func destinationContext(
        configuration: SlowprintConfiguration
    ) async throws -> (
        printer: PrinterDescriptor,
        options: DestinationPrintOptions
    ) {
        let printers = try await catalog.printers()
        guard !printers.isEmpty else {
            throw PrintCoordinatorError.noDestinations
        }
        let destinationID = configuration.destinationID ?? printers.first?.id
        guard let destinationID,
              let printer = printers.first(where: { $0.id == destinationID })
        else {
            throw SlowprintCoreError.unavailableDestination(
                configuration.destinationID ?? PrinterID(rawValue: "none")
            )
        }

        let capabilities = try await capabilityProvider.capabilities(for: printer)
        let settings = adapterRegistry.settings(for: capabilities)
        var valuesByWireName: [String: String] = [:]
        for (settingID, value) in configuration.selectedValues {
            guard let descriptor = settings.first(where: { $0.id == settingID }) else {
                continue
            }
            guard descriptor.choices.contains(where: { $0.value == value }) else {
                throw SlowprintCoreError.unsupportedSetting(settingID, value)
            }
            if descriptor.category != .duplex {
                valuesByWireName[descriptor.wireName] = value
            }
        }
        return (
            printer,
            DestinationPrintOptions(
                duplex: configuration.duplex,
                valuesByWireName: valuesByWireName
            )
        )
    }

    private func waitForDestination(
        jobID: DestinationJobID,
        printer: PrinterDescriptor,
        sourceID: SourceJobID
    ) async throws {
        while true {
            try ensureNotCancelled(sourceID)
            let state = try await destinationPrinter.state(of: jobID, on: printer)
            switch state {
            case .completed:
                return
            case .cancelled, .aborted:
                throw PrintCoordinatorError.destinationFailed(state)
            case .unknown:
                throw PrintCoordinatorError.destinationFailed(state)
            default:
                try await sleep(for: pollInterval, sourceID: sourceID)
            }
        }
    }

    private func sleep(
        for duration: Duration,
        sourceID: SourceJobID
    ) async throws {
        try ensureNotCancelled(sourceID)
        let sleeper = sleeper
        let task = Task {
            try await sleeper.sleep(for: duration)
        }
        activeSleep = task
        defer { activeSleep = nil }
        try await task.value
        try ensureNotCancelled(sourceID)
    }

    private func ensureNotCancelled(_ sourceID: SourceJobID) throws {
        if Task.isCancelled || cancelledIDs.contains(sourceID) {
            throw CancellationError()
        }
    }

    private func update(
        job: IncomingPrintJob,
        state: SourceJobState
    ) async {
        let snapshot = SourceJobSnapshot(
            id: job.id,
            title: job.title,
            state: state,
            receivedAt: job.receivedAt
        )
        await update(snapshot: snapshot, state: state)
    }

    private func update(
        snapshot: SourceJobSnapshot,
        state: SourceJobState
    ) async {
        let updated = SourceJobSnapshot(
            id: snapshot.id,
            title: snapshot.title,
            state: state,
            receivedAt: snapshot.receivedAt
        )
        snapshotsByID[snapshot.id] = updated
        await ippRegistry.update(sourceJobID: snapshot.id, state: state)
    }
}
