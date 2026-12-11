import SwiftUI

/// v4.131: art for the title / intro / ending flow, as loose files under Resources/Title/
/// (no pack rebuild: Library.data() falls back to loose files, and project.yml bundles
/// the GameData folder as resources). Exported by tools/export_title.py from the DOS
/// archives (PCX/PSP) and the FLI samples decoded during the v4.131 analysis.
///
/// DOS order (TITLE_FLOW_ANALYSIS.md): logo (Byte.pop, 90 frames) -> intro (Scene.pop,
/// 855 frames) -> title -> ... -> final boss -> ending FLI (Popple.da6, 519 frames) ->
/// ending stills (ENF/ED, 12) -> program exit (iOS: back to the title instead).
enum TitleArt {
    /// UIImage for a file under Resources/Title/ (nil + one log line if missing).
    static func image(_ rel: String) -> UIImage? {
        guard let d = Library.data("Title/" + rel), let img = UIImage(data: d) else {
            GameLog.log("TITLE art missing Title/\(rel)", key: "titleart:\(rel)")
            return nil
        }
        return img
    }
    /// SwiftUI view for a Title/ image (empty view if the file is missing).
    static func view(_ rel: String) -> some View {
        Group {
            if let img = image(rel) { Image(uiImage: img).resizable() }
            else { Color.clear }
        }
    }

    /// Byte.pop logo samples (10): every 10th FLI frame + the last (89).
    static let logoFrames = [0, 10, 20, 30, 40, 50, 60, 70, 80, 89]
    /// Scene.pop intro samples (36): every 30th FLI frame + the palette-switch points
    /// 159/247/397/486/677 and the last frame (854).
    static let sceneFrames = [0, 30, 60, 90, 120, 150, 159, 160, 180, 210, 240, 247, 270, 300,
                              330, 360, 390, 397, 420, 450, 480, 486, 510, 540, 570, 600, 630,
                              660, 677, 690, 720, 750, 780, 810, 840, 854]
    /// Popple.da6 ending samples (20): every 30th FLI frame + the palette switch (210),
    /// the voice frame (225) and the last frame (518).
    static let endingFrames = [0, 30, 60, 90, 120, 150, 180, 210, 225, 240, 270, 300,
                               330, 360, 390, 420, 450, 480, 510, 518]
    /// Ending stills in the exe's showEnding order (da1[74-77] ENF1-4, da1[79-86] ED1-8).
    /// ENF5 is NOT shown: on a fresh boot->ending path the exe never writes 1 to
    /// DS:0x7bb3, so the original never displays it (analysis SS2.7).
    static let endingStills = ["ENF1", "ED1", "ED2", "ENF2", "ED3", "ED4",
                               "ENF3", "ED5", "ED6", "ENF4", "ED7", "ED8"]
    /// v4.152: CREDIT pages in exe order (creditScreen, file 0x64840: Language==0
    /// loads CREDIT1~3.PCX da1[29-31], 500x480; otherwise ECRED1~3 da1[109-111]).
    static let creditPages = ["credit/credit1.png", "credit/credit2.png", "credit/credit3.png"]
    /// v4.152: README pages in exe order (showReadMe, file 0x63B00: Korean loads
    /// M1~M8.PCX da1[36-43] + M9.PCX da1[99], 640x480; English EM1~8 + M9,
    /// Japanese JM1~9). The manual text is baked into the PCX art, so the pages
    /// ship as images — there is no character-code text to decode.
    static let readmePages = (1...9).map { "readme/m\($0).png" }
    /// v4.152: OPTION background (optionScreen, file 0x64BD0: OPTIONK.PCX
    /// da1[53] for Korean, OPTION.PCX da1[51] otherwise, 500x480).
    static let optionBackground = "option_k.png"
}
