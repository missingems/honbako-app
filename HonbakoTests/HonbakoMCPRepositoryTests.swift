@testable import Honbako
import Foundation
import HonbakoKit
import Testing

@MainActor
@Suite(.serialized)
struct HonbakoMCPRepositoryTests {
    @Test("MCP uses the approved server and repository to install a user-selected extension")
    func approvedRepository() async throws {
        HonbakoAutomationSources.runtimeAvailableForTesting = false
        defer { HonbakoAutomationSources.runtimeAvailableForTesting = nil }
        let added = ContractFlag()
        let installed = ContractFlag()
        let repository = "https://repo.contract.invalid/selected/index.pb"
        let package = "org.example.extension"
        let server = ContractServer("mcp-repository") { request in
            let item = """
                {"pkgName":"\(package)","name":"Example Catalog","lang":"en","versionName":"1.0",
                 "isInstalled":\(installed.isSet),"hasUpdate":false,"isObsolete":false,
                 "extensionStore":{"name":"Example Repository","indexUrl":"\(repository)"}}
                """
            switch request.graphQL?.operationName {
            case "Stores":
                let rows = added.isSet ? #"{"name":"Example Repository","indexUrl":"\#(repository)"}"# : ""
                return .json(#"{"data":{"extensionStores":{"nodes":[\#(rows)]}}}"#)
            case "AddStore":
                guard (request.graphQLVariables as? [String: String])?["url"] == repository else { return nil }
                added.set()
                return .json(#"{"data":{"addExtensionStore":{"clientMutationId":null}}}"#)
            case "Extensions":
                return .json(#"{"data":{"fetchExtensions":{"extensions":[\#(added.isSet ? item : "")]}}}"#)
            case "UpdateExtension":
                let variables = request.graphQLVariables as? [String: Any]
                guard variables?["id"] as? String == package,
                      (variables?["patch"] as? [String: Bool])?["install"] == true else { return nil }
                installed.set()
                return .json(#"{"data":{"updateExtension":{"extension":\#(item.replacingOccurrences(of: "\"isInstalled\":false", with: "\"isInstalled\":true"))}}}"#)
            case "ExtensionSources":
                let rows = installed.isSet ? #"{"id":"101","name":"Example Catalog","displayName":"Example Catalog","lang":"en","isNsfw":false,"extension":{"lang":"en"}}"# : ""
                return .json(#"{"data":{"sources":{"nodes":[\#(rows)]}}}"#)
            default:
                return nil
            }
        }
        defer { server.close() }
        let manager = SourceList.shared
        let key = try #require(await manager.add(.suwayomi, named: "MCP Repository \(UUID().uuidString.prefix(8))", at: server.url()))
        defer { Task { await manager.remove(key) } }
        let request = HonbakoAutomationManagement.Change(action: "add_repository", repositoryURL: repository)
        await #expect(throws: (any Error).self) { try await HonbakoAutomationSources.apply(request) }
        if !HonbakoSourceScope.externalSourcesEnabled {
            await #expect(throws: (any Error).self) { try await HonbakoAutomationSources.review(request) }
            #expect(!added.isSet)
            return
        }

        let notRepository = HonbakoAutomationManagement.Change(action: "add_repository",
            repositoryURL: "https://repo.contract.invalid/selected/honbako.json")
        await #expect(throws: HonbakoAutomationPolicy.Failure.notRepository) {
            try await HonbakoAutomationSources.review(notRepository)
        }

        let reviewed = try await HonbakoAutomationSources.review(request)
        #expect(reviewed.name.contains(server.host))
        #expect(!added.isSet)
        let alternate = ContractServer("mcp-unapproved") { _ in nil }
        defer { alternate.close() }
        UserDefaults.standard.set(alternate.origin, forKey: "\(key).server")
        await #expect(throws: (any Error).self) { try await HonbakoAutomationSources.apply(request, target: reviewed.target) }
        #expect(alternate.requests.isEmpty)
        UserDefaults.standard.set(server.origin, forKey: "\(key).server")
        #expect(try await HonbakoAutomationSources.apply(request, target: reviewed.target).applied)
        #expect(added.isSet)

        let catalog = await HonbakoAutomationSources.catalog(offset: 0, limit: 100)
        #expect(catalog.repositories.contains { $0.url == repository })
        let entry = try #require(catalog.sources.first { $0.repositoryURL == repository })
        #expect(!entry.installed)
        let install = HonbakoAutomationManagement.Change(action: "install", sourceId: entry.sourceId)
        let reviewedInstall = try await HonbakoAutomationSources.review(install)
        #expect(reviewedInstall.name.contains(repository))
        #expect(!installed.isSet)
        #expect(try await HonbakoAutomationSources.apply(install, target: reviewedInstall.target).applied)
        #expect(await manager.source("\(key).src.101")?.name == "Example Catalog")
    }

    @Test("MCP lists and removes extension sources, which have no stored row")
    func removesExtensionSource() async throws {
        guard HonbakoSourceScope.externalSourcesEnabled else { return }
        let server = ContractServer("mcp-extension-removal") { request in
            guard request.graphQL?.operationName == "ExtensionSources" else { return nil }
            return .json(#"{"data":{"sources":{"nodes":[{"id":"202","name":"Removable Catalog","displayName":"Removable Catalog","lang":"en","isNsfw":false,"extension":{"lang":"en"}}]}}}"#)
        }
        defer { server.close() }
        let manager = SourceList.shared
        let key = try #require(await manager.add(.suwayomi, named: "MCP Removal \(UUID().uuidString.prefix(8))", at: server.url()))
        defer {
            Task { await manager.remove(key) }
            for name in UserDefaults.standard.dictionaryRepresentation().keys where name.hasPrefix(key + ".") {
                UserDefaults.standard.removeObject(forKey: name)
            }
        }
        await manager.refreshServers([key])
        let sourceID = SuwayomiExtensionSources.key(server: key, sourceID: "202")
        #expect(await manager.source(sourceID) != nil)
        #expect(await manager.entries().contains { $0.key == sourceID })
        #expect(!(await manager.entries(withExtensions: false).contains { $0.key == sourceID }))
        #expect(SourceKey.isExtension(sourceID) && !SourceKey.isExtension(key))

        let catalog = await HonbakoAutomationSources.catalog(offset: 0, limit: 100)
        #expect(catalog.sources.contains { $0.sourceId == sourceID && $0.installed })
        for action in ["enable", "disable"] {
            await #expect(throws: (any Error).self) {
                try await HonbakoAutomationSources.review(.init(action: action, sourceId: sourceID))
            }
        }
        let remove = HonbakoAutomationManagement.Change(action: "remove", sourceId: sourceID)
        #expect(try await HonbakoAutomationSources.review(remove).name == "Removable Catalog")
        #expect(try await HonbakoAutomationSources.apply(remove).applied)
        #expect(await manager.source(sourceID) == nil)
        #expect(await manager.source(key) != nil)
        #expect(!(await manager.entries().contains { $0.key == sourceID }))
    }

    #if HONBAKO_JAVA_EXTENSIONS
    @Test("With the Java runtime, AI repository requests run on this device, not a server")
    func deviceRouting() async throws {
        guard HonbakoSourceScope.externalSourcesEnabled else { return }
        HonbakoAutomationSources.runtimeAvailableForTesting = true
        defer { HonbakoAutomationSources.runtimeAvailableForTesting = nil }

        let add = HonbakoAutomationManagement.Change(action: "add_repository", repositoryURL: "https://raw.githubusercontent.com/example/extensions/repo/index.pb")
        let reviewed = try await HonbakoAutomationSources.review(add)
        guard case .addDeviceRepository(let url)? = reviewed.target else {
            Issue.record("Expected an on-device repository, got \(String(describing: reviewed.target))")
            return
        }
        #expect(url.absoluteString == add.repositoryURL)
        #expect(reviewed.target?.server == nil)
        #expect(reviewed.name == String(localized: "This device"))

        let refresh = try await HonbakoAutomationSources.review(HonbakoAutomationManagement.Change(action: "refresh_repositories"))
        guard case .refreshDeviceRepositories? = refresh.target else {
            Issue.record("Expected an on-device refresh, got \(String(describing: refresh.target))")
            return
        }

        await #expect(throws: HonbakoAutomationPolicy.Failure.notRepository) {
            try await HonbakoAutomationSources.review(HonbakoAutomationManagement.Change(action: "add_repository",
                repositoryURL: "https://github.com/example/extensions"))
        }
        await #expect(throws: (any Error).self) {
            try await HonbakoAutomationSources.review(HonbakoAutomationManagement.Change(action: "install", sourceId: "device:org.example.missing"))
        }
    }
    #endif

    @Test("Without the Java runtime, nothing is routed to this device")
    func noRuntime() async throws {
        HonbakoAutomationSources.runtimeAvailableForTesting = false
        defer { HonbakoAutomationSources.runtimeAvailableForTesting = nil }
        #expect(!HonbakoAutomationSources.runsOnDevice)
        let catalog = await HonbakoAutomationSources.catalog(offset: 0, limit: 100)
        #expect(!catalog.sources.contains { $0.sourceId.hasPrefix(HonbakoAutomationSources.devicePrefix) })
    }
}
