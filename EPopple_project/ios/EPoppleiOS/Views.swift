import SwiftUI
import SpriteKit
import AVFoundation

// MARK: - Frames tab

struct FramesView: View {
    @State private var scene = FrameScene(size: CGSize(width: 640, height: 480))
    @State private var sets: [String] = []
    @State private var setIdx = 0
    @State private var frame = 0
    @State private var ranges: [AnimRange] = []
    @State private var name = "walk"
    @State private var start = 0
    @State private var end = 0
    @State private var fps = 12.0
    @State private var loop = true
    @State private var status = ""
    @State private var hd = Library.hd
    @State private var hitPoint = false

    private var frameMax: Int { max(0, scene.frameCount - 1) }

    var body: some View {
        VStack(spacing: 8) {
            SpriteView(scene: scene)
                .frame(maxWidth: .infinity)
                .aspectRatio(4.0 / 3.0, contentMode: .fit)
            ScrollView {
                VStack(alignment: .leading, spacing: 8) {
                    Toggle("HD (Scale2x)", isOn: $hd)
                        .onChange(of: hd) { v in Library.hd = v; scene.show(frame: frame) }
                    Toggle("Hit point (last part)", isOn: $hitPoint)
                        .onChange(of: hitPoint) { scene.showHitPoint = $0 }
                    if !sets.isEmpty {
                        Picker("Set", selection: $setIdx) {
                            ForEach(0..<sets.count, id: \.self) { Text(sets[$0]).tag($0) }
                        }
                        .pickerStyle(.menu)
                    }
                    HStack {
                        Button("-10") { go(frame - 10) }
                        Button("-1") { go(frame - 1) }
                        Text("frame \(frame) / \(frameMax)").frame(maxWidth: .infinity)
                        Button("+1") { go(frame + 1) }
                        Button("+10") { go(frame + 10) }
                    }
                    .buttonStyle(.bordered)
                    Slider(value: Binding(get: { Double(frame) }, set: { go(Int($0)) }),
                           in: 0...Double(max(1, frameMax)), step: 1)
                    Text("parts: \(scene.partCount)   extra: " + scene.currentExtra.map(String.init).joined(separator: ","))
                        .font(.caption.monospaced())

                    Divider()
                    Text("Mark range").font(.headline)
                    HStack {
                        TextField("name", text: $name).textFieldStyle(.roundedBorder)
                        Toggle("loop", isOn: $loop).fixedSize()
                    }
                    HStack {
                        Stepper("start \(start)", value: $start, in: 0...max(0, frameMax))
                        Button("= cur") { start = frame }.buttonStyle(.bordered)
                    }
                    HStack {
                        Stepper("end \(end)", value: $end, in: 0...max(0, frameMax))
                        Button("= cur") { end = frame }.buttonStyle(.bordered)
                    }
                    Stepper("fps \(Int(fps))", value: $fps, in: 1...60, step: 1)
                    HStack {
                        Button("Preview") { scene.play(AnimRange(name: name, start: start, end: end, fps: fps, loop: loop)) }
                        Button("Stop") { scene.stop() }
                        Button("Add") { addRange() }
                        Button("Save JSON") { save() }
                    }
                    .buttonStyle(.borderedProminent)

                    ForEach(ranges) { r in
                        HStack {
                            Text("\(r.name) \(r.start)..\(r.end) @\(Int(r.fps))" + (r.loop ? " loop" : ""))
                                .font(.caption.monospaced())
                            Spacer()
                            Button("play") { scene.play(r) }.buttonStyle(.bordered)
                            Button("x") { ranges.removeAll { $0.name == r.name } }.buttonStyle(.bordered)
                        }
                    }
                    Text(status).font(.caption).foregroundColor(.secondary)
                }
                .padding(.horizontal)
            }
        }
        .onAppear {
            sets = Library.setNames()
            scene.onFrame = { f in frame = f }
            if !sets.isEmpty { select(setIdx) }
        }
        .onChange(of: setIdx) { v in select(v) }
    }

    private func savePath(_ set: String) -> URL { Library.documents.appendingPathComponent("anim_\(set).json") }

    private func select(_ i: Int) {
        guard i >= 0, i < sets.count else { return }
        scene.load(set: sets[i])
        frame = 0; start = 0; end = 0
        ranges = []
        if let data = try? Data(contentsOf: savePath(sets[i])),
           let t = try? JSONDecoder().decode(AnimTable.self, from: data) {
            ranges = t.ranges
        } else if let t = Library.load(AnimTable.self, "Data/anim/\(sets[i]).json") {
            ranges = t.ranges   // defaults recovered from Popple.exe (see docs/ANALYSIS.md)
        }
        status = ""
    }

    private func go(_ f: Int) {
        scene.stop()
        frame = max(0, min(f, frameMax))
        scene.show(frame: frame)
    }

    private func addRange() {
        guard end >= start else { status = "invalid range"; return }
        ranges.removeAll { $0.name == name }
        ranges.append(AnimRange(name: name, start: start, end: end, fps: fps, loop: loop))
        status = "added \(name)"
    }

    private func save() {
        guard setIdx < sets.count else { return }
        let table = AnimTable(set: sets[setIdx], ranges: ranges)
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted]
        do {
            try enc.encode(table).write(to: savePath(sets[setIdx]))
            status = "saved: Files > On My iPhone > Electronic Popple > anim_\(sets[setIdx]).json"
        } catch { status = "save failed: \(error.localizedDescription)" }
    }
}

// MARK: - Stage tab

struct StagesView: View {
    @State private var stages: [String] = []
    @State private var idx = 0
    @State private var hd = Library.hd
    @State private var showSpawns = true

    var body: some View {
        VStack {
            Toggle("HD (Scale2x)", isOn: $hd).padding(.horizontal)
                .onChange(of: hd) { Library.hd = $0 }
            Toggle("Spawns", isOn: $showSpawns).padding(.horizontal)
            if !stages.isEmpty {
                Picker("Stage", selection: $idx) {
                    ForEach(0..<stages.count, id: \.self) { Text(stages[$0]).tag($0) }
                }
                .pickerStyle(.menu)
                ScrollView([.horizontal, .vertical]) {
                    let (path, div) = Library.stagePath(stages[idx])
                    if let img = UIImage(contentsOfFile: path) {
                        Image(uiImage: img)
                            .resizable()
                            .interpolation(.none)
                            .frame(width: img.size.width * img.scale / div, height: img.size.height * img.scale / div)
                            .overlay(alignment: .topLeading) {
                                if showSpawns {
                                    // the frame is always sized to the original map pixels (HD is divided by 2), so spawn coords map 1:1
                                    let k: CGFloat = 1
                                    ZStack(alignment: .topLeading) {
                                        ForEach(Array(Library.triggers(stages[idx]).enumerated()), id: \.offset) { _, t in
                                            Rectangle().fill(Color.yellow.opacity(0.12))
                                                .overlay(Rectangle().stroke(Color.yellow, lineWidth: 2))
                                                .frame(width: CGFloat(t.x1 - t.x0), height: CGFloat(t.y1 - t.y0))
                                                .offset(x: CGFloat(t.x0), y: CGFloat(t.y0))
                                        }
                                        ForEach(Array(Library.spawns(stages[idx]).enumerated()), id: \.offset) { _, s in
                                            Circle().stroke(s.ev == true ? Color.cyan : Color.red, lineWidth: 2)
                                                .frame(width: 14, height: 14)
                                                .position(x: CGFloat(s.x) * k, y: CGFloat(s.y) * k)
                                        }
                                    }
                                }
                            }
                    } else {
                        Text("missing image")
                    }
                }
            } else {
                Text("No stages found")
            }
        }
        .onAppear { stages = Library.stageNames() }
    }
}

// MARK: - Effects / SFX tab

struct EffectsView: View {
    @State private var scene = EffectScene(size: CGSize(width: 480, height: 360))
    @State private var clips: [EffectClip] = []
    @State private var sfx: [String] = []
    @State private var player: AVAudioPlayer?

    var body: some View {
        VStack(spacing: 0) {
            SpriteView(scene: scene)
                .frame(maxWidth: .infinity)
                .aspectRatio(4.0 / 3.0, contentMode: .fit)
            List {
                Section("Effects (\(clips.count))") {
                    ForEach(clips) { c in
                        Button("\(c.name)  [\(c.frames.count) frames]") { scene.play(c) }
                    }
                }
                Section("SFX (\(sfx.count))") {
                    ForEach(sfx, id: \.self) { s in Button(s) { play(s) } }
                }
            }
        }
        .onAppear {
            clips = Library.effects()
            sfx = Library.sfxNames()
        }
    }

    private func play(_ file: String) {
        let url = Library.root.appendingPathComponent("Audio/\(file)")
        try? AVAudioSession.sharedInstance().setCategory(.playback)
        try? AVAudioSession.sharedInstance().setActive(true)
        player = try? AVAudioPlayer(contentsOf: url)
        player?.play()
    }
}
