import MeantCore
import SwiftUI

@main
struct MeantApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate

    var body: some Scene {
        MenuBarExtra {
            MenuContentView(controller: .shared, settings: .shared, history: .shared)
        } label: {
            MenuBarIcon(controller: .shared)
        }
        .menuBarExtraStyle(.window)
    }
}

struct MenuBarIcon: View {
    let controller: DictationController

    var body: some View {
        switch controller.phase {
        case .listening: Image(systemName: "waveform.circle.fill").accessibilityLabel("Meant is listening")
        case .processing: Image(systemName: "ellipsis.circle").accessibilityLabel("Meant is writing the task")
        default: Image(systemName: "waveform").accessibilityLabel("Meant")
        }
    }
}
