import SwiftUI

@main
struct MideaACBarApp: App {
    @StateObject private var viewModel = ACViewModel()

    var body: some Scene {
        MenuBarExtra {
            PopoverView(vm: viewModel)
        } label: {
            HStack(spacing: 4) {
                Image(systemName: viewModel.menuBarIcon)
                if let label = viewModel.menuBarLabel {
                    Text(label)
                        .monospacedDigit()
                }
            }
        }
        .menuBarExtraStyle(.window)
    }
}
