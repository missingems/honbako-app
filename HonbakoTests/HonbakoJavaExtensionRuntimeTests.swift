@testable import Honbako
import Foundation
import Testing

struct HonbakoJavaExtensionRuntimeTests {
    @Test("A request whose caller moved on is dropped before it reaches Java")
    func cancelledRequestIsDropped() async {
        let request = JavaBridgeRequest(operation: "search", extensionPath: "/nonexistent/extension.jar")
        let task = Task<Void, any Error> {
            withUnsafeCurrentTask { $0?.cancel() }
            let _: JavaBridge.MangaList = try await JavaExtensionRuntime.call(request, baseURL: nil)
        }
        await #expect(throws: CancellationError.self) { try await task.value }
    }
}
