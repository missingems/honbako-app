@testable import Honbako
import Foundation
import Testing

struct HonbakoFoundationHelpersTests {
    @Test("Batching retains order and includes the short final batch")
    func chunking() {
        #expect([1, 2, 3].chunked(into: 2) == [[1, 2], [3]])
        #expect([Int]().chunked(into: 3).isEmpty)
        #expect([1, 2].chunked(into: Int.max) == [[1, 2]])
    }

    @Test("Safe indices respect slice boundaries and uniqueness retains first occurrences")
    func collectionAccess() {
        let slice = [0, 1, 2][1...]
        #expect(slice[ifPresent: 0] == nil)
        #expect(slice[ifPresent: 1] == 1)
        #expect(slice[ifPresent: slice.endIndex] == nil)
        #expect([3, 2, 3, 1, 2].unique() == [3, 2, 1])
    }

}
