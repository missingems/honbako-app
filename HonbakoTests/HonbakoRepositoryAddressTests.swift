@testable import Honbako
import Foundation
import Testing

struct HonbakoRepositoryAddressTests {
    @Test("GitHub project pages are refused, but GitHub's own file links are accepted")
    func gitHubLinks() throws {
        for page in ["https://github.com/example/extensions", "https://github.com/example/extensions/tree/repo",
                     "https://github.com/owner/repo/blob/main/index.min.json"] {
            #expect(HonbakoRepositoryAddress.knownProblem(try #require(URL(string: page))) != nil)
        }
        for file in ["https://github.com/example/extensions/raw/repo/index.pb",
                     "https://raw.githubusercontent.com/example/extensions/repo/index.pb"] {
            #expect(HonbakoRepositoryAddress.knownProblem(try #require(URL(string: file))) == nil)
        }
    }
}
