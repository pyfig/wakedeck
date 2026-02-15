//
//  homeassistantsApp.swift
//  homeassistants
//
//  Created by xdshka on 2/14/26.
//

import SwiftUI

@main
struct homeassistantsApp: App {
    #if os(macOS)
    @StateObject private var appLauncherStore = AppLauncherStore()
    #endif

    var body: some Scene {
        WindowGroup {
            ContentView()
        }

        #if os(macOS)
        Window("Запуск приложений", id: "app-launcher") {
            AppLauncherView()
                .environmentObject(appLauncherStore)
                .frame(minWidth: 520, minHeight: 220)
        }

        MenuBarExtra("HomeAssistants", systemImage: "bolt.circle") {
            MenuBarLauncherMenu()
                .environmentObject(appLauncherStore)
        }
        #endif
    }
}
