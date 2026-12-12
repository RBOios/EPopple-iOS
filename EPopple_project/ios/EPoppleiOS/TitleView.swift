import SwiftUI

/// v4.131: title screen (DOS: loadTitle -> playTitle, 6 menu items).
///
/// v4.219: DOS layout. The art is the original composition: POP?TB.PCX
/// (da1[54], 640x480, left strip with the "Electronic Popple" / "BYTE
/// SHOCK!" logos) as the base and POP?TT.PCX (da1[55], 500x480,
/// explosion with the characters) at x + 0x8c (140) — playTitle's
/// putPixelVESA(x+0x8c, ...) and 140 + 500 = 640. The big 3D logo is NOT
/// in either PCX: it is TITLE.PSP letter sprites assembled by TITLE.NFS
/// frames 14 (blue "Electronic", letters 0..14) and 15 (red "Popple",
/// letters 30..35), exported by tools/export_title_logo.py as
/// Title/title_logo.png (457x213, frame 15 shifted +120/+45 from the
/// shared NFS anchor, measured from the DOS screenshot). The logo is
/// overlaid at (140,165) in 640x480 space, scaled to 370 wide.
/// The pixel-by-pixel reveal (Titlexy.dat, 239,488 steps) is NOT
/// reproduced; the finished picture is shown statically (see ARENA.md
/// v4.131). The menu sits on the left strip in DOS order with Korean
/// labels (see menuSidebar): 1P GAME, CONTINUE, 2P GAME, OPTION,
/// CREDIT, README, EXIT — current item white, others dim red-brown,
/// disabled items grey. CONTINUE is a port addition (DOS loads from the
/// key-select screen); EXIT is shown greyed, iOS cannot quit (v4.131).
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
    /// v4.237: character highlighted on the DOS select screen. Kept
    /// separate from focusedItem so moving gamepad focus to "back"
    /// does not flip the artwork back to CPU.
    @State private var selectedCharacter = "CPU"

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            GeometryReader { geo in
                // v4.219: DOS 640x480 composition, aspect-fit INSIDE the safe
                // area so the sidebar/logo are never clipped by the Face ID
                // notch or rounded corners. The menu (menuSidebar) and the
                // logo overlay are positioned in 640x480 art coordinates.
                let sa = geo.safeAreaInsets
                let availW = max(0, geo.size.width - sa.leading - sa.trailing)
                let availH = max(0, geo.size.height - sa.top - sa.bottom)
                let w = min(availW, availH * 640.0 / 480.0)
                let h = w * 480.0 / 640.0
                ZStack(alignment: .topLeading) {
                    TitleArt.view("title_tb.png")
                        .frame(width: w, height: h)
                    TitleArt.view("title_tt.png")
                        .frame(width: w * 500.0 / 640.0, height: h)
                        .offset(x: w * 140.0 / 640.0)
                    TitleArt.view("title_logo.png")
                        .frame(width: w * 370.0 / 640.0,
                               height: w * 370.0 / 640.0 * 213.0 / 457.0)
                        .offset(x: w * 140.0 / 640.0, y: h * 165.0 / 480.0)
                    if panel == .menu {
                        menuSidebar(artH: h)
                            .offset(x: w * 10.0 / 640.0, y: h * 212.0 / 480.0)
                    }
                }
                .frame(width: w, height: h)
                .frame(width: geo.size.width, height: geo.size.height)
            }
            if panel != .menu {
                // v4.237: the select screen is a full-screen DOS picture
                // on black, no scrim over the title art.
                if panel != .select {
                    Color.black.opacity(0.45).ignoresSafeArea()
                }
                panelContent
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            if panel == .menu && gamepad.isConnected {
                VStack {
                    Spacer()
                    Text("컨트롤러 연결됨 · 방향키/스틱 이동 · A/B 확인")
                        .font(.caption2).foregroundColor(.gray)
                        .padding(.bottom, 8)
                }
            }
        }
        .onAppear {
            GameLog.log("TITLE show")
            // v4.230: DOS playTitle appearance sounds TITLE1 then TITLE2
            // (da2[96]/[97], ~0.5 s each, sequential).
            Sfx.play("TITLE1")
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { Sfx.play("TITLE2") }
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
        let next = items[(index + delta + items.count) % items.count]
        if next != focusedItem { Sfx.play("SELECT1") }   // v4.230: focus move
        focusedItem = next
    }

    private func handleGamepadDirection(_ direction: GamepadDirection) {
        switch panel {
        case .menu:
            switch direction {
            case .up, .left: moveFocus(-1)
            case .down, .right: moveFocus(1)
            }
        case .select:
            let before = focusedItem
            switch direction {
            case .left: focusedItem = "CPU"; selectedCharacter = "CPU"
            case .right: focusedItem = "FAN"; selectedCharacter = "FAN"
            case .down: focusedItem = "back"
            case .up: if focusedItem == "back" { focusedItem = selectedCharacter }
            }
            if focusedItem != before { Sfx.play("SELECT1") }   // v4.230: focus move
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
        Sfx.play("SELECT3")   // v4.230: option change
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
        // v4.230: SELECT2 confirm (character select included); the OPTION
        // panel's adjust path plays SELECT3 instead (adjustFocusedOption).
        if panel != .option || focusedItem == "back" { Sfx.play("SELECT2") }
        switch panel {
        case .menu:
            switch focusedItem {
            case "start": setPanel(.select, focus: selectedCharacter)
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

    /// v4.219: the non-menu panel, centred over the title art with a
    /// dimming scrim (the menu stays on the left strip instead).
    private var panelContent: some View {
        Group {
            switch panel {
            case .menu: EmptyView()
            case .select: selectPanel
            case .option: optionPanel
            case .credit: pagePanel(title: "CREDIT", pages: TitleArt.creditPages)
            case .readme: pagePanel(title: "README", pages: TitleArt.readmePages)
            }
        }
    }

    /// v4.219: DOS menu on the left strip (TB art, x 0..140 in 640x480),
    /// in DOS order with Korean labels. Rows start at y 212 (DOS ~218)
    /// with ~23pt pitch at 480 height, so up to 9 rows end before the
    /// BYTE SHOCK logo (~y 425). Current/focused item is white, other
    /// enabled items are dim red-brown like the original, disabled items
    /// are grey. CONTINUE rows are a port addition (DOS loads from the
    /// key-select screen) — shown only when a save exists; with no save
    /// a greyed "이어 하기" row is shown instead. The "both slots full"
    /// overwrite warning from the old bottom menu is dropped (no room
    /// on the strip); the overwrite itself still applies.
    private func menuSidebar(artH h: CGFloat) -> some View {
        let fontSize = max(11, h * 0.036)
        return VStack(alignment: .leading, spacing: h * 0.008) {
            sidebarRow("혼자 하기", item: "start", fontSize: fontSize) {
                setPanel(.select, focus: selectedCharacter)
            }
            if saves.isEmpty {
                sidebarRow("이어 하기", item: "", enabled: false, fontSize: fontSize) {}
            } else {
                ForEach(saves, id: \.slot) { s in
                    sidebarRow("이어 하기 \(s.slot)", item: "continue\(s.slot)", fontSize: fontSize) {
                        focusedItem = "continue\(s.slot)"
                        onContinue(s)
                    }
                }
            }
            sidebarRow("같이 하기", item: "", enabled: false, fontSize: fontSize) {}
            sidebarRow("게임 설정", item: "option", fontSize: fontSize) {
                setPanel(.option, focus: "sound")
            }
            sidebarRow("만든 사람들", item: "credit", fontSize: fontSize) {
                page = 0; setPanel(.credit, focus: "next")
            }
            sidebarRow("도움말", item: "readme", fontSize: fontSize) {
                page = 0; setPanel(.readme, focus: "next")
            }
            sidebarRow("끝내기", item: "", enabled: false, fontSize: fontSize) {}
            sidebarRow("인트로 다시 보기", item: "intro", fontSize: max(10, h * 0.026)) {
                focusedItem = "intro"
                onReplayIntro()
            }
        }
    }

    /// One sidebar menu row. Focus (gamepad yellow outline + white
    /// background) is the v4.217 behaviour, restyled for the strip.
    private func sidebarRow(_ label: String, item: String, enabled: Bool = true,
                            fontSize: CGFloat, action: @escaping () -> Void) -> some View {
        let focused = !item.isEmpty && focusedItem == item
        return Button {
            if !item.isEmpty { focusedItem = item }
            Sfx.play("SELECT2")   // v4.230: menu confirm
            action()
        } label: {
            Text(label)
                .font(.system(size: fontSize, weight: .bold))
                .foregroundColor(focused ? .white
                    : enabled ? Color(red: 0.78, green: 0.52, blue: 0.45)
                    : Color.white.opacity(0.35))
                .shadow(color: .black, radius: 1, x: 1, y: 1)
                .padding(.horizontal, 6).padding(.vertical, 1)
                .background(RoundedRectangle(cornerRadius: 6)
                    .fill(focused ? Color.white.opacity(0.18) : Color.clear))
                .overlay(RoundedRectangle(cornerRadius: 6)
                    .stroke(focused ? Color.yellow : Color.clear, lineWidth: 2))
        }
        .disabled(!enabled)
    }

    /// v4.237: DOS character-select screen (playSelectScreen, exe file
    /// 0x6CD40 -> processSelectScreen1 file 0xDB8C0). The whole picture
    /// is original art composed by tools/export_select.py: SELPIC.PCX
    /// (da1[58], both 3D renders in circles, SELECT CHARACTER text and
    /// the stat blocks baked in — MIN/CPU SPEED 3 POWER 2 STAMINA 5,
    /// MAX/FAN SPEED 2 POWER 3 STAMINA 4) rendered with SEL.PAL
    /// (da1[18]) and the exe's palette split (indices 0..119 grey /
    /// 120..255 colour for CPU, swapped for FAN), plus the SELECT.PSP
    /// (da4[107]) burst + "I Player" label at the exe's positions.
    /// Selected character is in colour with the burst, the other is
    /// grayscale — exactly the DOS palette fade's end state.
    /// Touch: tapping the unselected half switches (SELECT1, like DOS
    /// left/right), tapping the selected half starts (SELECT2).
    /// Gamepad: left/right switch, A/B confirm, down = back button.
    private var selectPanel: some View {
        GeometryReader { geo in
            let sa = geo.safeAreaInsets
            let availW = max(0, geo.size.width - sa.leading - sa.trailing)
            let availH = max(0, geo.size.height - sa.top - sa.bottom)
            let w = min(availW, availH * 640.0 / 480.0)
            let h = w * 480.0 / 640.0
            ZStack(alignment: .topLeading) {
                TitleArt.view(selectedCharacter == "FAN"
                              ? "select/select_fan.png" : "select/select_cpu.png")
                    .frame(width: w, height: h)
                HStack(spacing: 0) {
                    selectTapZone(character: "CPU", width: w / 2, height: h)
                    selectTapZone(character: "FAN", width: w / 2, height: h)
                }
                smallButton("뒤로", item: "back") { goBack() }
                    .offset(x: w - 64, y: h - 36)
            }
            .frame(width: w, height: h)
            .frame(width: geo.size.width, height: geo.size.height)
        }
    }

    /// v4.237: invisible half-screen tap target over one character.
    private func selectTapZone(character: String, width: CGFloat, height: CGFloat) -> some View {
        Button {
            if selectedCharacter == character {
                focusedItem = character
                Sfx.play("SELECT2")   // v4.230: character select confirm
                GameLog.log("TITLE start char=\(character) stage=MAP000")
                onStart(character)
            } else {
                selectedCharacter = character
                focusedItem = character
                Sfx.play("SELECT1")   // DOS left/right switch
            }
        } label: {
            Color.clear.frame(width: width, height: height)
                .contentShape(Rectangle())
        }
    }

    /// v4.217: small panel button with gamepad-focus highlight; tapping
    /// it also moves focus there.
    private func smallButton(_ label: String, item: String, bold: Bool = false,
                             action: @escaping () -> Void) -> some View {
        Button {
            focusedItem = item
            Sfx.play("SELECT2")   // v4.230: panel confirm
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
                .onTapGesture { focusedItem = "next"; Sfx.play("SELECT2"); advancePage(pages.count) }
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
                .onChange(of: value.wrappedValue) { focusedItem = item; Sfx.play("SELECT3"); apply($0) }   // v4.230: option change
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
                .onChange(of: hdEnabled) { focusedItem = "hd"; Sfx.play("SELECT3"); Library.hd = $0 }   // v4.230: option change
        }
        .padding(.horizontal, 8).padding(.vertical, 4)
        .background(RoundedRectangle(cornerRadius: 8)
            .fill(focusedItem == "hd" ? Color.white.opacity(0.2) : Color.clear))
        .overlay(RoundedRectangle(cornerRadius: 8)
            .stroke(focusedItem == "hd" ? Color.yellow : Color.clear, lineWidth: 2))
    }

}
