import CoreData
import SwiftData
import SwiftUI

@main
struct TueApp: App {
    @State private var bootstrap = TueStorageBootstrap()
    @State private var copyFeedback = CopyFeedbackState()

    var body: some Scene {
        WindowGroup {
            Group {
                switch bootstrap.state {
                case let .ready(container, store, syncState):
                    HostDirectoryView()
                        .modelContainer(container)
                        .environment(bootstrap)
                        .environment(store)
                        .environment(copyFeedback)
                        .copyToastOverlay(feedback: copyFeedback)
                        .id(bootstrap.generation)
                        .onReceive(NotificationCenter.default.publisher(for: .NSPersistentStoreRemoteChange)) { _ in
                            guard syncState.isEnabled else { return }
                            store.reloadFromSwiftData()
                        }
                case .reopening:
                    ProgressView()
                        .controlSize(.large)
                }
            }
        }
    }
}
