import AppKit
import SwiftUI

// The Settings window (⌘, from the menu).
struct SettingsView: View {
    @ObservedObject var viewModel: RecorderViewModel

    var body: some View {
        TabView {
            Tab("General", systemImage: "gearshape") {
                GeneralSettings(viewModel: viewModel)
            }
            Tab("Recording", systemImage: "video") {
                RecordingSettingsForm(viewModel: viewModel)
            }
            Tab("Storage", systemImage: "externaldrive") {
                StorageSettings(viewModel: viewModel)
            }
        }
        .frame(width: 520)
        .fixedSize(horizontal: false, vertical: true)
        // The window takes each tab's height; a scrollable grouped Form still
        // came out a few points short and showed a scroller.
        .scrollDisabled(true)
    }
}

private struct GeneralSettings: View {
    @ObservedObject var viewModel: RecorderViewModel

    var body: some View {
        Form {
            Toggle("Record TFT matches automatically", isOn: $viewModel.autoRecord)
            if viewModel.launchAtLoginAvailable {
                Toggle("Launch at login", isOn: $viewModel.launchAtLogin)
                if viewModel.launchAtLoginNeedsApproval {
                    LabeledContent("Waiting for your approval in System Settings") {
                        Button("Open Login Items…") { viewModel.openLoginItemsSettings() }
                    }
                }
            }
            Section {
                Button("Show Setup Checklist…") { viewModel.showSetup() }
            }
        }
        .formStyle(.grouped)
        .onAppear { viewModel.refreshLaunchAtLogin() }
    }
}

private struct RecordingSettingsForm: View {
    @ObservedObject var viewModel: RecorderViewModel

    var body: some View {
        Form {
            Picker("Quality", selection: $viewModel.videoQuality) {
                Text("Standard (10 Mbps)").tag(RecordingSettings.Quality.standard)
                Text("High (16 Mbps)").tag(RecordingSettings.Quality.high)
                Text("Maximum (30 Mbps)").tag(RecordingSettings.Quality.maximum)
            }
            Picker("Resolution", selection: $viewModel.videoResolution) {
                Text("Up to 1080p").tag(RecordingSettings.Resolution.p1080)
                Text("Up to 1440p").tag(RecordingSettings.Resolution.p1440)
                Text("Native (4K on a Retina display)").tag(RecordingSettings.Resolution.native)
            }
            Text("Changes apply from the next recording. Higher settings make larger files.")
                .font(.footnote)
                .foregroundStyle(.secondary)
        }
        .formStyle(.grouped)
    }
}

private struct StorageSettings: View {
    @ObservedObject var viewModel: RecorderViewModel

    var body: some View {
        Form {
            Section("Recordings Folder") {
                Text(viewModel.recordingsFolder.path)
                    .textSelection(.enabled)
                HStack {
                    Button("Open") { viewModel.openRecordingsFolder() }
                    Button("Change…") { viewModel.changeRecordingsFolder() }
                    Button("Use Default") { viewModel.resetRecordingsFolder() }
                }
            }
            Section("Old Recordings") {
                Toggle("Move old recordings to the Trash", isOn: $viewModel.autoRotationEnabled)
                Picker("Keep the folder under", selection: $viewModel.autoRotationLimitGB) {
                    Text("20 GB").tag(20)
                    Text("50 GB").tag(50)
                    Text("100 GB").tag(100)
                    Text("200 GB").tag(200)
                }
                .disabled(!viewModel.autoRotationEnabled)
                Text("Only recordings this app made are moved, oldest first. Space is freed when the Trash is emptied.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
    }
}
