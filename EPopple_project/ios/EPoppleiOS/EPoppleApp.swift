import SwiftUI

/// Appends a line to Documents/launch.log (visible in the Files app because UIFileSharingEnabled is on).
/// If the app dies at launch, the last line tells which step was reached.
enum Breadcrumb {
    static func log(_ s: String) {
        guard let dir = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first else { return }
        let url = dir.appendingPathComponent("launch.log")
        let line = "\(Date()) \(s)\n"
        if let h = try? FileHandle(forWritingTo: url) {
            h.seekToEndOfFile(); h.write(Data(line.utf8)); try? h.close()
        } else {
            try? line.write(to: url, atomically: true, encoding: .utf8)
        }
    }
}

/// Builds its content only after the tab was selected for the first time (keeps it afterwards),
/// so that heavy scenes are not created at launch.
struct LazyTab<Content: View>: View {
    let tag: Int
    @Binding var selection: Int
    let name: String
    @State private var visited = false
    let content: () -> Content
    var body: some View {
        Group {
            if visited || selection == tag {
                content().onAppear { visited = true; Breadcrumb.log("tab \(name) appeared") }
            } else {
                Color.clear
            }
        }
    }
}

@main
struct EPoppleApp: App {
    @State private var sel = 0
    init() { Breadcrumb.log("launch; resources=\(Library.root.path) exists=\(FileManager.default.fileExists(atPath: Library.root.path))") }
    var body: some Scene {
        WindowGroup {
            TabView(selection: $sel) {
                LazyTab(tag: 0, selection: $sel, name: "Frames") { FramesView() }
                    .tabItem { Label("Frames", systemImage: "figure.walk") }.tag(0)
                LazyTab(tag: 1, selection: $sel, name: "Stage") { StagesView() }
                    .tabItem { Label("Stage", systemImage: "photo") }.tag(1)
                LazyTab(tag: 2, selection: $sel, name: "Arena") { ArenaView() }
                    .tabItem { Label("Arena", systemImage: "gamecontroller") }.tag(2)
                LazyTab(tag: 3, selection: $sel, name: "Combat") { CombatView() }
                    .tabItem { Label("Combat", systemImage: "bolt") }.tag(3)
                LazyTab(tag: 4, selection: $sel, name: "Effects") { EffectsView() }
                    .tabItem { Label("Effects", systemImage: "sparkles") }.tag(4)
            }
        }
    }
}
