#if canImport(AudioCore)
import AudioCore
#endif
import SwiftUI
import AppKit
import CoreAudio

@MainActor
final class AudioViewModel: ObservableObject {
    @Published var snapshot: RoutingSnapshot
    @Published var volumePercent: Double = 50
    @Published var errorMessage: String? = nil
    @Published var launchAtLogin: Bool = false

    private let router = AudioRouter.shared
    private var listenerBlocks: [(AudioObjectPropertyAddress, AudioObjectPropertyListenerBlock)] = []
    private var isDraggingVolume = false

    private let launchAgentURL: URL = {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/LaunchAgents/com.local.bh.menubar.plist")
    }()

    private let appExecutablePath: String = {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Applications/BlackHole Switch.app/Contents/MacOS/BlackHoleSwitch")
            .path
    }()

    init() {
        let initial = AudioRouter.shared.snapshot()
        self.snapshot = initial
        self.volumePercent = Double(round((initial.activePhysicalOutput?.volume ?? 0.5) * 100))
        self.launchAtLogin = FileManager.default.fileExists(atPath: launchAgentURL.path)
        registerCoreAudioListeners()
    }

    func refresh() {
        let snap = router.snapshot()
        self.snapshot = snap
        if !isDraggingVolume, let vol = snap.activePhysicalOutput?.volume {
            self.volumePercent = Double(round(vol * 100))
        }
        self.launchAtLogin = FileManager.default.fileExists(atPath: launchAgentURL.path)
    }

    func setBlackHoleEnabled(_ enabled: Bool) {
        errorMessage = nil
        do {
            if enabled {
                try router.enableBlackHole()
            } else {
                try router.disableBlackHole()
            }
            refresh()
        } catch {
            errorMessage = error.localizedDescription
            refresh()
        }
    }

    func selectOutput(_ dev: AudioDeviceInfo) {
        errorMessage = nil
        do {
            try router.selectPhysicalOutput(queryOrUID: dev.uid)
            refresh()
        } catch {
            errorMessage = error.localizedDescription
            refresh()
        }
    }

    func selectInput(_ dev: AudioDeviceInfo) {
        errorMessage = nil
        do {
            try router.selectInput(queryOrUID: dev.uid)
            refresh()
        } catch {
            errorMessage = error.localizedDescription
            refresh()
        }
    }

    func updateVolume(_ newPercent: Double, editing: Bool) {
        isDraggingVolume = editing
        volumePercent = newPercent
        do {
            try router.setPhysicalOutputVolume(Float(newPercent / 100.0))
        } catch {
            errorMessage = error.localizedDescription
        }
        if !editing {
            refresh()
        }
    }

    func setLaunchAtLogin(_ enabled: Bool) {
        let fm = FileManager.default
        let uid = getuid()
        if enabled {
            let dir = launchAgentURL.deletingLastPathComponent()
            try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
            let plist: [String: Any] = [
                "Label": "com.local.bh.menubar",
                "ProgramArguments": [appExecutablePath],
                "ProcessType": "Interactive",
                "RunAtLoad": true,
                "KeepAlive": false
            ]
            let data = try? PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)
            try? data?.write(to: launchAgentURL, options: .atomic)
            let p = Process()
            p.executableURL = URL(fileURLWithPath: "/bin/launchctl")
            p.arguments = ["bootstrap", "gui/\(uid)", launchAgentURL.path]
            try? p.run()
        } else {
            let p = Process()
            p.executableURL = URL(fileURLWithPath: "/bin/launchctl")
            p.arguments = ["bootout", "gui/\(uid)/com.local.bh.menubar"]
            try? p.run()
            p.waitUntilExit()
            try? fm.removeItem(at: launchAgentURL)
        }
        launchAtLogin = fm.fileExists(atPath: launchAgentURL.path)
    }

    private func registerCoreAudioListeners() {
        let selectors: [AudioObjectPropertySelector] = [
            kAudioHardwarePropertyDefaultOutputDevice,
            kAudioHardwarePropertyDefaultSystemOutputDevice,
            kAudioHardwarePropertyDefaultInputDevice,
            kAudioHardwarePropertyDevices
        ]

        for sel in selectors {
            var addr = AudioObjectPropertyAddress(
                mSelector: sel,
                mScope: kAudioObjectPropertyScopeGlobal,
                mElement: kAudioObjectPropertyElementMain
            )
            let block: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
                Task { @MainActor [weak self] in
                    self?.refresh()
                }
            }
            AudioObjectAddPropertyListenerBlock(
                AudioObjectID(kAudioObjectSystemObject),
                &addr,
                DispatchQueue.main,
                block
            )
            listenerBlocks.append((addr, block))
        }
    }
}

struct DeviceRow: View {
    let title: String
    let subtitle: String?
    let icon: String
    let isSelected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                    .foregroundStyle(isSelected ? Color.accentColor : Color.secondary)
                    .font(.system(size: 13))

                Image(systemName: icon)
                    .foregroundStyle(.secondary)
                    .frame(width: 16)
                    .font(.system(size: 12))

                Text(title)
                    .font(.system(size: 13, weight: isSelected ? .medium : .regular))
                    .foregroundStyle(.primary)
                    .lineLimit(1)

                Spacer()

                if let subtitle, !subtitle.isEmpty {
                    Text(subtitle)
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                }
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 5)
            .contentShape(Rectangle())
            .background(
                RoundedRectangle(cornerRadius: 6)
                    .fill(isSelected ? Color.accentColor.opacity(0.12) : Color.clear)
            )
        }
        .buttonStyle(.plain)
    }
}

struct ContentView: View {
    @ObservedObject var vm: AudioViewModel

    private func outputIcon(for dev: AudioDeviceInfo) -> String {
        let lower = dev.name.lowercased()
        if lower.contains("usb") || lower.contains("headphone") || lower.contains("sluch") || lower.contains("airpods") {
            return "headphones"
        }
        if lower.contains("macbook") || lower.contains("speaker") {
            return "laptopcomputer"
        }
        return "hifispeaker"
    }

    private func rateLabel(_ rate: Double) -> String {
        guard rate > 0 else { return "" }
        if Int(rate) % 1000 == 0 {
            return "\(Int(rate) / 1000) kHz"
        }
        return String(format: "%.1f kHz", rate / 1000.0)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            // BlackHole main toggle card
            HStack(spacing: 10) {
                Image(systemName: vm.snapshot.isBlackHoleEnabled ? "waveform.circle.fill" : "waveform.circle")
                    .font(.system(size: 24))
                    .foregroundStyle(vm.snapshot.isBlackHoleEnabled ? Color.green : Color.secondary)

                VStack(alignment: .leading, spacing: 2) {
                    Text("Enable BlackHole")
                        .font(.system(size: 13, weight: .semibold))
                    Text(vm.snapshot.isBlackHoleEnabled
                         ? "Poslech + \(vm.snapshot.blackHole?.name ?? "BlackHole 2ch")"
                         : "Vypnuto (přímý výstup)")
                        .font(.system(size: 11))
                        .foregroundStyle(vm.snapshot.isBlackHoleEnabled ? Color.green : Color.secondary)
                }

                Spacer()

                Toggle("", isOn: Binding(
                    get: { vm.snapshot.isBlackHoleEnabled },
                    set: { vm.setBlackHoleEnabled($0) }
                ))
                .toggleStyle(.switch)
                .labelsHidden()
            }
            .padding(10)
            .background(
                RoundedRectangle(cornerRadius: 10)
                    .fill(Color.primary.opacity(0.06))
            )

            if let err = vm.errorMessage {
                Text(err)
                    .font(.system(size: 11))
                    .foregroundStyle(.red)
                    .fixedSize(horizontal: false, vertical: true)
            }

            if vm.snapshot.isBlackHoleEnabled {
                HStack(spacing: 6) {
                    Image(systemName: "record.circle")
                        .foregroundStyle(.red)
                        .font(.system(size: 11))
                    Text("V Audacity / OBS vyber vstup **\(vm.snapshot.blackHole?.name ?? "BlackHole 2ch")**")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                }
                .padding(.horizontal, 4)
            }

            Divider()

            // Output selector
            VStack(alignment: .leading, spacing: 4) {
                Text("Výstup (Sluchátka / Reproduktory)")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 4)

                ForEach(vm.snapshot.physicalOutputs) { dev in
                    DeviceRow(
                        title: dev.name,
                        subtitle: rateLabel(dev.sampleRate),
                        icon: outputIcon(for: dev),
                        isSelected: dev.uid == vm.snapshot.activePhysicalOutput?.uid,
                        action: { vm.selectOutput(dev) }
                    )
                }
            }

            // Hardware volume slider for active physical output
            if let activeOut = vm.snapshot.activePhysicalOutput, activeOut.volume != nil {
                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text("Hlasitost (\(activeOut.name))")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(.secondary)
                        Spacer()
                        Text("\(Int(vm.volumePercent)) %")
                            .font(.system(size: 11, design: .monospaced))
                            .foregroundStyle(.secondary)
                    }
                    .padding(.horizontal, 4)

                    HStack(spacing: 8) {
                        Image(systemName: vm.volumePercent == 0 ? "speaker.slash.fill" : "speaker.fill")
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                            .onTapGesture {
                                vm.updateVolume(0, editing: false)
                            }

                        Slider(
                            value: Binding(
                                get: { vm.volumePercent },
                                set: { vm.updateVolume($0, editing: true) }
                            ),
                            in: 0...100,
                            onEditingChanged: { editing in
                                vm.updateVolume(vm.volumePercent, editing: editing)
                            }
                        )

                        Image(systemName: "speaker.wave.3.fill")
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                    }
                    .padding(.horizontal, 4)
                }
            }

            Divider()

            // Input selector
            VStack(alignment: .leading, spacing: 4) {
                Text("Vstup (Systémový mikrofon)")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 4)

                ForEach(vm.snapshot.inputs) { dev in
                    DeviceRow(
                        title: dev.name,
                        subtitle: dev.isBlackHole ? "virtuální" : rateLabel(dev.sampleRate),
                        icon: dev.isBlackHole ? "waveform" : "mic",
                        isSelected: dev.uid == vm.snapshot.activeInput?.uid,
                        action: { vm.selectInput(dev) }
                    )
                }
            }

            Divider()

            // Footer
            HStack {
                Toggle("Po přihlášení", isOn: Binding(
                    get: { vm.launchAtLogin },
                    set: { vm.setLaunchAtLogin($0) }
                ))
                .toggleStyle(.checkbox)
                .font(.system(size: 11))

                Spacer()

                Button("Obnovit") {
                    vm.refresh()
                }
                .buttonStyle(.borderless)
                .font(.system(size: 11))

                Button("Ukončit") {
                    NSApplication.shared.terminate(nil)
                }
                .buttonStyle(.borderless)
                .font(.system(size: 11))
            }
            .padding(.horizontal, 4)
        }
        .padding(12)
        .frame(width: 320)
        .onAppear {
            vm.refresh()
        }
    }
}

@main
struct BlackHoleSwitchApp: App {
    @StateObject private var vm = AudioViewModel()

    var body: some Scene {
        MenuBarExtra {
            ContentView(vm: vm)
        } label: {
            HStack(spacing: 3) {
                Image(systemName: vm.snapshot.isBlackHoleEnabled ? "waveform.circle.fill" : "headphones")
                if vm.snapshot.isBlackHoleEnabled {
                    Text("BH")
                        .font(.system(size: 10, weight: .bold, design: .rounded))
                }
            }
        }
        .menuBarExtraStyle(.window)
    }
}
