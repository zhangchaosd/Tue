import SwiftUI

@main
struct TueApp: App {
    @State private var store = HostStore()
    @State private var copyFeedback = CopyFeedbackState()

    var body: some Scene {
        WindowGroup {
            HostDirectoryView()
                .environment(store)
                .environment(copyFeedback)
                .copyToastOverlay(feedback: copyFeedback)
        }
    }
}
