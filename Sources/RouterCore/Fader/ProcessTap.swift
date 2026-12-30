import AudioToolbox
import CoreAudio
import Foundation
import os

/// Moves one app's sound, or changes how loud a whole speaker is: a process tap silences the native
/// output, a private aggregate device wraps the chosen speaker, and an IO proc plays the tapped sound
/// there with gain.
///
/// Adapted from Fader (MIT, see LICENSE in this folder). Changed here: one output instead of
/// several, and the tap's own input stream is selected explicitly. A speaker that also has inputs
/// (a USB headset, BlackHole) puts those first in the aggregate's input list, so reading stream 0
/// would play the microphone or loop the speaker back into itself.
///
/// Threading: setup and teardown run on the main actor; `volume` is read lock-free by the real-time
/// IO thread. Aligned Float32 loads and stores are atomic on Apple silicon.
final class ProcessTap: @unchecked Sendable {
    static let logger = Logger(subsystem: "com.exgota.router", category: "ProcessTap")
    /// Every aggregate this app creates starts with this, which keeps it out of the speaker list.
    static let aggregateNamePrefix = "Router"

    /// A device that dies and comes back keeps its UID but gets a new object ID, and an aggregate
    /// stays bound to the dead one, so both are compared.
    struct Output: Equatable {
        let uid: String
        let id: AudioObjectID
        let stereoStream: TapMix.StereoStream

        init(uid: String, id: AudioObjectID, stereoStream: TapMix.StereoStream = .init(index: 0, channels: 2, left: 0, right: 1)) {
            self.uid = uid
            self.id = id
            self.stereoStream = stereoStream
        }
    }

    /// A specific output stream to tap without Core Audio's stereo mixdown. Used for a browser
    /// with a pulled-out tab and for >2-channel interfaces, whose stereo mixdown attenuates L/R
    /// across silent extra channels.
    struct Source: Equatable {
        let deviceUID: String
        let stream: Int
        let left: Int
        let right: Int
        /// True when the stream tap is used only to avoid stereo mixdown attenuation on a >2ch device.
        let fallsBackToMixdown: Bool
    }

    /// Whose sound it takes.
    enum Processes: Equatable {
        case only([AudioObjectID])
        /// Everything on one speaker except these.
        case allBut([AudioObjectID], on: Speaker.ID)
    }

    private nonisolated(unsafe) var _volume: Float
    /// Gain ramped towards `_volume` per frame to avoid clicks. Real-time thread only.
    private nonisolated(unsafe) var _currentGain: Float
    private nonisolated(unsafe) var _rampCoefficient: Float = 0
    /// Set before the IO starts, then real-time thread only.
    private nonisolated(unsafe) var _limiter: PeakLimiter?
    /// Written by the real-time thread only, and read once per `TapHealth.interval`.
    private nonisolated(unsafe) var _zeros = ZeroCounter()
    private let countsZeros = TapHealth.isNeeded
    /// Set by the real-time thread, and cleared only while the IO is stopped.
    private nonisolated(unsafe) var _hasRendered = false

    var tapID = AudioObjectID.unknown
    var aggregateID = AudioObjectID.unknown
    var procID: AudioDeviceIOProcID?
    var tapDescription: CATapDescription?
    var idleTask: Task<Void, Never>?
    var healthTask: Task<Void, Never>?
    var isProcessPlaying = true
    private let ioQueue = DispatchQueue(label: "com.exgota.router.io", qos: .userInteractive)

    let processes: Processes
    let output: Output
    /// The speaker stream to take the sound from, or nil for a stereo mixdown across all outputs.
    let source: Source?
    private let _inputLeft: Int
    private let _inputRight: Int
    private let _outputStreamIndex: Int
    private let _outputLeft: Int
    private let _outputRight: Int
    @MainActor var isSuspended = false
    /// Suspended, but Core Audio starts the IO by itself as soon as the app plays.
    @MainActor var isArmed = false
    @MainActor var isHeld = false
    /// It lost its app's sound, all or part of it. It keeps running until replaced.
    @MainActor private(set) var isSilent = false
    /// Handed on to the replacement, so an app that really is silent gets a new tap less and less often.
    @MainActor var health = TapHealth()
    @MainActor var onOutputResumed: (@MainActor @Sendable () -> Void)?
    /// The IO could not restart and the tap holds its app silent, or `isSilent`. Replace it.
    @MainActor var onBroken: (@MainActor @Sendable () -> Void)?

    var volume: Float {
        get { _volume }
        set { _volume = max(0, min(RoutingBoard.loudest, newValue)) }
    }

    init(processes: Processes, source: Source?, output: Output, volume: Float) {
        self.source = source
        self.processes = processes
        self.output = output
        _inputLeft = source?.left ?? 0
        _inputRight = source?.right ?? 1
        _outputStreamIndex = output.stereoStream.index
        _outputLeft = output.stereoStream.left
        _outputRight = output.stereoStream.right
        _volume = volume
        _currentGain = VolumeTaper.gain(position: volume)
    }

    var hasRendered: Bool { _hasRendered }

    /// Call only while the IO is stopped.
    func clearHasRendered() { _hasRendered = false }

    /// Crossfades with the tap being replaced: that one ramps to zero while this one ramps up over
    /// the same 30 ms curve. Call before activate().
    func rampInFromSilence() {
        _currentGain = 0
    }

    @MainActor
    func activate() throws {
        guard !aggregateID.isValid else { return }

        let (tap, description) = try createTap()
        (tapID, tapDescription) = (tap, description)

        let speakers = output.id.memberSpeakerUIDs ?? [output.uid]
        guard let clock = speakers.first else {
            throw HALError.operation(kAudioHardwareBadDeviceError, "find a speaker in \(output.uid)")
        }
        let aggregateDescription: [String: Any] = [
            kAudioAggregateDeviceNameKey: "\(Self.aggregateNamePrefix) aggregate #\(tap)",
            kAudioAggregateDeviceUIDKey: UUID().uuidString,
            kAudioAggregateDeviceMainSubDeviceKey: clock,
            kAudioAggregateDeviceClockDeviceKey: clock,
            kAudioAggregateDeviceIsPrivateKey: true,
            kAudioAggregateDeviceTapAutoStartKey: true,
            // Stacked means every member plays the same sound, like a Multi-Output Device.
            kAudioAggregateDeviceIsStackedKey: speakers.count > 1,
            kAudioAggregateDeviceSubDeviceListKey: speakers.map {
                [kAudioSubDeviceUIDKey: $0, kAudioSubDeviceDriftCompensationKey: $0 != clock] as [String: Any]
            },
            kAudioAggregateDeviceTapListKey: [[
                kAudioSubTapUIDKey: description.uuid.uuidString,
                kAudioSubTapDriftCompensationKey: true,
            ]],
        ]
        var aggregate = AudioObjectID.unknown
        try checked(AudioHardwareCreateAggregateDevice(aggregateDescription as CFDictionary, &aggregate),
                    "create aggregate device")
        aggregateID = aggregate

        guard verifyStreamFormat() else {
            throw HALError.operation(kAudioDeviceUnsupportedFormatError, "use this speaker's stream format")
        }

        var proc: AudioDeviceIOProcID?
        try checked(
            // @Sendable strips inferred main-actor isolation: the HAL calls this on its real-time
            // thread. unowned(unsafe) avoids per-buffer refcounting and is safe because teardown
            // destroys the IO proc, blocking until the callback exits, before deinit.
            AudioDeviceCreateIOProcIDWithBlock(&proc, aggregateID,
                                               ioQueue) { @Sendable [unowned(unsafe) self] _, input, _, output, _ in
                render(input, into: output)
            },
            "create IO proc"
        )
        procID = proc
        readOnlyTheTap()
        try checked(AudioDeviceStart(aggregateID, procID), "start aggregate device")
        watchHealth()
        Self.logger.info("Tap \(tap) plays \(String(describing: self.processes)) through aggregate \(aggregate)")
    }

    @MainActor
    private func createTap() throws -> (AudioObjectID, CATapDescription) {
        func configure(_ description: CATapDescription) -> CATapDescription {
            description.uuid = UUID()
            description.muteBehavior = .mutedWhenTapped
            description.isPrivate = true
            description.name = "\(Self.aggregateNamePrefix) tap"
            return description
        }
        switch processes {
        case let .allBut(ids, speaker):
            let description = configure(CATapDescription(excludingProcesses: ids, deviceUID: speaker,
                                                         stream: UInt(source?.stream ?? 0)))
            var tap = AudioObjectID.unknown
            try checked(AudioHardwareCreateProcessTap(description, &tap), "create process tap")
            return (tap, description)
        case let .only(ids):
            if let source {
                let streamTap = configure(CATapDescription(processes: ids, deviceUID: source.deviceUID,
                                                           stream: UInt(source.stream)))
                var tap = AudioObjectID.unknown
                let status = AudioHardwareCreateProcessTap(streamTap, &tap)
                if status == noErr { return (tap, streamTap) }
                if !source.fallsBackToMixdown {
                    try checked(status, "create process tap")
                }
                Self.logger.warning("Stream tap on \(source.deviceUID, privacy: .public) stream \(source.stream) failed (\(status)); falling back to stereo mixdown")
            }
            let mixdown = configure(CATapDescription(stereoMixdownOfProcesses: ids))
            var tap = AudioObjectID.unknown
            try checked(AudioHardwareCreateProcessTap(mixdown, &tap), "create process tap")
            return (tap, mixdown)
        }
    }

    /// Runs while the IO does.
    @MainActor
    func watchHealth() {
        guard countsZeros else { return }
        healthTask = Task { @MainActor [weak self, start = _zeros.count] in
            var last = start
            while true {
                try? await Task.sleep(for: .seconds(TapHealth.interval), tolerance: .milliseconds(50))
                guard !Task.isCancelled, let self else { return }
                let count = _zeros.count
                defer { last = count }
                guard isProcessPlaying, health.needsReplacement(after: count - last) else { continue }
                let (tap, new) = (tapID, count - last)
                Self.logger.notice("Replacing tap \(tap): \(new.silentFrames) of \(new.frames) frames silent, \(new.gaps) gaps")
                isSilent = true
                onBroken?()
            }
        }
    }

    /// Switches off every input stream except the tap's, which is always the last one. Leaving a
    /// headset's microphone on would light the orange dot and can drop its sound to call quality.
    @MainActor
    private func readOnlyTheTap() {
        guard let procID,
              let streams = try? aggregateID.readArray(kAudioDevicePropertyStreams,
                                                       scope: kAudioDevicePropertyScopeInput, of: AudioObjectID.self),
              streams.count > 1
        else { return }
        let flags = MemoryLayout<AudioHardwareIOProcStreamUsage>.offset(of: \.mStreamIsOn)!
        let size = flags + streams.count * MemoryLayout<UInt32>.size
        let usage = UnsafeMutableRawPointer.allocate(byteCount: size, alignment: 8)
        defer { usage.deallocate() }
        usage.storeBytes(of: unsafeBitCast(procID, to: UnsafeMutableRawPointer.self), as: UnsafeMutableRawPointer.self)
        usage.storeBytes(of: UInt32(streams.count),
                         toByteOffset: MemoryLayout<AudioHardwareIOProcStreamUsage>.offset(of: \.mNumberStreams)!,
                         as: UInt32.self)
        for index in streams.indices {
            usage.storeBytes(of: index == streams.count - 1 ? 1 : 0,
                             toByteOffset: flags + index * MemoryLayout<UInt32>.size, as: UInt32.self)
        }
        var address = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyIOProcStreamUsage,
                                                 mScope: kAudioDevicePropertyScopeInput,
                                                 mElement: kAudioObjectPropertyElementMain)
        let status = AudioObjectSetPropertyData(aggregateID, &address, 0, nil, UInt32(size), usage)
        if status != noErr { Self.logger.warning("Could not switch off the speaker's own inputs: \(status)") }
    }

    @MainActor
    private func verifyStreamFormat() -> Bool {
        var format = AudioStreamBasicDescription()
        guard (try? aggregateID.read(kAudioDevicePropertyStreamFormat, scope: kAudioDevicePropertyScopeOutput,
                                     into: &format)) != nil,
              format.mFormatID == kAudioFormatLinearPCM,
              format.mFormatFlags & kAudioFormatFlagIsFloat != 0,
              format.mBitsPerChannel == 32,
              format.mSampleRate > 0
        else { return false }
        _rampCoefficient = 1 - exp(-1 / (Float(format.mSampleRate) * 0.030))
        _limiter = PeakLimiter(sampleRate: format.mSampleRate)
        return true
    }

    /// Device churn can kill the aggregate under the tap, which leaves the app silent with nobody
    /// playing it, so a dead aggregate means rebuild now.
    @MainActor
    var isAlive: Bool {
        guard aggregateID.isValid else { return false }
        var alive: UInt32 = 0
        guard (try? aggregateID.read(kAudioDevicePropertyDeviceIsAlive, into: &alive)) != nil else { return false }
        return alive != 0
    }

    /// Tears down in the order the HAL requires: stop, IO proc, aggregate, tap. Releasing the tap
    /// gives the app its native output back.
    @MainActor
    func invalidate() {
        stopIdleLifecycle()
        healthTask?.cancel()
        Self.destroy(aggregateID: aggregateID, tapID: tapID, procID: procID)
        procID = nil
        aggregateID = .unknown
        tapID = .unknown
        tapDescription = nil
    }

    deinit {
        idleTask?.cancel()
        healthTask?.cancel()
        Self.destroy(aggregateID: aggregateID, tapID: tapID, procID: procID)
        _limiter?.deallocate()
    }

    private static func destroy(aggregateID: AudioObjectID, tapID: AudioObjectID, procID: AudioDeviceIOProcID?) {
        if aggregateID.isValid {
            if let procID {
                AudioDeviceStop(aggregateID, procID)
                AudioDeviceDestroyIOProcID(aggregateID, procID)
            }
            AudioHardwareDestroyAggregateDevice(aggregateID)
        }
        if tapID.isValid {
            AudioHardwareDestroyProcessTap(tapID)
        }
    }

    // MARK: - Real-time path. No allocation, locks, Objective-C, or logging below.

    private func render(_ input: UnsafePointer<AudioBufferList>, into output: UnsafeMutablePointer<AudioBufferList>) {
        _hasRendered = true
        let inputs = UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: input))
        let outputs = UnsafeMutableAudioBufferListPointer(output)
        let gain = TapMix.Gain(current: _currentGain, target: VolumeTaper.gain(position: _volume),
                               ramp: _rampCoefficient)

        let targetOutput = _outputStreamIndex < outputs.count ? _outputStreamIndex : 0
        for (index, outBuffer) in outputs.enumerated() {
            guard let outData = outBuffer.mData else { continue }
            guard index == targetOutput, let tapped = inputs.last, let inData = tapped.mData else {
                memset(outData, 0, Int(outBuffer.mDataByteSize))
                continue
            }
            let samples = outData.assumingMemoryBound(to: Float.self)
            let tappedSamples = inData.assumingMemoryBound(to: Float.self)
            let tappedLayout = TapMix.Layout(channels: Int(tapped.mNumberChannels),
                                             count: Int(tapped.mDataByteSize) / MemoryLayout<Float>.size,
                                             left: _inputLeft, right: _inputRight)
            if countsZeros { _zeros.read(tappedSamples, layout: tappedLayout) }
            let layout = TapMix.Layout(channels: Int(outBuffer.mNumberChannels),
                                       count: Int(outBuffer.mDataByteSize) / MemoryLayout<Float>.size,
                                       left: _outputLeft, right: _outputRight)
            _currentGain = TapMix.mix(
                input: tappedSamples,
                inputLayout: tappedLayout,
                output: samples,
                outputLayout: layout,
                gain: gain
            )
            _limiter?.process(samples, channels: layout.channels, count: layout.count)
        }
    }
}

private extension AudioObjectID {
    /// The speakers a Multi-Output or aggregate device is made of; nil for an ordinary speaker. An
    /// aggregate inside another aggregate stays silent, so its members are used directly.
    var memberSpeakerUIDs: [String]? {
        var transport: UInt32 = 0
        try? read(kAudioDevicePropertyTransportType, into: &transport)
        guard transport == kAudioDeviceTransportTypeAggregate,
              let members = try? readArray(kAudioAggregateDevicePropertyActiveSubDeviceList, of: AudioObjectID.self)
        else { return nil }
        return members.filter { $0.channelCount(scope: kAudioDevicePropertyScopeOutput) > 0 }
            .compactMap { try? $0.readDeviceUID() }
    }
}

/// Converts an OSStatus into a thrown HALError with context.
func checked(_ status: OSStatus, _ what: @autoclosure () -> String) throws {
    guard status == noErr else { throw HALError.operation(status, what()) }
}
