import SwiftUI

#if os(macOS)
import AppKit
import Combine
import UniformTypeIdentifiers

@MainActor
final class AppLauncherStore: ObservableObject {
    @Published var selectedAppPath: String {
        didSet {
            UserDefaults.standard.set(selectedAppPath, forKey: Self.selectedAppPathKey)
        }
    }

    private static let selectedAppPathKey = "launcher.selectedAppPath"

    init() {
        self.selectedAppPath = UserDefaults.standard.string(forKey: Self.selectedAppPathKey) ?? ""
    }

    var selectedAppName: String {
        guard !selectedAppPath.isEmpty else { return "Не выбрано" }
        return URL(fileURLWithPath: selectedAppPath).deletingPathExtension().lastPathComponent
    }

    var hasSelection: Bool {
        !selectedAppPath.isEmpty
    }

    func setSelectedApp(_ url: URL) {
        selectedAppPath = url.path
    }

    func launchSelectedApp() {
        guard hasSelection else { return }
        NSWorkspace.shared.openApplication(at: URL(fileURLWithPath: selectedAppPath), configuration: NSWorkspace.OpenConfiguration()) { _, _ in }
    }
}

struct AppLauncherView: View {
    @EnvironmentObject private var store: AppLauncherStore
    @State private var isImporterPresented = false

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Выбор приложения для запуска")
                .font(.title3.weight(.semibold))

            Text("Сейчас: \(store.selectedAppName)")
                .font(.callout)
                .foregroundStyle(.secondary)

            HStack {
                Button("Выбрать .app") {
                    isImporterPresented = true
                }

                Button("Запустить") {
                    store.launchSelectedApp()
                }
                .disabled(!store.hasSelection)
            }
        }
        .padding(20)
        .fileImporter(
            isPresented: $isImporterPresented,
            allowedContentTypes: [.application],
            allowsMultipleSelection: false
        ) { result in
            if case .success(let urls) = result, let appURL = urls.first {
                store.setSelectedApp(appURL)
            }
        }
    }
}

struct MenuBarLauncherMenu: View {
    @EnvironmentObject private var store: AppLauncherStore
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Button("Открыть выбор приложения") {
                openWindow(id: "app-launcher")
            }

            Button("Запустить: \(store.selectedAppName)") {
                store.launchSelectedApp()
            }
            .disabled(!store.hasSelection)

            Divider()

            Button("Открыть HomeAssistants") {
                NSApp.activate(ignoringOtherApps: true)
                openWindow(id: "app-launcher")
            }
        }
        .padding(.vertical, 4)
        .frame(minWidth: 220)
    }
}
#endif
