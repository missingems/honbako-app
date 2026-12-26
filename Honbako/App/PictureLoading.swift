import Foundation
import Nuke

enum PictureLoading {
    private static func pictureFolder() -> URL {
        let files = FileManager.default, caches = URL.cachesDirectory
        let folder = caches.appending(path: "Pictures", directoryHint: .isDirectory)
        if !files.fileExists(atPath: folder.path) {
            let earlier = (try? files.contentsOfDirectory(at: caches, includingPropertiesForKeys: nil)) ?? []
            if let old = earlier.first(where: { $0.lastPathComponent.hasSuffix(".datacache") }) { try? files.moveItem(at: old, to: folder) }
        }
        return folder
    }

    static func setUp() {
        URLCache.shared.diskCapacity = 0
        let session = URLSessionConfiguration.default
        session.urlCache = nil
        #if HONBAKO_JAVA_EXTENSIONS
        JavaExtensionPictureProtocol.register(in: session)
        URLProtocol.registerClass(JavaExtensionPictureProtocol.self)
        _ = JavaExtensionPicture.since
        #endif
        let dataLoader = DataLoader(configuration: session)
        dataLoader.delegate = Redirects.Unsigned()
        var configuration = ImagePipeline.Configuration(dataLoader: dataLoader)
        let memoryLimit = min(384 * 1024 * 1024, Int(ProcessInfo.processInfo.physicalMemory / 16))
        configuration.imageCache = ImageCache(costLimit: memoryLimit)
        if let diskCache = try? DataCache(path: pictureFolder()) {
            diskCache.sizeLimit = 500 * 1024 * 1024
            configuration.dataCache = diskCache
        }
        configuration.dataCachePolicy = .storeOriginalData
        configuration.isStoringPreviewsInMemoryCache = false
        let lanes = max(2, min(4, ProcessInfo.processInfo.activeProcessorCount / 2))
        configuration.imageDecodingQueue = TaskQueue(maxConcurrentOperationCount: lanes)
        configuration.imageProcessingQueue = TaskQueue(maxConcurrentOperationCount: lanes)
        ImagePipeline.shared = ImagePipeline(configuration: configuration)
        _ = HonbakoLastSpreadStore.shared
    }
}
