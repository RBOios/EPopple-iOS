import SwiftUI

/// v4.131: title screen (DOS: loadTitle -> playTitle, 6 menu items).
///
/// Title art is the original composition, verified from the exe: POP?TB.PCX (da1[54],
/// 640x480, left strip with the "Electronic Popple" / "BYTE SHOCK!" logos) as the base
/// and POP?TT.PCX (da1[55], 500x480, explosion with the characters) revealed at
/// x + 0x8c (140) — playTitle's putPixelVESA(x+0x8c, ...) and 140 + 500 = 640.
/// The pixel-by-pixel reveal (Titlexy.dat, 239,488 steps) is NOT reproduced; the
/// finished picture is shown statically (see ARENA.md v4.131).
///
/// Menu (DOS labels, SwiftUI text — TITLE.PSP has no menu-label sprites, analysis #1):
/// - 1P GAME: character select (SELECT.PSP portraits) -> Arena, Stage 0 (MAP000), Lv1.
/// - CONTINUE: v4.132 — enabled when a save exists (Documents/EPoppleSave1/2.json);
///   resumes the saved run (character/level/stage/inventory) at the stage entry.
///   v4.133: two slots (EPoppleSave1/2.json); every saved slot gets its own
///   CONTINUE button (CONTINUE 1 / CONTINUE 2 when both exist).
/// - 2P GAME: disabled — iOS has no 2-player input.
/// - OPTION / CREDIT / README: v4.152 (DOS dispatch in playTitle, file 0x63630:
///   index 2 -> optionScreen file 0x64BD0, 3 -> creditScreen file 0x64840,
///   4 -> showReadMe file 0x63B00, each returning to playTitle). CREDIT shows
///   CREDIT1~3.PCX and README shows M1~M9.PCX page by page (Korean, Language==0;
///   the text is baked into the PCX art). OPTION's exe rows are SoundVolume /
///   MusicVolume sliders (0...0xc0 step 3), FrameRate 50/60/70, MultiScroll
///   on/off, joystick calibration, save-settings and return; the port wires the
///   two volume sliders to Sfx/Bgm (persisted) and shows the touch controls,
///   the DOS-only rows have no iOS equivalent. See ARENA.md v4.152.
/// - EXIT: omitted — iOS apps cannot quit themselves (DOS index 5 returns 0
///   from playTitle and main prints "Thanks for Playing..." and exits).
struct TitleView: View {
    /// Character chosen on the select screen ("CPU" or "FAN").
    var onStart: (String) -> Void
    /// v4.133: the saved runs, slot order (loaded by the app when the title appears).
    var saves: [SaveData]
    /// Continue the saved run (only offered when `saves` is non-empty).
    var onContinue: (SaveData) -> Void
    var onReplayIntro: () -> Void
    /// v4.152: which panel is over the title art (DOS: each of OPTION/CREDIT/
    /// README returns to playTitle when done).
    private enum Panel { case menu, select, option, credit, readme }
    @State private var panel: Panel = .menu
    @State private var page = 0
    @State private var soundVolume = Double(Sfx.volume)
    @State private var musicVolume = Double(Bgm.volume)
    /// v4.205: HD toggle moved here from the removed dev tab; same storage
    /// (Library.hd, UserDefaults key "hd") so existing settings carry over.
    @State private var hdEnabled = Library.hd
    /// v4.217: physical controller focus. One focus id per panel item;
    /// dpad/left stick move it, A/B confirm, Y/Menu go back. Touch is
    /// unchanged (tapping an item also moves focus to it).
    @ObservedObject private var gamepad = GamepadManager.shared
    @State private var gamepadHandlerID: UUID?
    @State private var focusedItem = "start"

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            GeometryReader { geo in
                // 640x480 DOS composition, aspect-fit and centred.
                let w = min(geo.size.width, geo.size.height * 640.0 / 480.0)
                let h = w * 480.0 / 640.0
                ZStack(alignment: .topLeading) {
                    TitleArt.view("title_tb.png")
                        .frame(width: w, height: h)
                    TitleArt.view("title_tt.png")
                        .frame(width: w * 500.0 / 640.0, height: h)
                        .offset(x: w * 140.0 / 640.0)
                }
                .frame(width: geo.size.width, height: geo.size.height)
            }
            VStack {
                Spacer()
                switch panel {
                case .menu: menuPanel
                case .select: selectPanel
                case .option: optionPanel
                case .credit: pagePanel(title: "CREDIT", pages: TitleArt.creditPages)
                case .readme: pagePanel(title: "README", pages: TitleArt.readmePages)
                }
            }
        }
        .onAppear {
            GameLog.log("TITLE show")
            if gamepadHandlerID == nil {
                gamepadHandlerID = GamepadManager.shared.setHandlers(GamepadHandlers(
                    buttonDown: { [self] button in handleGamepadButton(button) },
                    direction: { [self] direction in handleGamepadDirection(direction) }
                ))
            }
        }
        .onDisappear {
            GamepadManager.shared.clearHandlers(gamepadHandlerID)
            gamepadHandlerID = nil
        }
    }

    // MARK: v4.217 gamepad title navigation

    private var menuItems: [String] {
        ["start"] + saves.map { "continue\($0.slot)" } + ["option", "credit", "readme", "intro"]
    }

    private var panelItems: [String] {
        switch panel {
        case .menu: return menuItems
        case .select: return ["CPU", "FAN", "back"]
        case .option: return ["sound", "music", "hd", "back"]
        case .credit, .readme: return page > 0 ? ["next", "prev", "back"] : ["next", "back"]
        }
    }

    private func setPanel(_ newPanel: Panel, focus: String) {
        panel = newPanel
        focusedItem = focus
    }

    private func moveFocus(_ delta: Int) {
        let items = panelItems
        guard !items.isEmpty else { return }
        let index = items.firstIndex(of: focusedItem) ?? 0
        focusedItem = items[(index + delta + items.count) % items.count]
    }

    private func handleGamepadDirection(_ direction: GamepadDirection) {
        switch panel {
        case .menu:
            switch direction {
            case .up, .left: moveFocus(-1)
            case .down, .right: moveFocus(1)
            }
        case .select:
            switch direction {
            case .left: focusedItem = focusedItem == "FAN" ? "CPU" : focusedItem
            case .right: focusedItem = focusedItem == "CPU" ? "FAN" : focusedItem
            case .down: focusedItem = "back"
            case .up: if focusedItem == "back" { focusedItem = "CPU" }
            }
        case .option:
            switch direction {
            case .up: moveFocus(-1)
            case .down: moveFocus(1)
            case .left: adjustFocusedOption(by: -1)
            case .right: adjustFocusedOption(by: 1)
            }
        case .credit, .readme:
            switch direction {
            case .up, .left: moveFocus(-1)
            case .down, .right: moveFocus(1)
            }
        }
    }

    private func adjustFocusedOption(by steps: Int) {
        switch focusedItem {
        case "sound":
            soundVolume = min(1, max(0, soundVolume + Double(steps) / 64.0))
            Sfx.volume = Float(soundVolume)
        case "music":
            musicVolume = min(1, max(0, musicVolume + Double(steps) / 64.0))
            Bgm.volume = Float(musicVolume)
        case "hd":
            hdEnabled.toggle()
            Library.hd = hdEnabled
        default:
            break
        }
    }

    private func handleGamepadButton(_ button: GamepadButton) {
        switch button {
        case .a, .b:
            confirmFocused()
        case .y, .menu:
            goBack()
        case .leftShoulder:
            if panel == .option { adjustFocusedOption(by: -1) }
            else if panel == .credit || panel == .readme { previousPage() }
        case .rightShoulder:
            if panel == .option { adjustFocusedOption(by: 1) }
            else if panel == .credit { advancePage(TitleArt.creditPages.count) }
            else if panel == .readme { advancePage(TitleArt.readmePages.count) }
        case .x:
            break
        }
    }

    private func goBack() {
        switch panel {
        case .menu: break
        case .select: setPanel(.menu, focus: "start")
        case .option: setPanel(.menu, focus: "option")
        case .credit: setPanel(.menu, focus: "credit")
        case .readme: setPanel(.menu, focus: "readme")
        }
    }

    private func confirmFocused() {
        switch panel {
        case .menu:
            switch focusedItem {
            case "start": setPanel(.select, focus: "CPU")
            case "option": setPanel(.option, focus: "sound")
            case "credit": page = 0; setPanel(.credit, focus: "next")
            case "readme": page = 0; setPanel(.readme, focus: "next")
            case "intro": onReplayIntro()
            default:
                if let save = saves.first(where: { "continue\($0.slot)" == focusedItem }) {
                    onContinue(save)
                }
            }
        case .select:
            if focusedItem == "back" { goBack() }
            else {
                GameLog.log("TITLE start char=\(focusedItem) stage=MAP000")
                onStart(focusedItem)
            }
        case .option:
            if focusedItem == "back" { goBack() }
            else { adjustFocusedOption(by: 1) }
        case .credit:
            if focusedItem == "back" { goBack() }
            else if focusedItem == "prev" { previousPage() }
            else { advancePage(TitleArt.creditPages.count) }
        case .readme:
            if focusedItem == "back" { goBack() }
            else if focusedItem == "prev" { previousPage() }
            else { advancePage(TitleArt.readmePages.count) }
        }
    }

    private var menuPanel: some View {
        VStack(spacing: 10) {
            if gamepad.isConnected {
                Text("컨트롤러 연결됨 · 방향키/스틱 이동 · A/B 확인")
                    .font(.caption2).foregroundColor(.gray)
            }
            menuButton("1P GAME", focused: focusedItem == "start") {
                setPanel(.select, focus: "CPU")
            }
            // v4.133: a new game uses a free slot; only when both slots are full does
            // it overwrite the oldest save — say so in that case, nothing otherwise.
            if saves.count >= SaveStore.slotCount {
                Text("저장이 2개 다 있으면 새 게임은 가장 오래된 저장을 지웁니다").font(.caption2).foregroundColor(.gray)
            }
            if saves.isEmpty {
                menuButton("CONTINUE", enabled: false, note: "세이브가 아직 없습니다") {}
            } else if saves.count == 1, let s = saves.first {
                menuButton("CONTINUE", note: "\(s.character) Lv\(s.level) · \(s.stageLabel) · 목숨 \(s.lives)",
                           focused: focusedItem == "continue\(s.slot)") {
                    focusedItem = "continue\(s.slot)"
                    onContinue(s)
                }
            } else {
                ForEach(saves, id: \.slot) { s in
                    menuButton("CONTINUE \(s.slot)", note: "\(s.character) Lv\(s.level) · \(s.stageLabel) · 목숨 \(s.lives)",
                               focused: focusedItem == "continue\(s.slot)") {
                        focusedItem = "continue\(s.slot)"
                        onContinue(s)
                    }
                }
            }
            menuButton("2P GAME", enabled: false, note: "iOS는 2인 입력이 없어 미지원") {}
            // v4.152: DOS menu indices 2/3/4, in DOS order. EXIT (index 5) is
            // omitted: iOS apps cannot quit themselves.
            HStack(spacing: 10) {
                menuButton("OPTION", focused: focusedItem == "option") { setPanel(.option, focus: "sound") }
                menuButton("CREDIT", focused: focusedItem == "credit") { page = 0; setPanel(.credit, focus: "next") }
                menuButton("README", focused: focusedItem == "readme") { page = 0; setPanel(.readme, focus: "next") }
            }
            Button("인트로 다시 보기") {
                focusedItem = "intro"
                onReplayIntro()
            }
                .font(.caption).foregroundColor(.white.opacity(0.7))
                .padding(.horizontal, 10).padding(.vertical, 4)
                .background(RoundedRectangle(cornerRadius: 8)
                    .fill(focusedItem == "intro" ? Color.white.opacity(0.35) : Color.clear))
                .overlay(RoundedRectangle(cornerRadius: 8)
                    .stroke(focusedItem == "intro" ? Color.yellow : Color.clear, lineWidth: 2))
        }
        .padding(.horizontal, 32)
        .padding(.vertical, 16)
        .background(Color.black.opacity(0.55))
    }

    private func menuButton(_ label: String, enabled: Bool = true, note: String? = nil,
                            focused: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 2) {
                Text(label).font(Font.title3.bold())
                    .foregroundColor(enabled ? .white : .gray)
                if let note = note {
                    Text(note).font(.caption2).foregroundColor(.gray)
                }
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 8)
            .background(RoundedRectangle(cornerRadius: 10)
                .fill(enabled ? Color.white.opacity(focused ? 0.35 : 0.15) : Color.white.opacity(0.05)))
            .overlay(RoundedRectangle(cornerRadius: 10)
                .stroke(focused && enabled ? Color.yellow : Color.clear, lineWidth: 2))
        }
        .disabled(!enabled)
    }

    /// DOS playSelectScreen (1P: CPU/FAN choice). v4.210: the cards show the
    /// characters' idle sprites (CPU frame 62 / FAN frame 30, Lv1 sets) via
    /// Library.frameImage — the select/portrait_*.png files used before are
    /// purple jagged decoration shapes, not portraits (see v4.209). They are
    /// kept only as a fallback if the sprite frame is missing.
    private var selectPanel: some View {
        VStack(spacing: 12) {
            TitleArt.view("select/label_1p.png")
                .aspectRatio(contentMode: .fit).frame(height: 44)
            HStack(spacing: 24) {
                characterCard(character: "CPU", portrait: "select/portrait_cpu.png")
                characterCard(character: "FAN", portrait: "select/portrait_fan.png")
            }
            smallButton("뒤로", item: "back") { goBack() }
        }
        .padding(.horizontal, 32)
        .padding(.vertical, 16)
        .background(Color.black.opacity(0.55))
    }

    /// v4.217: small panel button with gamepad-focus highlight; tapping
    /// it also moves focus there.
    private func smallButton(_ label: String, item: String, bold: Bool = false,
                             action: @escaping () -> Void) -> some View {
        Button {
            focusedItem = item
            action()
        } label: {
            Text(label)
                .font(bold ? Font.caption.bold() : .caption)
                .foregroundColor(.white.opacity(bold ? 1 : 0.7))
                .padding(.horizontal, 10).padding(.vertical, 4)
                .background(RoundedRectangle(cornerRadius: 8)
                    .fill(focusedItem == item ? Color.white.opacity(0.35) : Color.clear))
                .overlay(RoundedRectangle(cornerRadius: 8)
                    .stroke(focusedItem == item ? Color.yellow : Color.clear, lineWidth: 2))
        }
    }

    /// v4.152: CREDIT / README page viewer. The exe reveals each PCX with a
    /// strip animation and waits for Enter/Space/click before the next page,
    /// then returns to playTitle; the port shows the finished page and
    /// advances on tap or the next button (last page returns to the menu).
    private func pagePanel(title: String, pages: [String]) -> some View {
        VStack(spacing: 8) {
            HStack {
                Text(title).font(.headline).foregroundColor(.white)
                Spacer()
                Text("\(page + 1) / \(pages.count)").font(.caption).foregroundColor(.gray)
            }
            TitleArt.view(pages[min(page, pages.count - 1)])
                .aspectRatio(contentMode: .fit)
                .frame(maxHeight: 380)
                .background(Color.black)
                .onTapGesture { focusedItem = "next"; advancePage(pages.count) }
            HStack(spacing: 24) {
                smallButton("뒤로", item: "back") { goBack() }
                if page > 0 {
                    smallButton("이전", item: "prev") { previousPage() }
                }
                smallButton(page + 1 < pages.count ? "다음" : "닫기", item: "next", bold: true) {
                    advancePage(pages.count)
                }
            }
        }
        .padding(.horizontal, 24)
        .padding(.vertical, 12)
        .background(Color.black.opacity(0.75))
    }

    private func previousPage() {
        if page > 0 { page -= 1 }
        if page == 0 && focusedItem == "prev" { focusedItem = "next" }
    }

    private func advancePage(_ count: Int) {
        if page + 1 < count { page += 1 } else { goBack() }
    }

    /// v4.152: OPTION. Exe rows (optionScreen, file 0x64BD0): SoundVolume and
    /// MusicVolume sliders (0...0xc0, step 3 = 1/64 here), FrameRate 50/60/70,
    /// MultiScroll on/off, joystick calibration, save settings (writes
    /// POPPLE.CFG), return. The port wires the two volumes to Sfx/Bgm and
    /// persists them automatically (the save row); FrameRate/MultiScroll/
    /// joystick have no iOS equivalent and are noted, not faked. The touch
    /// controls are listed because the DOS key-settings screen has no port
    /// equivalent either.
    private var optionPanel: some View {
        VStack(spacing: 10) {
            Text("OPTION").font(.headline).foregroundColor(.white)
            volumeRow(label: "효과음 볼륨", item: "sound", value: $soundVolume) { Sfx.volume = Float($0) }
            volumeRow(label: "음악 볼륨", item: "music", value: $musicVolume) { Bgm.volume = Float($0) }
            hdRow
            Text("조작: 왼쪽 스틱 이동 · 다이아몬드 위 교대 · 왼쪽 아이템(길게 눌러 교체) · 오른쪽 공격 · 아래 점프\n컨트롤러: 스틱/방향키 이동 · A 점프 · B 공격 · X 아이템(길게 눌러 교체) · Y 교대 · LB/RB 아이템 교체")
                .font(.caption2).foregroundColor(.gray)
                .multilineTextAlignment(.center)
            Text("원작의 프레임 속도(50/60/70)·다중 스크롤·조이스틱 조정은 iOS에 해당이 없어 생략했습니다. 볼륨·HD 설정은 자동 저장됩니다.")
                .font(.caption2).foregroundColor(.gray)
                .multilineTextAlignment(.center)
            smallButton("뒤로", item: "back") { goBack() }
        }
        .padding(.horizontal, 32)
        .padding(.vertical, 16)
        .background(
            ZStack {
                TitleArt.view(TitleArt.optionBackground)
                    .aspectRatio(contentMode: .fill)
                    .opacity(0.35)
                Color.black.opacity(0.55)
            }
            .clipped()
        )
    }

    private func volumeRow(label: String, item: String, value: Binding<Double>,
                           apply: @escaping (Double) -> Void) -> some View {
        HStack(spacing: 12) {
            Text(label).font(.caption).foregroundColor(.white)
                .frame(width: 76, alignment: .leading)
            Text("작게").font(.caption2).foregroundColor(.gray)
            Slider(value: value, in: 0...1, step: 1.0 / 64.0)
                .onChange(of: value.wrappedValue) { focusedItem = item; apply($0) }
            Text("크게").font(.caption2).foregroundColor(.gray)
            // v4.218: current volume as a percent; fixed width + tabular
            // digits so the slider does not jump while dragging or when the
            // gamepad adjusts the row.
            Text("\(Int((value.wrappedValue * 100).rounded()))%")
                .font(Font.caption.monospacedDigit())
                .foregroundColor(.white)
                .frame(width: 44, alignment: .trailing)
        }
        .padding(.horizontal, 8).padding(.vertical, 4)
        .background(RoundedRectangle(cornerRadius: 8)
            .fill(focusedItem == item ? Color.white.opacity(0.2) : Color.clear))
        .overlay(RoundedRectangle(cornerRadius: 8)
            .stroke(focusedItem == item ? Color.yellow : Color.clear, lineWidth: 2))
    }

    /// v4.205: HD on/off (upscaled resources, hd1~hd8.pack). Writes the same
    /// Library.hd the removed dev toggle used; texture lookups read it per
    /// call, so it applies from the next game start / stage load.
    private var hdRow: some View {
        HStack(spacing: 12) {
            Text("HD 그래픽").font(.caption).foregroundColor(.white)
                .frame(width: 76, alignment: .leading)
            Text(hdEnabled ? "켜짐" : "꺼짐").font(.caption2).foregroundColor(.gray)
            Spacer()
            Toggle("", isOn: $hdEnabled)
                .labelsHidden()
                .onChange(of: hdEnabled) { focusedItem = "hd"; Library.hd = $0 }
        }
        .padding(.horizontal, 8).padding(.vertical, 4)
        .background(RoundedRectangle(cornerRadius: 8)
            .fill(focusedItem == "hd" ? Color.white.opacity(0.2) : Color.clear))
        .overlay(RoundedRectangle(cornerRadius: 8)
            .stroke(focusedItem == "hd" ? Color.yellow : Color.clear, lineWidth: 2))
    }

    private func characterCard(character: String, portrait: String) -> some View {
        Button {
            focusedItem = character
            GameLog.log("TITLE start char=\(character) stage=MAP000")
            onStart(character)
        } label: {
            VStack(spacing: 6) {
                // v4.210: idle sprite (CPU 62 / FAN 30 from the Lv1 set), the
                // same frames the swap button uses; portrait file is only a
                // fallback if the frame is missing from the packs.
                if let img = Library.frameImage(set: character + "LV1X",
                                                frame: character == "FAN" ? 30 : 62) {
                    Image(uiImage: img)
                        .resizable()
                        .interpolation(.none)
                        .aspectRatio(contentMode: .fit)
                        .frame(width: 104, height: 110)
                } else {
                    TitleArt.view(portrait)
                        .aspectRatio(contentMode: .fit).frame(height: 110)
                }
                Text(character).font(Font.title3.bold()).foregroundColor(.white)
            }
            .frame(width: 120)
            .padding(.vertical, 8)
            .background(RoundedRectangle(cornerRadius: 10)
                .fill(Color.white.opacity(focusedItem == character ? 0.35 : 0.15)))
            .overlay(RoundedRectangle(cornerRadius: 10)
                .stroke(focusedItem == character ? Color.yellow : Color.clear, lineWidth: 2))
        }
    }
}
