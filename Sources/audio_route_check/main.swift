import ApplicationServices
import AudioToolbox
import AVFoundation
import CoreAudio
import Foundation

// Plays test tones and measures which speaker they reach, without making a sound.
//
//   audio_route_check speakers
//   audio_route_check default SPEAKER_UID
//   audio_route_check playing                         each process that plays, and on which speakers
//   audio_route_check tone HERTZ SECONDS [SPEAKER_UID]
//   audio_route_check loopback SPEAKER_UID SECONDS HERTZ...   what a loopback device received
//   audio_route_check output PID SPEAKER_UID SECONDS HERTZ... what one process sends to a speaker
//   audio_route_check permissions
//   audio_route_check test_speaker UID NAME SECONDS   a speaker that is unplugged after SECONDS
//   audio_route_check panel PID                       everything on the open panel
//   audio_route_check drag PID FROM TO                drags one thing on the panel onto another
//   audio_route_check click PID NAME [FRACTION]       clicks it, or that far along its width
//
// Levels are in dB, where 0 is a full-scale tone. The test tones play at -12.

let toneAmplitude: Float = 0.25

func fail(_ message: String) -> Never {
    FileHandle.standardError.write(Data((message + "\n").utf8))
    exit(1)
}

func check(_ status: OSStatus, _ what: String) {
    if status != noErr { fail("\(what): \(status)") }
}

func property<T>(_ object: AudioObjectID, _ selector: AudioObjectPropertySelector,
                 _ scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal, _ value: T) -> T? {
    var address = AudioObjectPropertyAddress(mSelector: selector, mScope: scope, mElement: kAudioObjectPropertyElementMain)
    var size = UInt32(MemoryLayout<T>.size)
    var value = value
    return withUnsafeMutablePointer(to: &value) {
        AudioObjectGetPropertyData(object, &address, 0, nil, &size, $0)
    } == noErr ? value : nil
}

func text(_ object: AudioObjectID, _ selector: AudioObjectPropertySelector) -> String {
    (property(object, selector, kAudioObjectPropertyScopeGlobal, "" as CFString) as String?) ?? ""
}

let system = AudioObjectID(kAudioObjectSystemObject)

func objects(_ object: AudioObjectID, _ selector: AudioObjectPropertySelector,
             _ scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal) -> [AudioObjectID] {
    var address = AudioObjectPropertyAddress(mSelector: selector, mScope: scope, mElement: kAudioObjectPropertyElementMain)
    var size: UInt32 = 0
    check(AudioObjectGetPropertyDataSize(object, &address, 0, nil, &size), "list")
    var ids = [AudioObjectID](repeating: 0, count: Int(size) / MemoryLayout<AudioObjectID>.size)
    check(AudioObjectGetPropertyData(object, &address, 0, nil, &size, &ids), "list")
    return ids
}

func outputs() -> [AudioObjectID] {
    objects(system, kAudioHardwarePropertyDevices).filter { (property($0, kAudioDevicePropertyDeviceCanBeDefaultDevice, kAudioDevicePropertyScopeOutput, UInt32(0)) ?? 0) != 0 }
}

func device(_ uid: String) -> AudioObjectID {
    outputs().first { text($0, kAudioDevicePropertyDeviceUID) == uid } ?? { fail("no speaker \(uid)") }()
}

func defaultOutput() -> AudioObjectID {
    property(AudioObjectID(kAudioObjectSystemObject), kAudioHardwarePropertyDefaultOutputDevice,
             kAudioObjectPropertyScopeGlobal, AudioObjectID(0)) ?? 0
}

func isSilent(_ id: AudioObjectID) -> Bool {
    let transport = property(id, kAudioDevicePropertyTransportType, kAudioObjectPropertyScopeGlobal, UInt32(0))
    let muted = property(id, kAudioDevicePropertyMute, kAudioDevicePropertyScopeOutput, UInt32(0))
    return transport == kAudioDeviceTransportTypeVirtual || muted == 1
        || text(id, kAudioDevicePropertyDeviceUID).hasPrefix(testSpeakerPrefix)
}

/// Speakers made by `test_speaker`. They wrap a virtual device, so they are silent too.
let testSpeakerPrefix = "speaker-router-test"

func runTestSpeaker(uid: String, name: String, seconds: Double) {
    guard uid.hasPrefix(testSpeakerPrefix) else { fail("the UID must start with \(testSpeakerPrefix)") }
    guard let loopback = outputs().first(where: {
        property($0, kAudioDevicePropertyTransportType, kAudioObjectPropertyScopeGlobal, UInt32(0)) == kAudioDeviceTransportTypeVirtual
    }) else { fail("no virtual device to wrap") }
    let description: [String: Any] = [
        kAudioAggregateDeviceNameKey: name,
        kAudioAggregateDeviceUIDKey: uid,
        kAudioAggregateDeviceSubDeviceListKey: [[kAudioSubDeviceUIDKey: text(loopback, kAudioDevicePropertyDeviceUID)]],
    ]
    var aggregate = AudioObjectID(0)
    check(AudioHardwareCreateAggregateDevice(description as CFDictionary, &aggregate), "plug in \(name)")
    Thread.sleep(forTimeInterval: seconds)
    check(AudioHardwareDestroyAggregateDevice(aggregate), "unplug \(name)")
}

// MARK: - The panel, through the accessibility tree

func attribute<T>(_ element: AXUIElement, _ name: String, as type: T.Type) -> T? {
    var value: CFTypeRef?
    guard AXUIElementCopyAttributeValue(element, name as CFString, &value) == .success else { return nil }
    return value as? T
}

func frame(of element: AXUIElement) -> CGRect {
    var value: CFTypeRef?
    guard AXUIElementCopyAttributeValue(element, "AXFrame" as CFString, &value) == .success, let value else { return .zero }
    var rect = CGRect.zero
    AXValueGetValue(value as! AXValue, .cgRect, &rect)
    return rect
}

func panelElements(_ pid: pid_t) -> [(name: String, value: String, role: String, frame: CGRect)] {
    var found: [(String, String, String, CGRect)] = []
    func visit(_ element: AXUIElement, _ depth: Int) {
        let name = [kAXDescriptionAttribute, kAXTitleAttribute].compactMap { attribute(element, $0, as: String.self) }
            .first { !$0.isEmpty } ?? ""
        let value = attribute(element, kAXValueAttribute, as: String.self) ?? ""
        if !name.isEmpty || !value.isEmpty {
            found.append((name, value, attribute(element, kAXRoleAttribute, as: String.self) ?? "", frame(of: element)))
        }
        guard depth < 14 else { return }
        for child in attribute(element, kAXChildrenAttribute, as: [AXUIElement].self) ?? [] { visit(child, depth + 1) }
    }
    for window in attribute(AXUIElementCreateApplication(pid), kAXWindowsAttribute, as: [AXUIElement].self) ?? [] {
        visit(window, 0)
    }
    return found
}

func place(_ pid: pid_t, _ name: String) -> CGRect {
    panelElements(pid).first { $0.name == name && $0.frame.width > 0 }?.frame ?? { fail("no \"\(name)\" on the panel") }()
}

func mouse(_ type: CGEventType, _ point: CGPoint) {
    CGEvent(mouseEventSource: nil, mouseType: type, mouseCursorPosition: point, mouseButton: .left)?.post(tap: .cghidEventTap)
}

func drag(from start: CGPoint, to end: CGPoint) {
    let before = CGEvent(source: nil)?.location ?? .zero
    mouse(.mouseMoved, start)
    usleep(60000)
    mouse(.leftMouseDown, start)
    usleep(60000)
    for step in 1 ... 24 {
        let progress = CGFloat(step) / 24
        let eased = progress * progress * (3 - 2 * progress)
        mouse(.leftMouseDragged, CGPoint(x: start.x + (end.x - start.x) * eased, y: start.y + (end.y - start.y) * eased))
        usleep(14000)
    }
    usleep(80000)
    mouse(.leftMouseUp, end)
    usleep(60000)
    CGWarpMouseCursorPosition(before)
}

// MARK: - Playing

final class Tone {
    var phase = 0.0
    let step: Double
    init(hertz: Double) { step = 2 * .pi * hertz / 48000 }

    func fill(_ buffer: AudioQueueBufferRef) {
        let frames = Int(buffer.pointee.mAudioDataBytesCapacity) / 8
        let samples = buffer.pointee.mAudioData.assumingMemoryBound(to: Float.self)
        for frame in 0 ..< frames {
            let sample = Float(sin(phase)) * toneAmplitude
            samples[2 * frame] = sample
            samples[2 * frame + 1] = sample
            phase = (phase + step).truncatingRemainder(dividingBy: 2 * .pi)
        }
        buffer.pointee.mAudioDataByteSize = UInt32(frames * 8)
    }
}

func play(hertz: Double, seconds: Double, on uid: String?) {
    // Nothing here may ever be heard, so every speaker has to be muted or virtual first. A muted
    // tone can still be moved to any of them.
    for id in outputs() where !isSilent(id) {
        fail("\(text(id, kAudioObjectPropertyName)) is not muted, so no tone is played")
    }
    let tone = Tone(hertz: hertz)
    var format = AudioStreamBasicDescription(
        mSampleRate: 48000, mFormatID: kAudioFormatLinearPCM,
        mFormatFlags: kAudioFormatFlagIsFloat | kAudioFormatFlagIsPacked,
        mBytesPerPacket: 8, mFramesPerPacket: 1, mBytesPerFrame: 8, mChannelsPerFrame: 2, mBitsPerChannel: 32, mReserved: 0
    )
    var queue: AudioQueueRef?
    check(AudioQueueNewOutput(&format, { context, queue, buffer in
        Unmanaged<Tone>.fromOpaque(context!).takeUnretainedValue().fill(buffer)
        AudioQueueEnqueueBuffer(queue, buffer, 0, nil)
    }, Unmanaged.passUnretained(tone).toOpaque(), nil, nil, 0, &queue), "create player")
    if let uid {
        var name = uid as CFString
        check(AudioQueueSetProperty(queue!, kAudioQueueProperty_CurrentDevice, &name, UInt32(MemoryLayout<CFString>.size)),
              "choose speaker")
    }
    for _ in 0 ..< 3 {
        var buffer: AudioQueueBufferRef?
        check(AudioQueueAllocateBuffer(queue!, 8 * 2048, &buffer), "allocate")
        tone.fill(buffer!)
        AudioQueueEnqueueBuffer(queue!, buffer!, 0, nil)
    }
    check(AudioQueueStart(queue!, nil), "play")
    Thread.sleep(forTimeInterval: seconds)
    withExtendedLifetime(tone) { _ = AudioQueueStop(queue!, true) }
}

// MARK: - Measuring

final class Meter: @unchecked Sendable {
    private var samples: [Float] = []
    private var rate = 48000.0

    /// Records the first channel of the last input stream, which for a tap is the tap.
    func record(_ id: AudioObjectID, seconds: Double) {
        rate = property(id, kAudioDevicePropertyNominalSampleRate, kAudioObjectPropertyScopeGlobal, 0.0) ?? 48000
        samples.reserveCapacity(Int(rate * (seconds + 1)))
        var proc: AudioDeviceIOProcID?
        let queue = DispatchQueue(label: "meter")
        check(AudioDeviceCreateIOProcIDWithBlock(&proc, id, queue) { [self] _, input, _, _, _ in
            let buffers = UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: input))
            guard let buffer = buffers.last, let data = buffer.mData?.assumingMemoryBound(to: Float.self) else { return }
            let channels = max(1, Int(buffer.mNumberChannels))
            for frame in 0 ..< Int(buffer.mDataByteSize) / 4 / channels where samples.count < samples.capacity {
                samples.append(data[frame * channels])
            }
        }, "read sound")
        check(AudioDeviceStart(id, proc), "start reading")
        Thread.sleep(forTimeInterval: seconds)
        AudioDeviceStop(id, proc)
        AudioDeviceDestroyIOProcID(id, proc!)
        queue.sync {}
    }

    /// The loudest quarter second of one frequency, so a slightly different clock does not matter.
    func level(hertz: Double) -> Double {
        let window = Int(rate / 4)
        var peak = 0.0
        for start in stride(from: 0, to: samples.count - window + 1, by: window) {
            var (sine, cosine) = (0.0, 0.0)
            for index in 0 ..< window {
                let angle = 2 * .pi * hertz * Double(index) / rate
                // A Hann window: a tone that starts mid-window does not smear into other frequencies.
                let sample = Double(samples[start + index]) * (1 - cos(2 * .pi * Double(index) / Double(window)))
                sine += sample * sin(angle)
                cosine += sample * cos(angle)
            }
            peak = max(peak, 2 * (sine * sine + cosine * cosine).squareRoot() / Double(window))
        }
        return peak < 1e-6 ? -120 : 20 * log10(peak)
    }

    func report(_ frequencies: [Double]) {
        let levels = frequencies.map { "\"\(Int($0))\": \(String(format: "%.1f", level(hertz: $0)))" }
        print("{\(levels.joined(separator: ", "))}")
    }

    var isEmpty: Bool { samples.isEmpty }
}

func measureOutput(of pid: pid_t, on uid: String, seconds: Double, _ frequencies: [Double]) {
    var address = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyTranslatePIDToProcessObject,
                                             mScope: kAudioObjectPropertyScopeGlobal,
                                             mElement: kAudioObjectPropertyElementMain)
    var pid = pid
    var process = AudioObjectID(0)
    var size = UInt32(MemoryLayout<AudioObjectID>.size)
    check(AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address,
                                     UInt32(MemoryLayout<pid_t>.size), &pid, &size, &process), "find process")
    guard process != 0 else { fail("process \(pid) has no sound") }

    let description = CATapDescription(processes: [process], deviceUID: uid, stream: 0)
    description.isPrivate = true
    description.muteBehavior = .unmuted
    description.name = "audio route check"
    var tap = AudioObjectID(0)
    check(AudioHardwareCreateProcessTap(description, &tap), "create tap")
    defer { AudioHardwareDestroyProcessTap(tap) }
    let aggregateDescription: [String: Any] = [
        kAudioAggregateDeviceNameKey: "Speaker Router check",
        kAudioAggregateDeviceUIDKey: UUID().uuidString,
        kAudioAggregateDeviceMainSubDeviceKey: uid,
        kAudioAggregateDeviceIsPrivateKey: true,
        kAudioAggregateDeviceSubDeviceListKey: [[kAudioSubDeviceUIDKey: uid]],
        kAudioAggregateDeviceTapListKey: [[kAudioSubTapUIDKey: description.uuid.uuidString,
                                           kAudioSubTapDriftCompensationKey: true]],
    ]
    var aggregate = AudioObjectID(0)
    check(AudioHardwareCreateAggregateDevice(aggregateDescription as CFDictionary, &aggregate), "create aggregate")
    defer { AudioHardwareDestroyAggregateDevice(aggregate) }
    let meter = Meter()
    meter.record(aggregate, seconds: seconds)
    if meter.isEmpty { fail("nothing arrived from the tap") }
    meter.report(frequencies)
}

let arguments = Array(CommandLine.arguments.dropFirst())
func number(_ index: Int) -> Double {
    guard arguments.indices.contains(index), let value = Double(arguments[index]) else { fail("argument \(index) must be a number") }
    return value
}

switch arguments.first {
case "speakers":
    for id in outputs() {
        let marks = [id == defaultOutput() ? "default" : nil, isSilent(id) ? "silent" : "AUDIBLE"].compactMap(\.self)
        print("\(text(id, kAudioDevicePropertyDeviceUID))\t\(text(id, kAudioObjectPropertyName))\t\(marks.joined(separator: ","))")
    }
case "default":
    var address = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDefaultOutputDevice,
                                             mScope: kAudioObjectPropertyScopeGlobal,
                                             mElement: kAudioObjectPropertyElementMain)
    var id = device(arguments[1])
    check(AudioObjectSetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil,
                                     UInt32(MemoryLayout<AudioObjectID>.size), &id), "change the default output")
case "playing":
    for process in objects(system, kAudioHardwarePropertyProcessObjectList) {
        guard property(process, kAudioProcessPropertyIsRunningOutput, kAudioObjectPropertyScopeGlobal, UInt32(0)) == 1 else { continue }
        let speakers = objects(process, kAudioProcessPropertyDevices, kAudioObjectPropertyScopeOutput)
            .map { text($0, kAudioObjectPropertyName) }.joined(separator: " + ")
        let pid = property(process, kAudioProcessPropertyPID, kAudioObjectPropertyScopeGlobal, pid_t(0)) ?? 0
        print("\(pid) \(text(process, kAudioProcessPropertyBundleID)): \(speakers)")
    }
case "tone":
    play(hertz: number(1), seconds: number(2), on: arguments.count > 3 ? arguments[3] : nil)
case "loopback":
    let meter = Meter()
    meter.record(device(arguments[1]), seconds: number(2))
    if meter.isEmpty { fail("nothing arrived from the loopback") }
    meter.report((3 ..< arguments.count).map(number))
case "output":
    measureOutput(of: pid_t(number(1)), on: arguments[2], seconds: number(3), (4 ..< arguments.count).map(number))
case "permissions":
    let capture = dlsym(dlopen("/System/Library/PrivateFrameworks/TCC.framework/Versions/A/TCC", RTLD_NOW), "TCCAccessPreflight")
        .map { unsafeBitCast($0, to: (@convention(c) (CFString, CFDictionary?) -> Int).self)("kTCCServiceAudioCapture" as CFString, nil) }
    print("accessibility \(AXIsProcessTrusted())")
    print("post events \(CGPreflightPostEventAccess())")
    print("screen recording \(CGPreflightScreenCaptureAccess())")
    print("system audio \(capture.map { ["granted", "denied", "not asked"][min($0, 2)] } ?? "unknown")")
    print("microphone \(["not asked", "restricted", "denied", "granted"][AVCaptureDevice.authorizationStatus(for: .audio).rawValue])")
case "test_speaker":
    runTestSpeaker(uid: arguments[1], name: arguments[2], seconds: number(3))
case "panel":
    for item in panelElements(pid_t(number(1))) {
        print("\(item.role)\t\(item.name)\t\(item.value)\t\(Int(item.frame.midX)),\(Int(item.frame.midY)) \(Int(item.frame.width))x\(Int(item.frame.height))")
    }
case "drag":
    let (from, to) = (place(pid_t(number(1)), arguments[2]), place(pid_t(number(1)), arguments[3]))
    drag(from: CGPoint(x: from.midX, y: from.midY), to: CGPoint(x: to.midX - 20, y: to.midY))
case "click":
    let target = place(pid_t(number(1)), arguments[2])
    let point = CGPoint(x: target.minX + target.width * (arguments.count > 3 ? number(3) : 0.5), y: target.midY)
    mouse(.mouseMoved, point); usleep(40000)
    mouse(.leftMouseDown, point); usleep(40000)
    mouse(.leftMouseUp, point); usleep(60000)
default:
    fail("see the top of main.swift for how to use this")
}
