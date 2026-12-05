import Foundation
import Testing
import TFTRecorder

// Lines from TFT's GameUserSettings.ini (standalone client, 2026-12).
private let windowedIni = """
    ;METADATA=(Diff=true, UseCommands=true)
    [/Script/TFTSettings.TFTUserSettings]
    LastWindowedResolution=(X=1920,Y=1080)
    FullscreenMode=2
    LastConfirmedFullscreenMode=2
    PreferredFullscreenMode=1
    """

struct TFTWindowModeTests {
    @Test("FullscreenMode=2 is windowed") func fullscreenMode2IsWindowed() {
        #expect(TFTWindowMode.parse(ini: windowedIni) == .windowed)
    }

    @Test("FullscreenMode=0 is fullscreen and 1 is borderless") func fullscreenMode0IsFullscreenAnd1IsBorderless() {
        // Unreal's EWindowMode. LastConfirmed… and Preferred… are other settings.
        let fullscreen = windowedIni.replacingOccurrences(of: "\nFullscreenMode=2", with: "\nFullscreenMode=0")
        let borderless = windowedIni.replacingOccurrences(of: "\nFullscreenMode=2", with: "\nFullscreenMode=1")
        #expect(TFTWindowMode.parse(ini: fullscreen) == .fullscreen)
        #expect(TFTWindowMode.parse(ini: borderless) == .borderless)
    }

    @Test("a file without the setting gives no mode") func aFileWithoutTheSettingGivesNoMode() {
        #expect(TFTWindowMode.parse(ini: "[/Script/Engine.GameUserSettings]\nbUseDesiredScreenHeight=False") == nil)
    }
}
