import Foundation
import Observation

/// One ticket per product and record across all windows. Request identity and the
/// edited record's revision must both match before an asynchronous result is applied.
@MainActor @Observable
final class AgreementChecks {
    static let shared = AgreementChecks()

    private struct Key: Hashable {
        var product: UUID
        var record: UUID
    }
    private struct Job {
        var ticket: UUID
        var task: Task<Void, Never>
    }

    private var jobs: [Key: Job] = [:]
    private let checker: AgreementChecker

    init(checker: AgreementChecker = AgreementChecker()) { self.checker = checker }

    func running(product: UUID, id: UUID) -> Bool {
        jobs[Key(product: product, record: id)] != nil
    }

    func cancel(product: UUID, id: UUID) {
        jobs.removeValue(forKey: Key(product: product, record: id))?.task.cancel()
    }

    @discardableResult
    func start(_ record: Agreement, product: UUID, store: LibraryStore) -> Task<Void, Never>? {
        guard record.applicable, PublicPage.url(record.url) != nil else { return nil }
        let key = Key(product: product, record: record.id)
        let ticket = UUID()
        cancel(product: product, id: record.id)
        let task = Task { [weak self, weak store, checker] in
            guard let self else { return }
            defer { if jobs[key]?.ticket == ticket { jobs[key] = nil } }
            guard let result = try? await checker.check(record.url),
                !Task.isCancelled, jobs[key]?.ticket == ticket, let store,
                let current = store.products.first(where: { $0.id == product }),
                let index = current.agreements.firstIndex(where: {
                    $0.id == record.id && $0.revision == record.revision && $0.url == record.url && $0.applicable
                })
            else { return }
            store.update(product) { $0.agreements[index].record(result) }
        }
        jobs[key] = Job(ticket: ticket, task: task)
        return task
    }
}
