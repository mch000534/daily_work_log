//
//  daily_work_logApp.swift
//  daily_work_log
//
//  Created by barry on 09/12/2026.
//
//

import SwiftUI

@main
struct daily_work_logApp: App {
    @State private var store = AppStore()
    @Environment(\.scenePhase) private var scenePhase

    private var colorScheme: ColorScheme? {
        switch store.data.settings.theme {
        case .system: nil
        case .light: .light
        case .dark: .dark
        }
    }

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environment(store)
                .preferredColorScheme(colorScheme)
                .tint(Color.accentColor)
        }
        .onChange(of: scenePhase) { _, phase in
            switch phase {
            case .active:
                store.handleForeground()
            case .background:
                store.flushSyncOnBackground()
            default:
                break
            }
        }
    }
}
