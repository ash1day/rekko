import Foundation

// The app's name and everything derived from it. The name is provisional:
// renaming means changing it here, in Resources/Info.plist and in the
// Makefile's APP_NAME.
public enum AppIdentity {
    public static let name = "TFT Screen Recorder"
    public static let bundleID = "com.ash1day.tftscreenrecorder"
    // Names the log folder and the default recordings folder.
    static let folderName = name

    // Before the rename. Settings and the default recordings folder carry over.
    static let legacyBundleID = "com.ash1day.tftrecorder"
    static let legacyFolderName = "TFTRecorder"
}
