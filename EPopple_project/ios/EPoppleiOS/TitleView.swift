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
/// - OPTION / CREDIT / README / EXIT: omitted in v4.131. EXIT has no meaning on iOS
///   (the app cannot quit itself); OPTION is the Arena tab toggles for now, CREDIT and
///   README (CREDIT*/ECRED*/JM* PCX) are not exported yet. See ARENA.md v4.131.
struct TitleView: View {
    /// Character chosen on the select screen ("CPU" or "FAN").
    var onStart: (String) -> Void
    /// v4.133: the saved runs, slot order (loaded by the app when the title appears).
    var saves: [SaveData]
    /// Continue the saved run (only offered when `saves` is non-empty).
    var onContinue: (SaveData) -> Void
    var onReplayIntro: () -> Void
    @State private var showSelect = false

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
                if showSelect { selectPanel } else { menuPanel }
            }
        }
        .onAppear { GameLog.log("TITLE show") }
    }

    private var menuPanel: some View {
        VStack(spacing: 10) {
            menuButton("1P GAME") { showSelect = true }
            // v4.133: a new game uses a free slot; only when both slots are full does
            // it overwrite the oldest save — say so in that case, nothing otherwise.
            if saves.count >= SaveStore.slotCount {
                Text("저장이 2개 다 있으면 새 게임은 가장 오래된 저장을 지웁니다").font(.caption2).foregroundColor(.gray)
            }
            if saves.isEmpty {
                menuButton("CONTINUE", enabled: false, note: "세이브가 아직 없습니다") {}
            } else if saves.count == 1, let s = saves.first {
                menuButton("CONTINUE", note: "\(s.character) Lv\(s.level) · \(s.stageLabel) · 목숨 \(s.lives)") { onContinue(s) }
            } else {
                ForEach(saves, id: \.slot) { s in
                    menuButton("CONTINUE \(s.slot)", note: "\(s.character) Lv\(s.level) · \(s.stageLabel) · 목숨 \(s.lives)") { onContinue(s) }
                }
            }
            menuButton("2P GAME", enabled: false, note: "iOS는 2인 입력이 없어 미지원") {}
            Button("인트로 다시 보기") { onReplayIntro() }
                .font(.caption).foregroundColor(.white.opacity(0.7))
        }
        .padding(.horizontal, 32)
        .padding(.vertical, 16)
        .background(Color.black.opacity(0.55))
    }

    private func menuButton(_ label: String, enabled: Bool = true, note: String? = nil, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 2) {
                Text(label).font(.title3).bold()
                    .foregroundColor(enabled ? .white : .gray)
                if let note = note {
                    Text(note).font(.caption2).foregroundColor(.gray)
                }
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 8)
            .background(RoundedRectangle(cornerRadius: 10)
                .fill(enabled ? Color.white.opacity(0.15) : Color.white.opacity(0.05)))
        }
        .disabled(!enabled)
    }

    /// DOS playSelectScreen (1P: CPU/FAN choice). Portraits are SELECT.PSP sprites
    /// 0 (pink, "I Player") and 1 (blue, "II Player"); which portrait is CPU and which
    /// is FAN is a guess — the exe's select screen labels them by player number, not
    /// by character (see ARENA.md v4.131).
    private var selectPanel: some View {
        VStack(spacing: 12) {
            TitleArt.view("select/label_1p.png")
                .aspectRatio(contentMode: .fit).frame(height: 44)
            HStack(spacing: 24) {
                characterCard(character: "CPU", portrait: "select/portrait_cpu.png")
                characterCard(character: "FAN", portrait: "select/portrait_fan.png")
            }
            Button("뒤로") { showSelect = false }
                .font(.caption).foregroundColor(.white.opacity(0.7))
        }
        .padding(.horizontal, 32)
        .padding(.vertical, 16)
        .background(Color.black.opacity(0.55))
    }

    private func characterCard(character: String, portrait: String) -> some View {
        Button {
            GameLog.log("TITLE start char=\(character) stage=MAP000")
            onStart(character)
        } label: {
            VStack(spacing: 6) {
                TitleArt.view(portrait)
                    .aspectRatio(contentMode: .fit).frame(height: 110)
                Text(character).font(.title3).bold().foregroundColor(.white)
            }
            .frame(width: 120)
            .padding(.vertical, 8)
            .background(RoundedRectangle(cornerRadius: 10).fill(Color.white.opacity(0.15)))
        }
    }
}
