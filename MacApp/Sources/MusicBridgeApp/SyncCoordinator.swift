import Combine
import Foundation

/// Drives the one-button sync of the redesigned window on top of
/// BridgeModel's existing native-import workflow:
/// preview → confirm (with optional 16-bit copies) → backup/write/verify → done.
/// It never writes on its own; every write still goes through
/// `confirmNativeImport` / `convertNativeSelections` and their checks.
@MainActor
final class SyncCoordinator: ObservableObject {
    enum Phase: Equatable { case idle, preparing, confirm, writing, done, initialize }

    @Published private(set) var phase: Phase = .idle
    @Published private(set) var plan: NativeImportPlan?
    @Published private(set) var review: NativeConversionReview?
    @Published var downconvert = false
    @Published private(set) var addedCount = 0
    @Published private(set) var tracksBefore: Int?

    private let model: BridgeModel
    private var bag: Set<AnyCancellable> = []

    init(model: BridgeModel) {
        self.model = model
        model.$nativePresentation.sink { [weak self] value in self?.presentationChanged(value) }.store(in: &bag)
        model.$importing.dropFirst().sink { [weak self] importing in
            guard !importing else { return }
            // BridgeModel clears `importing` a moment before it publishes the
            // follow-up review; look again on the next turn of the run loop.
            DispatchQueue.main.async { self?.importingEnded() }
        }.store(in: &bag)
    }

    /// Songs that would be written if the user confirms now.
    var confirmCount: Int {
        let direct = plan?.summary.additions ?? 0
        return direct + (downconvert ? convertible.count : 0)
    }

    /// Items the importer deferred (e.g. 24-bit) that can be turned into 16-bit copies.
    var convertible: [NativeAudioItem] {
        (plan?.assessment?.pending ?? review?.pending ?? []).filter { $0.target != nil }
    }
    var blockedCount: Int { (plan?.assessment?.blocked ?? review?.blocked ?? []).count }
    var existingCount: Int { plan?.summary.existing ?? review?.existing ?? 0 }

    /// Album names of the deferred songs, for the sheet's explanation.
    var convertibleAlbums: [String] {
        var seen: [String] = []
        for item in convertible {
            let name = item.url.deletingLastPathComponent().lastPathComponent
            if !seen.contains(name) { seen.append(name) }
        }
        return seen
    }

    func start(currentTrackCount: Int?) {
        guard phase == .idle || phase == .done else { return }
        tracksBefore = currentTrackCount
        addedCount = 0; plan = nil; review = nil; downconvert = false
        phase = .preparing
        model.previewLibrarySync()
        if !model.importing && model.nativePresentation == nil { phase = .idle }
    }

    func confirm() {
        if let plan {
            phase = .writing
            model.confirmNativeImport(plan)
        } else if let review {
            if downconvert && !convertible.isEmpty {
                phase = .writing
                model.convertNativeSelections(review, selectedIDs: Set(convertible.map(\.id)))
            } else {
                model.skipNativeConversions(review); reset()
            }
        }
    }

    func cancel() {
        if plan != nil { model.cancelNativeImport() }
        else if let review { model.skipNativeConversions(review) }
        else if case .initialize = model.nativePresentation { model.nativePresentation = nil }
        reset()
    }

    func dismissDone() { if phase == .done { reset() } }

    private func reset() { phase = .idle; plan = nil; review = nil }

    private func presentationChanged(_ value: NativeImportPresentation?) {
        switch value {
        case .plan(let p)?:
            if phase == .preparing { plan = p; review = nil; phase = .confirm }
        case .conversion(let r)?:
            if phase == .preparing {
                // Nothing could be copied as-is; only conversions are possible.
                plan = nil; review = r; downconvert = true; phase = .confirm
            } else if phase == .writing {
                // First round finished; apply the user's 16-bit choice.
                let ids = Set(r.pending.filter { $0.target != nil }.map(\.id))
                if downconvert && !ids.isEmpty {
                    review = r
                    DispatchQueue.main.async { self.model.convertNativeSelections(r, selectedIDs: ids) }
                } else {
                    DispatchQueue.main.async {
                        self.model.skipNativeConversions(r)
                        self.finish()
                    }
                }
            }
        case .initialize?:
            phase = .initialize
        case nil:
            if phase == .confirm || phase == .initialize { reset() }
        }
    }

    private func importingEnded() {
        switch phase {
        case .preparing:
            if model.nativePresentation == nil { reset() }
        case .writing:
            guard model.nativePresentation == nil, !model.importing else { return }
            if model.failed { reset() } else { finish() }
        default: break
        }
    }

    private func finish() {
        addedCount = model.completed
        plan = nil; review = nil
        phase = .done
    }
}
