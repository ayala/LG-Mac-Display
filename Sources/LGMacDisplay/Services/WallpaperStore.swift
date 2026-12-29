import Combine
import Foundation

enum WallpaperStore {
    // Finder can set a desktop picture without a Space or application change.
    // Watch the directory so atomic replacements of Index.plist keep working.
    // Its location is undocumented, so this is only a hint to ask NSWorkspace.
    static func changes(in directory: URL = URL.applicationSupportDirectory
        .appending(path: "com.apple.wallpaper/Store")) -> AnyPublisher<Void, Never> {
        Deferred { () -> AnyPublisher<Void, Never> in
            let descriptor = open(directory.path, O_EVTONLY | O_DIRECTORY | O_CLOEXEC)
            guard descriptor >= 0 else { return Empty().eraseToAnyPublisher() }

            let changes = PassthroughSubject<Void, Never>()
            let source = DispatchSource.makeFileSystemObjectSource(
                fileDescriptor: descriptor, eventMask: .write, queue: .main)
            source.setEventHandler { changes.send(()) }
            source.setCancelHandler { close(descriptor) }
            source.activate()
            return changes.handleEvents(receiveCancel: { source.cancel() }).eraseToAnyPublisher()
        }.eraseToAnyPublisher()
    }
}
