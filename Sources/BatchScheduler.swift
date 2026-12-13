import Foundation
import Combine

/// File batches share one FIFO so a PDF export, a rename and an image batch
/// won't concurrently stress the same volume. UI and input snapshots stay in each tool.
final class BatchScheduler: ObservableObject {
    struct Job: Identifiable { let id = UUID(); let title: String }
    static let shared = BatchScheduler()
    @Published private(set) var jobs: [Job] = []
    private let worker = DispatchQueue(label:"local.mackit.file-batches", qos:.userInitiated)
    func submit(_ title: String, perform: @escaping () -> Void) {
        precondition(Thread.isMainThread)
        let job = Job(title:title)
        jobs.append(job)
        worker.async {
            perform()
            DispatchQueue.main.async { self.jobs.removeAll { $0.id == job.id } }
        }
    }
}
