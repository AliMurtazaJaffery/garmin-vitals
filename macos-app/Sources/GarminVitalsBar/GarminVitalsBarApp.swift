// GarminVitalsBarApp.swift
// @main entry point: a MenuBarExtra popover (rich window style) plus a
// secondary "Garmin Vitals" dashboard Window backed by Swift Charts.

import SwiftUI
import AppKit

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        // Menu bar utility: hide the Dock icon and app switcher entry.
        // The dashboard Window still opens on demand via openWindow(id: "dashboard").
        NSApp.setActivationPolicy(.accessory)
    }
}

@main
struct GarminVitalsBarApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @StateObject private var store: AppStore

    init() {
        let store = AppStore()
        _store = StateObject(wrappedValue: store)
        // Fetch immediately at launch (the popover content is built lazily, but the
        // menu bar label needs the Body Battery / resting HR number right away) and
        // keep auto-refreshing every 5 minutes in the background.
        Task { @MainActor in
            store.startAutoRefresh()
            await store.refreshAll()
        }
    }

    var body: some Scene {
        MenuBarExtra {
            MenuBarView()
                .environmentObject(store)
        } label: {
            MenuBarLabel(badge: store.menuBarBadge)
        }
        .menuBarExtraStyle(.window)

        Window("Garmin Vitals", id: "dashboard") {
            DashboardView()
                .environmentObject(store)
                .frame(minWidth: 760, minHeight: 540)
        }
        .defaultSize(width: 980, height: 780)
        .windowResizability(.contentMinSize)
    }
}

/// Dynamic menu bar item: heart/gauge SF Symbol + compact Body Battery (or resting HR) number.
private struct MenuBarLabel: View {
    let badge: String?

    var body: some View {
        HStack(spacing: 4) {
            Image(systemName: "heart.text.square.fill")
            if let badge {
                Text(badge)
                    .monospacedDigit()
            }
        }
        .accessibilityLabel(badge.map { "Garmin Vitals, \($0)" } ?? "Garmin Vitals")
    }
}
