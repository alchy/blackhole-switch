import Foundation
import CoreAudio
import AudioToolbox

public struct AudioDeviceInfo: Identifiable, Equatable, Sendable {
    public let id: AudioDeviceID
    public let uid: String
    public let name: String
    public let transportType: UInt32
    public let hasInput: Bool
    public let hasOutput: Bool
    public let sampleRate: Double
    public let volume: Float?
    public let isMuted: Bool

    public var isBlackHole: Bool {
        uid.localizedCaseInsensitiveContains("BlackHole") || name.localizedCaseInsensitiveContains("BlackHole")
    }

    public var isStackedAggregate: Bool {
        transportType == kAudioDeviceTransportTypeAggregate &&
        (uid.contains("StackedOutput") || name.localizedCaseInsensitiveContains("Multi-Output") || name.localizedCaseInsensitiveContains("Zařízení s více výstupy"))
    }

    public var isInternalHiddenDevice: Bool {
        let prefixes = [
            "CADefaultDeviceAggregate",
            "AudioTap-",
            "AVVCAggregateDevice",
            "com.apple.accessibility",
            "ParrotAudio",
            "AOP Audio",
            "HUReachableHearingAids"
        ]
        return prefixes.contains(where: { uid.contains($0) || name.contains($0) })
    }
}

public struct RoutingSnapshot: Sendable {
    public let physicalOutputs: [AudioDeviceInfo]
    public let inputs: [AudioDeviceInfo]
    public let blackHole: AudioDeviceInfo?
    public let multiOutput: AudioDeviceInfo?
    public let defaultOutputID: AudioDeviceID
    public let defaultInputID: AudioDeviceID
    public let isBlackHoleEnabled: Bool
    public let activePhysicalOutput: AudioDeviceInfo?
    public let activeInput: AudioDeviceInfo?
}

public enum AudioRouterError: LocalizedError {
    case blackHoleNotFound
    case outputDeviceNotFound(String)
    case inputDeviceNotFound(String)
    case noPhysicalOutputAvailable
    case coreAudioError(String, OSStatus)

    public var errorDescription: String? {
        switch self {
        case .blackHoleNotFound:
            return "BlackHole nebyl nalezen. Nainstaluj ho např. přes: brew install blackhole-2ch"
        case .outputDeviceNotFound(let query):
            return "Výstupní zařízení '\(query)' nebylo nalezeno."
        case .inputDeviceNotFound(let query):
            return "Vstupní zařízení '\(query)' nebylo nalezeno."
        case .noPhysicalOutputAvailable:
            return "Nebylo nalezeno žádné fyzické výstupní zařízení (sluchátka ani reproduktory)."
        case .coreAudioError(let op, let status):
            return "Chyba CoreAudio při '\(op)' (OSStatus \(status))."
        }
    }
}

private struct PersistedState: Codable {
    var lastPhysicalOutputUID: String?
}

public final class AudioRouter: @unchecked Sendable {
    public static let shared = AudioRouter()

    private let stateURL: URL = {
        let home = FileManager.default.homeDirectoryForCurrentUser
        let dir = home.appendingPathComponent(".config/bh", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("state.json")
    }()

    public init() {}

    // MARK: - Persistence

    private func loadState() -> PersistedState {
        guard let data = try? Data(contentsOf: stateURL),
              let state = try? JSONDecoder().decode(PersistedState.self, from: data) else {
            return PersistedState()
        }
        return state
    }

    private func saveLastPhysicalOutput(uid: String) {
        var state = loadState()
        state.lastPhysicalOutputUID = uid
        if let data = try? JSONEncoder().encode(state) {
            try? data.write(to: stateURL, options: .atomic)
        }
    }

    // MARK: - CoreAudio Helpers

    private func getCFStringProperty(_ objectID: AudioObjectID, selector: AudioObjectPropertySelector) -> String? {
        var addr = AudioObjectPropertyAddress(
            mSelector: selector,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        guard AudioObjectHasProperty(objectID, &addr) else { return nil }
        var ref: Unmanaged<CFString>?
        var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        let status = AudioObjectGetPropertyData(objectID, &addr, 0, nil, &size, &ref)
        guard status == noErr, let cfStr = ref?.takeUnretainedValue() else { return nil }
        return cfStr as String
    }

    private func hasStreams(_ deviceID: AudioDeviceID, scope: AudioObjectPropertyScope) -> Bool {
        var addr = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyStreams,
            mScope: scope,
            mElement: kAudioObjectPropertyElementMain
        )
        var size: UInt32 = 0
        let status = AudioObjectGetPropertyDataSize(deviceID, &addr, 0, nil, &size)
        return status == noErr && (Int(size) / MemoryLayout<AudioStreamID>.size) > 0
    }

    private func getTransportType(_ deviceID: AudioDeviceID) -> UInt32 {
        var addr = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyTransportType,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var transport: UInt32 = 0
        var size = UInt32(MemoryLayout<UInt32>.size)
        AudioObjectGetPropertyData(deviceID, &addr, 0, nil, &size, &transport)
        return transport
    }

    private func getSampleRate(_ deviceID: AudioDeviceID) -> Double {
        var addr = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyNominalSampleRate,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var rate: Float64 = 0
        var size = UInt32(MemoryLayout<Float64>.size)
        AudioObjectGetPropertyData(deviceID, &addr, 0, nil, &size, &rate)
        return rate
    }

    private func setSampleRate(_ deviceID: AudioDeviceID, rate: Double) {
        guard rate > 0 else { return }
        var addr = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyNominalSampleRate,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var isSettable: DarwinBoolean = false
        guard AudioObjectIsPropertySettable(deviceID, &addr, &isSettable) == noErr, isSettable.boolValue else { return }
        var target = Float64(rate)
        AudioObjectSetPropertyData(deviceID, &addr, 0, nil, UInt32(MemoryLayout<Float64>.size), &target)
    }

    public func getVolume(_ deviceID: AudioDeviceID) -> Float? {
        var vmsAddr = AudioObjectPropertyAddress(
            mSelector: kAudioHardwareServiceDeviceProperty_VirtualMainVolume,
            mScope: kAudioDevicePropertyScopeOutput,
            mElement: kAudioObjectPropertyElementMain
        )
        if AudioObjectHasProperty(deviceID, &vmsAddr) {
            var vol: Float32 = 0
            var size = UInt32(MemoryLayout<Float32>.size)
            if AudioObjectGetPropertyData(deviceID, &vmsAddr, 0, nil, &size, &vol) == noErr {
                return vol
            }
        }
        var ch0Addr = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyVolumeScalar,
            mScope: kAudioDevicePropertyScopeOutput,
            mElement: kAudioObjectPropertyElementMain
        )
        if AudioObjectHasProperty(deviceID, &ch0Addr) {
            var vol: Float32 = 0
            var size = UInt32(MemoryLayout<Float32>.size)
            if AudioObjectGetPropertyData(deviceID, &ch0Addr, 0, nil, &size, &vol) == noErr {
                return vol
            }
        }
        return nil
    }

    public func getMuted(_ deviceID: AudioDeviceID) -> Bool {
        var addr = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyMute,
            mScope: kAudioDevicePropertyScopeOutput,
            mElement: kAudioObjectPropertyElementMain
        )
        guard AudioObjectHasProperty(deviceID, &addr) else { return false }
        var muted: UInt32 = 0
        var size = UInt32(MemoryLayout<UInt32>.size)
        if AudioObjectGetPropertyData(deviceID, &addr, 0, nil, &size, &muted) == noErr {
            return muted != 0
        }
        return false
    }

    private func getDefaultDevice(selector: AudioObjectPropertySelector) -> AudioDeviceID {
        var addr = AudioObjectPropertyAddress(
            mSelector: selector,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var devID: AudioDeviceID = 0
        var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &addr, 0, nil, &size, &devID)
        return devID
    }

    private func setDefaultOutput(_ deviceID: AudioDeviceID) throws {
        var target = deviceID
        let size = UInt32(MemoryLayout<AudioDeviceID>.size)

        var outAddr = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDefaultOutputDevice,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        let s1 = AudioObjectSetPropertyData(AudioObjectID(kAudioObjectSystemObject), &outAddr, 0, nil, size, &target)
        guard s1 == noErr else { throw AudioRouterError.coreAudioError("setDefaultOutputDevice", s1) }

        var sysAddr = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDefaultSystemOutputDevice,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        let s2 = AudioObjectSetPropertyData(AudioObjectID(kAudioObjectSystemObject), &sysAddr, 0, nil, size, &target)
        guard s2 == noErr else { throw AudioRouterError.coreAudioError("setDefaultSystemOutputDevice", s2) }
    }

    private func setDefaultInput(_ deviceID: AudioDeviceID) throws {
        var target = deviceID
        let size = UInt32(MemoryLayout<AudioDeviceID>.size)
        var inAddr = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDefaultInputDevice,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        let s = AudioObjectSetPropertyData(AudioObjectID(kAudioObjectSystemObject), &inAddr, 0, nil, size, &target)
        guard s == noErr else { throw AudioRouterError.coreAudioError("setDefaultInputDevice", s) }
    }

    private func getAggregateComposition(_ deviceID: AudioDeviceID) -> [String: Any]? {
        var addr = AudioObjectPropertyAddress(
            mSelector: kAudioAggregateDevicePropertyComposition,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        guard AudioObjectHasProperty(deviceID, &addr) else { return nil }
        var dictRef: Unmanaged<CFDictionary>?
        var size = UInt32(MemoryLayout<Unmanaged<CFDictionary>?>.size)
        guard AudioObjectGetPropertyData(deviceID, &addr, 0, nil, &size, &dictRef) == noErr,
              let dict = dictRef?.takeUnretainedValue() as? [String: Any] else {
            return nil
        }
        return dict
    }

    private func isStackedAggregateDevice(_ deviceID: AudioDeviceID, info: AudioDeviceInfo) -> Bool {
        if let comp = getAggregateComposition(deviceID),
           let stacked = comp[kAudioAggregateDeviceIsStackedKey] as? Int {
            return stacked != 0
        }
        return info.isStackedAggregate
    }

    private func ensureBlackHoleUnityGain(_ bhID: AudioDeviceID) {
        for scope in [kAudioDevicePropertyScopeOutput, kAudioDevicePropertyScopeInput] {
            var volAddr = AudioObjectPropertyAddress(
                mSelector: kAudioDevicePropertyVolumeScalar,
                mScope: scope,
                mElement: kAudioObjectPropertyElementMain
            )
            if AudioObjectHasProperty(bhID, &volAddr) {
                var full: Float32 = 1.0
                AudioObjectSetPropertyData(bhID, &volAddr, 0, nil, UInt32(MemoryLayout<Float32>.size), &full)
            }
            var muteAddr = AudioObjectPropertyAddress(
                mSelector: kAudioDevicePropertyMute,
                mScope: scope,
                mElement: kAudioObjectPropertyElementMain
            )
            if AudioObjectHasProperty(bhID, &muteAddr) {
                var unmuted: UInt32 = 0
                AudioObjectSetPropertyData(bhID, &muteAddr, 0, nil, UInt32(MemoryLayout<UInt32>.size), &unmuted)
            }
        }
    }

    // MARK: - Snapshot

    public func allDevices() -> [AudioDeviceInfo] {
        var addr = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDevices,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var dataSize: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(AudioObjectID(kAudioObjectSystemObject), &addr, 0, nil, &dataSize) == noErr else {
            return []
        }
        let count = Int(dataSize) / MemoryLayout<AudioDeviceID>.size
        var ids = [AudioDeviceID](repeating: 0, count: count)
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &addr, 0, nil, &dataSize, &ids) == noErr else {
            return []
        }

        return ids.compactMap { id in
            guard let name = getCFStringProperty(id, selector: kAudioObjectPropertyName),
                  let uid = getCFStringProperty(id, selector: kAudioDevicePropertyDeviceUID) else {
                return nil
            }
            let hasIn = hasStreams(id, scope: kAudioDevicePropertyScopeInput)
            let hasOut = hasStreams(id, scope: kAudioDevicePropertyScopeOutput)
            return AudioDeviceInfo(
                id: id,
                uid: uid,
                name: name,
                transportType: getTransportType(id),
                hasInput: hasIn,
                hasOutput: hasOut,
                sampleRate: getSampleRate(id),
                volume: hasOut ? getVolume(id) : nil,
                isMuted: hasOut ? getMuted(id) : false
            )
        }
    }

    public func snapshot() -> RoutingSnapshot {
        let devices = allDevices()
        let defOutID = getDefaultDevice(selector: kAudioHardwarePropertyDefaultOutputDevice)
        let defInID = getDefaultDevice(selector: kAudioHardwarePropertyDefaultInputDevice)

        let blackHole = devices.first(where: { $0.isBlackHole && $0.hasOutput })
        let multiCandidates = devices.filter { isStackedAggregateDevice($0.id, info: $0) }
        // Prefer the currently selected Multi-Output device or ~:AMS2_StackedOutput:1
        let multiOutput = multiCandidates.first(where: { $0.id == defOutID })
            ?? multiCandidates.first(where: { $0.uid == "~:AMS2_StackedOutput:1" })
            ?? multiCandidates.first

        let physicalOutputs = devices.filter { dev in
            dev.hasOutput &&
            !dev.isBlackHole &&
            !dev.isInternalHiddenDevice &&
            !isStackedAggregateDevice(dev.id, info: dev) &&
            dev.transportType != kAudioDeviceTransportTypeAggregate
        }

        let inputs = devices.filter { dev in
            dev.hasInput &&
            !dev.isInternalHiddenDevice &&
            !isStackedAggregateDevice(dev.id, info: dev)
        }

        // Determine if BlackHole routing is currently active
        var bhEnabled = false
        var multiPhysicalUID: String? = nil

        if let bh = blackHole, defOutID == bh.id {
            bhEnabled = true
        } else if let multi = multiOutput, defOutID == multi.id {
            if let comp = getAggregateComposition(multi.id),
               let subs = comp[kAudioAggregateDeviceSubDeviceListKey] as? [[String: Any]] {
                let subUIDs = subs.compactMap { $0[kAudioSubDeviceUIDKey] as? String }
                if let bh = blackHole, subUIDs.contains(bh.uid) {
                    bhEnabled = true
                }
                multiPhysicalUID = subUIDs.first(where: { uid in
                    physicalOutputs.contains(where: { $0.uid == uid })
                })
            }
        } else if let multi = multiOutput,
                  let comp = getAggregateComposition(multi.id),
                  let subs = comp[kAudioAggregateDeviceSubDeviceListKey] as? [[String: Any]] {
            let subUIDs = subs.compactMap { $0[kAudioSubDeviceUIDKey] as? String }
            multiPhysicalUID = subUIDs.first(where: { uid in
                physicalOutputs.contains(where: { $0.uid == uid })
            })
        }

        // Determine active physical output (headphones / speakers)
        let savedUID = loadState().lastPhysicalOutputUID
        let activePhysical: AudioDeviceInfo? = {
            if let direct = physicalOutputs.first(where: { $0.id == defOutID }) {
                return direct
            }
            if let uid = multiPhysicalUID, let dev = physicalOutputs.first(where: { $0.uid == uid }) {
                return dev
            }
            if let uid = savedUID, let dev = physicalOutputs.first(where: { $0.uid == uid }) {
                return dev
            }
            return physicalOutputs.first
        }()

        let activeInput = inputs.first(where: { $0.id == defInID })

        return RoutingSnapshot(
            physicalOutputs: physicalOutputs,
            inputs: inputs,
            blackHole: blackHole,
            multiOutput: multiOutput,
            defaultOutputID: defOutID,
            defaultInputID: defInID,
            isBlackHoleEnabled: bhEnabled,
            activePhysicalOutput: activePhysical,
            activeInput: activeInput
        )
    }

    // MARK: - Actions

    private func findOrCreateMultiOutput(existing: AudioDeviceInfo?, masterUID: String, bhUID: String) throws -> AudioDeviceID {
        let subList: [[String: Any]] = [
            [
                kAudioSubDeviceUIDKey: masterUID,
                kAudioSubDeviceDriftCompensationKey: 0
            ],
            [
                kAudioSubDeviceUIDKey: bhUID,
                kAudioSubDeviceDriftCompensationKey: 1
            ]
        ]

        if let multi = existing {
            var compAddr = AudioObjectPropertyAddress(
                mSelector: kAudioAggregateDevicePropertyComposition,
                mScope: kAudioObjectPropertyScopeGlobal,
                mElement: kAudioObjectPropertyElementMain
            )
            let newComp: [String: Any] = [
                kAudioAggregateDeviceUIDKey: multi.uid,
                kAudioAggregateDeviceNameKey: multi.name,
                kAudioAggregateDeviceIsStackedKey: 1,
                kAudioAggregateDeviceMainSubDeviceKey: masterUID,
                kAudioAggregateDeviceSubDeviceListKey: subList
            ]
            var cfDict: CFDictionary = newComp as CFDictionary
            let status = withUnsafePointer(to: &cfDict) { ptr in
                AudioObjectSetPropertyData(multi.id, &compAddr, 0, nil, UInt32(MemoryLayout<CFDictionary>.size), ptr)
            }
            guard status == noErr else {
                throw AudioRouterError.coreAudioError("updateMultiOutputComposition", status)
            }
            return multi.id
        } else {
            let desc: [String: Any] = [
                kAudioAggregateDeviceUIDKey: "com.local.bh.MultiOutputDevice",
                kAudioAggregateDeviceNameKey: "Multi-Output Device",
                kAudioAggregateDeviceIsStackedKey: 1,
                kAudioAggregateDeviceMainSubDeviceKey: masterUID,
                kAudioAggregateDeviceSubDeviceListKey: subList
            ]
            var newID: AudioDeviceID = 0
            let status = AudioHardwareCreateAggregateDevice(desc as CFDictionary, &newID)
            guard status == noErr, newID != 0 else {
                throw AudioRouterError.coreAudioError("createMultiOutputDevice", status)
            }
            return newID
        }
    }

    public func resolvePhysicalOutput(query: String?, in snap: RoutingSnapshot) throws -> AudioDeviceInfo {
        if let q = query, !q.isEmpty {
            if let exactUID = snap.physicalOutputs.first(where: { $0.uid == q }) {
                return exactUID
            }
            if let exactName = snap.physicalOutputs.first(where: { $0.name.caseInsensitiveCompare(q) == .orderedSame }) {
                return exactName
            }
            if let partial = snap.physicalOutputs.first(where: { $0.name.localizedCaseInsensitiveContains(q) }) {
                return partial
            }
            throw AudioRouterError.outputDeviceNotFound(q)
        }
        if let active = snap.activePhysicalOutput {
            return active
        }
        throw AudioRouterError.noPhysicalOutputAvailable
    }

    public func resolveInput(query: String, in snap: RoutingSnapshot) throws -> AudioDeviceInfo {
        if let exactUID = snap.inputs.first(where: { $0.uid == query }) {
            return exactUID
        }
        if let exactName = snap.inputs.first(where: { $0.name.caseInsensitiveCompare(query) == .orderedSame }) {
            return exactName
        }
        if let partial = snap.inputs.first(where: { $0.name.localizedCaseInsensitiveContains(query) }) {
            return partial
        }
        throw AudioRouterError.inputDeviceNotFound(query)
    }

    public func enableBlackHole(outputQuery: String? = nil) throws {
        let snap = snapshot()
        guard let bh = snap.blackHole else {
            throw AudioRouterError.blackHoleNotFound
        }
        let targetPhysical = try resolvePhysicalOutput(query: outputQuery, in: snap)
        saveLastPhysicalOutput(uid: targetPhysical.uid)

        // Ensure BlackHole has unity gain (0 dB / 100%) and matches sample rate
        ensureBlackHoleUnityGain(bh.id)
        if targetPhysical.sampleRate > 0 && bh.sampleRate != targetPhysical.sampleRate {
            setSampleRate(bh.id, rate: targetPhysical.sampleRate)
        }

        let multiID = try findOrCreateMultiOutput(existing: snap.multiOutput, masterUID: targetPhysical.uid, bhUID: bh.uid)
        Thread.sleep(forTimeInterval: 0.15)
        try setDefaultOutput(multiID)
    }

    public func disableBlackHole(outputQuery: String? = nil) throws {
        let snap = snapshot()
        let targetPhysical = try resolvePhysicalOutput(query: outputQuery, in: snap)
        saveLastPhysicalOutput(uid: targetPhysical.uid)
        try setDefaultOutput(targetPhysical.id)
    }

    public func toggleBlackHole() throws -> Bool {
        let snap = snapshot()
        if snap.isBlackHoleEnabled {
            try disableBlackHole()
            return false
        } else {
            try enableBlackHole()
            return true
        }
    }

    public func selectPhysicalOutput(queryOrUID: String) throws {
        let snap = snapshot()
        let target = try resolvePhysicalOutput(query: queryOrUID, in: snap)
        saveLastPhysicalOutput(uid: target.uid)
        if snap.isBlackHoleEnabled {
            try enableBlackHole(outputQuery: target.uid)
        } else {
            try setDefaultOutput(target.id)
        }
    }

    public func selectInput(queryOrUID: String) throws {
        let snap = snapshot()
        let target = try resolveInput(query: queryOrUID, in: snap)
        try setDefaultInput(target.id)
    }

    public func setPhysicalOutputVolume(_ scalar: Float, outputQuery: String? = nil) throws {
        let snap = snapshot()
        let target = try resolvePhysicalOutput(query: outputQuery, in: snap)
        let clamped = max(0.0, min(1.0, scalar))

        var vmsAddr = AudioObjectPropertyAddress(
            mSelector: kAudioHardwareServiceDeviceProperty_VirtualMainVolume,
            mScope: kAudioDevicePropertyScopeOutput,
            mElement: kAudioObjectPropertyElementMain
        )
        var val = Float32(clamped)
        if AudioObjectHasProperty(target.id, &vmsAddr) {
            let status = AudioObjectSetPropertyData(target.id, &vmsAddr, 0, nil, UInt32(MemoryLayout<Float32>.size), &val)
            if status != noErr {
                throw AudioRouterError.coreAudioError("setVirtualMainVolume", status)
            }
        } else {
            var ch0Addr = AudioObjectPropertyAddress(
                mSelector: kAudioDevicePropertyVolumeScalar,
                mScope: kAudioDevicePropertyScopeOutput,
                mElement: kAudioObjectPropertyElementMain
            )
            let status = AudioObjectSetPropertyData(target.id, &ch0Addr, 0, nil, UInt32(MemoryLayout<Float32>.size), &val)
            if status != noErr {
                throw AudioRouterError.coreAudioError("setVolumeScalar", status)
            }
        }

        // Unmute if setting volume > 0, mute if 0
        var muteAddr = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyMute,
            mScope: kAudioDevicePropertyScopeOutput,
            mElement: kAudioObjectPropertyElementMain
        )
        if AudioObjectHasProperty(target.id, &muteAddr) {
            var muteVal: UInt32 = clamped == 0 ? 1 : 0
            AudioObjectSetPropertyData(target.id, &muteAddr, 0, nil, UInt32(MemoryLayout<UInt32>.size), &muteVal)
        }
    }
}
