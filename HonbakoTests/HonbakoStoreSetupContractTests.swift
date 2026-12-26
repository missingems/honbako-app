@testable import Honbako
import CoreData
import CloudKit
import Foundation
import Testing

@MainActor
@Suite(.serialized)
struct HonbakoStoreSetupContractTests {
    private var container: NSPersistentCloudKitContainer { LibraryDatabase.shared.container }

    private func model() throws -> NSManagedObjectModel {
        try #require(StoreContract.model)
    }

    @Test("The compiled model has one version, 0.11")
    func modelVersions() throws {
        let url = try #require(StoreContract.modelURL)
        #expect(url.lastPathComponent == "Honbako.momd")
        let info = try #require(NSDictionary(contentsOf: url.appendingPathComponent("VersionInfo.plist")))
        #expect(info["NSManagedObjectModel_CurrentVersionName"] as? String == "0.11")
        let versions = (info["NSManagedObjectModel_VersionHashes"] as? [String: Any]).map { Set($0.keys) }
        #expect(versions == ["0.11"])
    }

    @Test("The shared container uses the current model version")
    func sharedContainerModel() throws {
        #expect(container.name == "Honbako")
        let url = try #require(StoreContract.modelURL)
        let info = try #require(NSDictionary(contentsOf: url.appendingPathComponent("VersionInfo.plist")))
        let hashes = try #require((info["NSManagedObjectModel_VersionHashes"] as? [String: Any])?["0.11"] as? [String: Data])
        #expect(container.managedObjectModel.entityVersionHashesByName == hashes)
    }

    @Test("Entity version hashes of the current model are unchanged")
    func entityVersionHashes() throws {
        let expected: [String: String] = [
            "Category": "vZqSaXD04ZEdh8vjL05nUh3Gw9WTAWcyVpeFHeePPm0=",
            "Chapter": "/XeSGAnB85oajnMgo3wy4yEBuK+4hHmORToqlbECaQ8=",
            "History": "MTsclwdM+BDYqtCEb8K2QLiXw/gLWu1gNDNF9ElPVTo=",
            "LibraryManga": "EtxnB0LuuaIAnrBQ5gC2tAWCQznyVNuChQiVvy+1oZs=",
            "LocalFileInfo": "ZstuWlCioVwwGNElLWEXu21R2A1DYBnmp8AfyS3XvN4=",
            "Manga": "hTTx5LMw32etE9/Q/wCDOzurDwvDXOijL2bKySDC064=",
            "MangaUpdate": "qehJZTkBQLqgk3HlQ0dMWWBMBnfhYK1W2F/zXu5U2ps=",
            "ReadingSession": "N6AFIjm1H8KbsrtFGlrUVysrHDfbfEv6WL0VQ/IQ9GE=",
            "Source": "UG3gpqxSsp2RjNbLDIsyz+pGUn3hBa/zq+DqyT9qMac=",
            "Track": "JFXJ+Ky4XpjPOxX6Zgqx8cPKMRGEyjyp9W2yiRcq/14=",
            "Vocab": "7as1GNrdR6VqoBaeD0rihnhS4si8o1F/hDO+j5P8+tw="
        ]
        let actual = try model().entityVersionHashesByName.mapValues { $0.base64EncodedString() }
        #expect(actual == expected)
    }

    @Test("Entities, their class names and their configurations", arguments: [
        ("Category", "TagRow", "Cloud"), ("Chapter", "ChapterRow", "Cloud"),
        ("History", "BookmarkRow", "Cloud"), ("LibraryManga", "ShelfRow", "Cloud"),
        ("LocalFileInfo", "FileRow", "Cloud"), ("Manga", "SeriesRow", "Cloud"),
        ("MangaUpdate", "NewChapterRow", "Cloud"), ("ReadingSession", "SittingRow", "Cloud"),
        ("Track", "LinkRow", "Cloud"), ("Vocab", "WordRow", "Cloud"),
        ("Source", "SourceRow", "Local")
    ])
    func entityConfiguration(entity: String, className: String, configuration: String) throws {
        let model = try model()
        let description = try #require(model.entitiesByName[entity])
        #expect(description.managedObjectClassName == className)
        let other = configuration == "Cloud" ? "Local" : "Cloud"
        #expect(model.entities(forConfigurationName: configuration)?.contains { $0.name == entity } == true)
        #expect(model.entities(forConfigurationName: other)?.contains { $0.name == entity } == false)
        #expect(description.uniquenessConstraints.isEmpty, "CloudKit-mirrored models cannot have uniqueness constraints")
    }

    @Test("The model has the Cloud and Local configurations besides the default one, and eleven entities")
    func configurations() throws {
        let model = try model()
        #expect(Set(model.configurations) == ["Cloud", "Local", "PF_DEFAULT_CONFIGURATION_NAME"])
        #expect(model.entities.count == 11)
        #expect(model.entities(forConfigurationName: "Cloud")?.count == 10)
        #expect(model.entities(forConfigurationName: "Local")?.count == 1)
    }

    @Test("Identity attributes are non-optional strings defaulting to empty")
    func identityAttributes() throws {
        let model = try model()
        let identity: [String: [String]] = [
            "Manga": ["sourceId", "id"],
            "Chapter": ["sourceId", "mangaId", "id"],
            "History": ["sourceId", "mangaId", "chapterId"],
            "MangaUpdate": ["sourceId", "mangaId"],
            "Track": ["id", "trackerId", "sourceId", "mangaId"],
            "Vocab": ["sourceId", "mangaId", "chapterId", "word"],
            "Source": ["id"],
            "Category": ["title"]
        ]
        for (entity, names) in identity {
            for name in names {
                let attribute = try #require(model.entitiesByName[entity]?.attributesByName[name], "\(entity).\(name)")
                #expect(attribute.attributeType == .stringAttributeType, "\(entity).\(name)")
                #expect(!attribute.isOptional, "\(entity).\(name)")
                #expect(attribute.defaultValue as? String == "", "\(entity).\(name)")
            }
        }
        let updateChapter = try #require(model.entitiesByName["MangaUpdate"]?.attributesByName["chapterId"])
        #expect(updateChapter.isOptional, "MangaUpdate.chapterId is the one optional identity string")
    }

    @Test("Stored value formats and defaults that callers and old stores rely on")
    func valueFormats() throws {
        let model = try model()
        func attribute(_ entity: String, _ name: String) throws -> NSAttributeDescription {
            try #require(model.entitiesByName[entity]?.attributesByName[name], "\(entity).\(name)")
        }
        #expect(try attribute("Chapter", "chapter").attributeType == .floatAttributeType)
        #expect(try attribute("Chapter", "chapter").defaultValue as? Float == -1)
        #expect(try attribute("Chapter", "volume").defaultValue as? Float == -1)
        #expect(try attribute("Chapter", "lang").defaultValue as? String == "en")
        #expect(try attribute("Chapter", "sourceOrder").attributeType == .integer16AttributeType)
        #expect(try attribute("History", "progress").attributeType == .integer16AttributeType)
        #expect(try attribute("History", "total").attributeType == .integer16AttributeType)
        #expect(try attribute("History", "scrollPosition").attributeType == .doubleAttributeType)
        #expect(try attribute("History", "dateRead").attributeType == .dateAttributeType)
        #expect(try attribute("History", "readDeviceID").isOptional)
        #expect(try attribute("Manga", "status").attributeType == .integer16AttributeType)
        #expect(try attribute("Manga", "nsfw").attributeType == .integer16AttributeType)
        #expect(try attribute("Manga", "viewer").attributeType == .integer16AttributeType)
        #expect(try attribute("Manga", "editedKeys").attributeType == .integer32AttributeType)
        #expect(try attribute("Manga", "chapterFlags").attributeType == .integer16AttributeType)
        for name in ["tags", "scanlatorFilter"] {
            #expect(try attribute("Manga", name).attributeType == .transformableAttributeType)
            #expect(try attribute("Manga", name).valueTransformerName == "NSSecureUnarchiveFromDataTransformer")
        }
        #expect(try attribute("Category", "data").valueTransformerName == "NSSecureUnarchiveFromData")
        #expect(try attribute("Source", "customSource").valueTransformerName == "NSSecureUnarchiveFromData")
        #expect(try attribute("Source", "apiVersion").defaultValue as? String == "0.6")
        let derived = try #require(attribute("Manga", "chapterCount") as? NSDerivedAttributeDescription)
        #expect(derived.derivationExpression?.description == "count:(chapters)", "chapters.@count")
    }

    @Test("Edited-field flags are stored as these bits")
    func editedKeyBits() {
        let bits: [(EditedKeys, Int32)] = [
            (.title, 1), (.authors, 2), (.artists, 4), (.description, 8), (.tags, 16), (.cover, 32),
            (.url, 64), (.status, 128), (.contentRating, 256), (.viewer, 512), (.neverUpdate, 1024)
        ]
        for (key, raw) in bits {
            #expect(key.rawValue == raw)
        }
    }

    @Test("Relationship delete rules")
    func deleteRules() throws {
        let model = try model()
        let cascades: Set<String> = ["Manga.libraryObject", "Chapter.mangaUpdate", "History.sessions"]
        var seen: Set<String> = []
        for entity in model.entities {
            for (name, relationship) in entity.relationshipsByName {
                let key = "\(entity.name ?? "").\(name)"
                seen.insert(key)
                let expected: NSDeleteRule = cascades.contains(key) ? .cascadeDeleteRule : .nullifyDeleteRule
                #expect(relationship.deleteRule == expected, "\(key)")
                #expect(relationship.inverseRelationship != nil, "\(key) needs an inverse for CloudKit")
                #expect(relationship.isOptional, "\(key)")
            }
        }
        #expect(seen == [
            "Category.libraryObjects", "LibraryManga.categories", "LibraryManga.manga", "Manga.libraryObject",
            "Manga.chapters", "Manga.fileInfo", "Chapter.manga", "Chapter.history", "Chapter.mangaUpdate",
            "Chapter.fileInfo", "History.chapter", "History.sessions", "ReadingSession.history",
            "MangaUpdate.chapter", "LocalFileInfo.chapter", "LocalFileInfo.manga"
        ])
    }

    @Test("Two stores in Application Support: Aidoku.sqlite for Cloud and Local.sqlite for Local")
    func storeDescriptions() throws {
        let descriptions = container.persistentStoreDescriptions
        #expect(descriptions.count == 2)
        let directory = URL.applicationSupportDirectory.standardizedFileURL
        let cloud = try #require(descriptions.first { $0.configuration == "Cloud" })
        let local = try #require(descriptions.first { $0.configuration == "Local" })
        #expect(cloud.url?.lastPathComponent == "Aidoku.sqlite")
        #expect(local.url?.lastPathComponent == "Local.sqlite")
        #expect(cloud.url?.deletingLastPathComponent().standardizedFileURL == directory)
        #expect(local.url?.deletingLastPathComponent().standardizedFileURL == directory)
        #expect(cloud.type == NSSQLiteStoreType && local.type == NSSQLiteStoreType)
        for description in [cloud, local] {
            #expect(description.shouldMigrateStoreAutomatically)
            #expect(description.shouldInferMappingModelAutomatically)
        }
        #expect((cloud.options[NSPersistentHistoryTrackingKey] as? NSNumber)?.boolValue == true)
        #expect((cloud.options[NSPersistentStoreRemoteChangeNotificationPostOptionKey] as? NSNumber)?.boolValue == true)
        #expect(local.options[NSPersistentHistoryTrackingKey] == nil, "The device-only store keeps no history")
        #expect(local.cloudKitContainerOptions == nil, "The Local store is never mirrored")
    }

    @Test("Both stores are loaded from those files")
    func loadedStores() throws {
        let stores = container.persistentStoreCoordinator.persistentStores
        #expect(Set(stores.compactMap(\.configurationName)) == ["Cloud", "Local"])
        let cloud = try #require(stores.first { $0.configurationName == "Cloud" })
        let local = try #require(stores.first { $0.configurationName == "Local" })
        #expect(cloud.url?.lastPathComponent == "Aidoku.sqlite")
        #expect(local.url?.lastPathComponent == "Local.sqlite")
        #expect(cloud.url.map { FileManager.default.fileExists(atPath: $0.path) } == true)
        #expect(local.url.map { FileManager.default.fileExists(atPath: $0.path) } == true)
    }

    @Test("The view context merges from parent automatically with property-level store-trumps merging")
    func viewContextPolicy() {
        let context = LibraryDatabase.shared.onScreen
        #expect(context === container.viewContext)
        #expect(context.automaticallyMergesChangesFromParent)
        #expect((context.mergePolicy as? NSMergePolicy)?.mergeType == .mergeByPropertyObjectTrumpMergePolicyType)
    }

    @Test("The Cloud store is mirrored to the private database of the configured container exactly when sync is on")
    func syncState() throws {
        let cloud = try #require(container.persistentStoreDescriptions.first { $0.configuration == "Cloud" })
        let enabled = LibraryDatabase.shared.isMirrored
        #expect((cloud.cloudKitContainerOptions != nil) == enabled)
        if enabled {
            #expect(LibraryDatabase.cloudContainer != nil)
            #expect(cloud.cloudKitContainerOptions?.containerIdentifier == LibraryDatabase.cloudContainer)
            #expect(cloud.cloudKitContainerOptions?.databaseScope == .private)
        }
        #expect(enabled == (Choices.syncsWithICloud.value && HonbakoCloudSyncAccess.isAllowed() && LibraryDatabase.cloudContainer != nil))
    }

    @Test("The CloudKit container id comes from the app's ICLOUD_CONTAINER_ID Info.plist value")
    func containerIdentifier() {
        #expect(LibraryDatabase.cloudContainer == CloudSyncConfiguration.containerIdentifier(info: Bundle.main.infoDictionary ?? [:]))
        if let id = LibraryDatabase.cloudContainer {
            #expect(id.hasPrefix("iCloud."))
        }
        #expect(CloudSyncConfiguration.containerIdentifier(info: ["ICLOUD_CONTAINER_ID": " iCloud.dev.example.app \n"]) == "iCloud.dev.example.app")
        #expect(CloudSyncConfiguration.containerIdentifier(info: ["ICLOUD_CONTAINER_ID": "iCloud.$(PRODUCT_BUNDLE_IDENTIFIER)"]) == nil)
        #expect(CloudSyncConfiguration.containerIdentifier(info: ["ICLOUD_CONTAINER_ID": "dev.example.app"]) == nil)
        #expect(CloudSyncConfiguration.containerIdentifier(info: ["ICLOUD_CONTAINER_ID": "iCloud."]) == nil)
        #expect(CloudSyncConfiguration.containerIdentifier(info: [:]) == nil)
    }

    @Test("Each object class maps to its entity in the shared model")
    func classEntityNames() {
        let model = container.managedObjectModel
        let pairs: [(String, String)] = [
            ("Manga", NSStringFromClass(SeriesRow.self)), ("Chapter", NSStringFromClass(ChapterRow.self)),
            ("History", NSStringFromClass(BookmarkRow.self)), ("LibraryManga", NSStringFromClass(ShelfRow.self)),
            ("Category", NSStringFromClass(TagRow.self)), ("MangaUpdate", NSStringFromClass(NewChapterRow.self)),
            ("ReadingSession", NSStringFromClass(SittingRow.self)), ("Track", NSStringFromClass(LinkRow.self)),
            ("Vocab", NSStringFromClass(WordRow.self)), ("Source", NSStringFromClass(SourceRow.self)),
            ("LocalFileInfo", NSStringFromClass(FileRow.self))
        ]
        for (entity, className) in pairs {
            #expect(model.entitiesByName[entity]?.managedObjectClassName == className)
        }
        #expect(SeriesRow.everyRow().entityName == "Manga")
        #expect(ChapterRow.everyRow().entityName == "Chapter")
        #expect(BookmarkRow.everyRow().entityName == "History")
        #expect(ShelfRow.everyRow().entityName == "LibraryManga")
    }
}
