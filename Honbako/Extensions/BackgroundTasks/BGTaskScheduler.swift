import BackgroundTasks

extension BGTaskScheduler {
    func plan(_ work: BGTaskRequest) async throws {
        guard #available(iOS 27.0, *) else { return try submit(work) }
        try await submitTaskRequest(work)
    }
}
