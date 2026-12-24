import AudioToolbox
import CoreAudio
import Foundation

/// The connected output devices, read from Core Audio.
enum SpeakerMonitor {
    struct Device {
        let output: ProcessTap.Output
        let speaker: Speaker
        /// What macOS and browsers call it.
        let fullName: String
        let isAggregate: Bool
    }

    /// Every device macOS itself would offer as an output, without this app's own aggregates.
    static func devices() -> [Device] {
        let ids = (try? AudioObjectID.system.readArray(kAudioHardwarePropertyDevices, of: AudioObjectID.self)) ?? []
        return ids.compactMap(device)
    }

    static func defaultSpeaker() -> Speaker.ID? {
        try? AudioObjectID.readDefaultOutputDevice().readDeviceUID()
    }

    private static func device(_ id: AudioObjectID) -> Device? {
        var canBeDefault: UInt32 = 0
        try? id.read(kAudioDevicePropertyDeviceCanBeDefaultDevice, scope: kAudioDevicePropertyScopeOutput,
                     into: &canBeDefault)
        guard canBeDefault != 0, id.channelCount(scope: kAudioDevicePropertyScopeOutput) > 0,
              let uid = try? id.readDeviceUID(),
              let name = try? id.readString(kAudioObjectPropertyName),
              !name.hasPrefix(ProcessTap.aggregateNamePrefix)
        else { return nil }
        var transport: UInt32 = 0
        try? id.read(kAudioDevicePropertyTransportType, into: &transport)
        var dataSource: UInt32 = 0
        try? id.read(kAudioDevicePropertyDataSource, scope: kAudioDevicePropertyScopeOutput, into: &dataSource)
        let streamCounts = id.streamChannelCounts(scope: kAudioDevicePropertyScopeOutput)
        let stereoStream = TapMix.StereoStream.resolve(
            streamChannelCounts: streamCounts,
            preferredChannels: id.preferredStereoChannels(scope: kAudioDevicePropertyScopeOutput)
        )
        let speaker = Speaker(
            id: uid,
            name: displayName(name, isBuiltIn: transport == kAudioDeviceTransportTypeBuiltIn),
            symbol: symbol(name: name, transport: transport, dataSource: dataSource),
            hasVolume: id.isSettable(virtualMainVolume, scope: kAudioDevicePropertyScopeOutput),
            detail: detail(transport: transport)
        )
        return Device(output: .init(uid: uid, id: id, stereoStream: stereoStream),
                      speaker: speaker, fullName: name,
                      isAggregate: transport == kAudioDeviceTransportTypeAggregate)
    }

    /// "Mac mini Speakers" is the Mac mini and "External Headphones" are the headphones.
    static func displayName(_ name: String, isBuiltIn: Bool) -> String {
        guard isBuiltIn else { return name }
        if name.hasPrefix("External ") { return String(name.dropFirst("External ".count)) }
        if name.hasSuffix(" Speakers") { return String(name.dropLast(" Speakers".count)) }
        return name
    }

    static func detail(transport: UInt32) -> String? {
        switch transport {
        case kAudioDeviceTransportTypeBuiltIn: "Built-in"
        case kAudioDeviceTransportTypeUSB: "USB"
        case kAudioDeviceTransportTypeBluetooth, kAudioDeviceTransportTypeBluetoothLE: "Bluetooth"
        case kAudioDeviceTransportTypeHDMI: "HDMI"
        case kAudioDeviceTransportTypeDisplayPort: "DisplayPort"
        case kAudioDeviceTransportTypeThunderbolt: "Thunderbolt"
        case kAudioDeviceTransportTypeAirPlay: "AirPlay"
        case kAudioDeviceTransportTypeFireWire: "FireWire"
        case kAudioDeviceTransportTypePCI: "PCI"
        case kAudioDeviceTransportTypeAVB: "AVB"
        case kAudioDeviceTransportTypeVirtual: "Virtual"
        case kAudioDeviceTransportTypeAggregate: "Aggregate"
        default: nil
        }
    }

    static func symbol(name: String, transport: UInt32, dataSource: UInt32) -> String {
        guard transport == kAudioDeviceTransportTypeBluetooth || transport == kAudioDeviceTransportTypeBluetoothLE
        else { return DeviceSymbol.wired(transport: transport, dataSource: dataSource, direction: .output) }
        let headphones = ["airpods", "headphone", "buds", "beats", "wh-", "wf-", "quietcomfort"]
        if headphones.contains(where: name.lowercased().contains) {
            return DeviceSymbol.bluetooth(name: name, minorClass: 0)
        }
        return "hifispeaker"
    }

    // MARK: - A speaker's own volume

    /// 'vmvc', the slider in Control Center.
    static let virtualMainVolume = AudioObjectPropertySelector(kAudioHardwareServiceDeviceProperty_VirtualMainVolume)

    static func volume(of id: AudioObjectID) -> HardwareVolume? {
        var volume: Float32 = 0
        guard (try? id.read(virtualMainVolume, scope: kAudioDevicePropertyScopeOutput, into: &volume)) != nil
        else { return nil }
        return HardwareVolume(level: volume, isMuted: isMuted(id))
    }

    private static func isMuted(_ id: AudioObjectID) -> Bool {
        var muted: UInt32 = 0
        try? id.read(kAudioDevicePropertyMute, scope: kAudioDevicePropertyScopeOutput, into: &muted)
        return muted != 0
    }

    static func setVolume(_ volume: Float, of id: AudioObjectID) {
        try? id.write(virtualMainVolume, scope: kAudioDevicePropertyScopeOutput, value: Float32(volume))
        if isMuted(id) {
            try? id.write(kAudioDevicePropertyMute, scope: kAudioDevicePropertyScopeOutput, value: UInt32(0))
        }
    }
}
