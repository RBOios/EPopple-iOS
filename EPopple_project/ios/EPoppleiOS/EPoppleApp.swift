import SwiftUI

@main
struct EPoppleApp: App {
    var body: some Scene {
        WindowGroup {
            TabView {
                FramesView().tabItem { Label("Frames", systemImage: "figure.walk") }
                StagesView().tabItem { Label("Stage", systemImage: "photo") }
                ArenaView().tabItem { Label("Arena", systemImage: "gamecontroller") }
                CombatView().tabItem { Label("Combat", systemImage: "bolt") }
                EffectsView().tabItem { Label("Effects", systemImage: "sparkles") }
            }
        }
    }
}
