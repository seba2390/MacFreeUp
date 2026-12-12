import SwiftUI

struct SettingsView: View {
    @Environment(AppModel.self) private var model
    @AppStorage(Updater.autoCheckKey) private var checkForUpdates = true

    var body: some View {
        @Bindable var settings = model.settings
        Form {
            Section {
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text("Folder depth")
                        Spacer()
                        Text(settings.depthDescription)
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                    }
                    Slider(value: depthBinding, in: 1...Double(AppSettings.maxDepth + 1), step: 1) {
                        EmptyView()
                    } minimumValueLabel: {
                        Text("1").font(.caption)
                    } maximumValueLabel: {
                        Text("∞").font(.caption)
                    }
                    Text(depthExplanation)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Toggle(isOn: $settings.measureBeyondLimit) {
                    Text("Measure folders below the depth limit")
                    Text(settings.measureBeyondLimit
                         ? "Sizes are complete. Deeper files are counted, not listed, which is still much faster than listing them."
                         : "Fastest: deeper folders are skipped entirely and show no size.")
                }
                Picker("Speed", selection: $settings.fastScan) {
                    Text("Fast: all \(ProcessInfo.processInfo.activeProcessorCount) cores").tag(true)
                    Text("Gentle: 3 threads, low priority").tag(false)
                }
                Picker("Large files", selection: $settings.bigFileMB) {
                    ForEach([25, 50, 100, 250, 500, 1000], id: \.self) { mb in
                        Text(mb >= 1000 ? "\(mb / 1000) GB or more" : "\(mb) MB or more").tag(mb)
                    }
                }
            } header: {
                Text("Scanning")
            } footer: {
                Text("Changes apply to the next scan.").font(.caption).foregroundStyle(.secondary)
            }

            Section("Privacy") {
                LabeledContent("Full Disk Access") {
                    HStack {
                        if model.hasFullDiskAccess {
                            Label("Granted", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
                        } else {
                            Label("Not granted", systemImage: "xmark.circle").foregroundStyle(.secondary)
                            Button("Open System Settings…") { model.openFullDiskAccess() }
                        }
                    }
                }
                Toggle(isOn: $settings.skipProtected) {
                    Text("Skip folders macOS asks permission for")
                    Text("Desktop, Documents, Downloads, iCloud Drive and other apps' data. With Full Disk Access everything is scanned and nothing is asked.")
                }
                .disabled(model.hasFullDiskAccess)
                .onChange(of: settings.skipProtected) { model.settingsChanged() }
            }

            Section("Cleaning") {
                Picker("Old AI sessions", selection: $settings.sessionAgeDays) {
                    ForEach([7, 14, 30, 60, 90, 180], id: \.self) { d in
                        Text("Older than \(d) days").tag(d)
                    }
                }
                .onChange(of: settings.sessionAgeDays) { model.settingsChanged() }
            }

            Section("Updates") {
                Toggle(isOn: $checkForUpdates) {
                    Text("Check for updates automatically")
                    Text("Asks GitHub for the latest release at launch and twice a day. Nothing about you or your Mac is sent.")
                }
                LabeledContent("Version", value: Updater.currentVersion)
            }
        }
        .formStyle(.grouped)
        .frame(width: 520)
        .fixedSize(horizontal: false, vertical: true)
    }

    /// The slider's last stop means "no limit".
    private var depthBinding: Binding<Double> {
        Binding {
            let d = model.settings.depthLimit
            return d == AppSettings.unlimitedDepth ? Double(AppSettings.maxDepth + 1) : Double(d)
        } set: { v in
            let d = Int(v.rounded())
            model.settings.depthLimit = d > AppSettings.maxDepth ? AppSettings.unlimitedDepth : d
        }
    }

    private var depthExplanation: String {
        let d = model.settings.depthLimit
        if d == AppSettings.unlimitedDepth {
            return "Every folder is listed, however deep. Folders with millions of tiny files make this slow."
        }
        let example = Array(["~", "Projects", "app", "src", "lib", "x", "y", "z"].prefix(d + 1)).joined(separator: "/")
        return "Folders up to \(d) level\(d == 1 ? "" : "s") below the scanned folder (like \(example)) are listed one by one; anything deeper is only added up."
    }
}
