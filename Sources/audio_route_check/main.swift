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
//   audio_route_check bursts HERTZ PAUSE SECONDS...   one tone after the other, with pauses in between
//   audio_route_check loopback SPEAKER_UID SECONDS HERTZ...   what a loopback device received
//   audio_route_check levels SPEAKER_UID SECONDS HERTZ... [every SECONDS]   the same for each quarter second, one per line
//   audio_route_check audible SPEAKER_UID SECONDS HERTZ...    for how many seconds each tone arrived there
//   audio_route_check output PID SPEAKER_UID SECONDS HERTZ... what one process sends to a speaker
//   audio_route_check browser SECONDS [DELAY [old]]   a stand-in browser: "low tab" plays 440 Hz and
//                                                     "high tab" 5000, and the app can move each, which
//                                                     takes DELAY seconds. With "old", the high tab was
//                                                     open before the extension and needs a reload.
//   audio_route_check volume SPEAKER_UID [LEVEL]      reads or sets a silent speaker's own volume, 0 to 1
//   audio_route_check permissions
//   audio_route_check test_speaker UID NAME SECONDS   a speaker that is unplugged after SECONDS
//   audio_route_check panel PID                       everything on the open panel
//   audio_route_check drag PID FROM TO                drags one thing on the panel onto another
//   audio_route_check click PID NAME [FRACTION]       clicks it, or that far along its width
//   audio_route_check act PID NAME ACTION [TIMES]     press, increment, decrement, or one of its own
//                                                     actions such as "Play on Headphones". No mouse.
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
    // Nobody can hear a machine at GitHub.
    if ProcessInfo.processInfo.environment["GITHUB_ACTIONS"] == "true" { return true }
    let transport = property(id, kAudioDevicePropertyTransportType, kAudioObjectPropertyScopeGlobal, UInt32(0))
    let muted = property(id, kAudioDevicePropertyMute, kAudioDevicePropertyScopeOutput, UInt32(0))
    return transport == kAudioDeviceTransportTypeVirtual || muted == 1
        || text(id, kAudioDevicePropertyDeviceUID).hasPrefix(testSpeakerPrefix)
}

/// Speakers made by `test_speaker`. They wrap a virtual device, so they are silent too.
let testSpeakerPrefix = "router-test"

func runTestSpeaker(uid: String, name: String, seconds: Double) {
    guard uid.hasPrefix(testSpeakerPrefix) else { fail("the UID must start with \(testSpeakerPrefix)") }
    let loopback = device("BlackHole2ch_UID")
    let description: [String: Any] = [
        kAudioAggregateDeviceNameKey: name,
        kAudioAggregateDeviceUIDKey: uid,
        kAudioAggregateDeviceSubDeviceListKey: [[kAudioSubDeviceUIDKey: text(loopback, kAudioDevicePropertyDeviceUID)]],
    ]
    // macOS keeps the speaker of a run that was stopped halfway.
    for left in outputs() where text(left, kAudioDevicePropertyDeviceUID) == uid {
        check(AudioHardwareDestroyAggregateDevice(left), "remove the old \(name)")
    }
    var aggregate = AudioObjectID(0)
    check(AudioHardwareCreateAggregateDevice(description as CFDictionary, &aggregate), "plug in \(name)")
    signal(SIGTERM, SIG_IGN)
    let stop = DispatchSource.makeSignalSource(signal: SIGTERM, queue: .global())
    let end = DispatchSemaphore(value: 0)
    stop.setEventHandler { end.signal() }
    stop.resume()
    _ = end.wait(timeout: .now() + seconds)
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
        // A slider keeps what it says in the description.
        let value = attribute(element, kAXValueAttribute, as: String.self)
            ?? attribute(element, kAXValueDescriptionAttribute, as: String.self) ?? ""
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

func act(_ pid: pid_t, _ name: String, _ action: String, times: Int) {
    func find(_ element: AXUIElement, _ depth: Int) -> AXUIElement? {
        if attribute(element, kAXDescriptionAttribute, as: String.self) == name { return element }
        guard depth < 14 else { return nil }
        for child in attribute(element, kAXChildrenAttribute, as: [AXUIElement].self) ?? [] {
            if let found = find(child, depth + 1) { return found }
        }
        return nil
    }
    let windows = attribute(AXUIElementCreateApplication(pid), kAXWindowsAttribute, as: [AXUIElement].self) ?? []
    guard let element = windows.lazy.compactMap({ find($0, 0) }).first else { fail("no \"\(name)\" on the panel") }
    var names: CFArray?
    AXUIElementCopyActionNames(element, &names)
    let standard = ["press": kAXPressAction, "increment": kAXIncrementAction, "decrement": kAXDecrementAction]
    guard let match = (names as? [String])?.first(where: { $0 == standard[action] || $0.hasPrefix("Name:\(action)\n") })
    else { fail("\"\(name)\" has no \(action): \(names as? [String] ?? [])") }
    for _ in 0 ..< times { check(OSStatus(AXUIElementPerformAction(element, match as CFString).rawValue), action) }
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
    /// Silence after this many, so a busy Mac cannot make a short tone longer.
    var framesLeft: Int
    init(hertz: Double, seconds: Double = .infinity) {
        step = 2 * .pi * hertz / 48000
        framesLeft = seconds < 86400 ? Int(seconds * 48000) : .max
    }

    func fill(_ buffer: AudioQueueBufferRef) {
        let frames = Int(buffer.pointee.mAudioDataBytesCapacity) / 8
        let samples = buffer.pointee.mAudioData.assumingMemoryBound(to: Float.self)
        for frame in 0 ..< frames {
            let sample = framesLeft > 0 ? Float(sin(phase)) * toneAmplitude : 0
            if framesLeft != .max { framesLeft -= 1 }
            samples[2 * frame] = sample
            samples[2 * frame + 1] = sample
            phase = (phase + step).truncatingRemainder(dividingBy: 2 * .pi)
        }
        buffer.pointee.mAudioDataByteSize = UInt32(frames * 8)
    }
}

func startTone(_ tone: Tone, on uid: String?) -> AudioQueueRef {
    // Nothing here may ever be heard, so every speaker has to be muted or virtual first. A muted
    // tone can still be moved to any of them.
    for id in outputs() where !isSilent(id) {
        fail("\(text(id, kAudioObjectPropertyName)) is not muted, so no tone is played")
    }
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
    return queue!
}

func play(hertz: Double, seconds: Double, on uid: String?) {
    let tone = Tone(hertz: hertz, seconds: seconds)
    let queue = startTone(tone, on: uid)
    Thread.sleep(forTimeInterval: seconds + 0.3)
    withExtendedLifetime(tone) { _ = AudioQueueStop(queue, true) }
}

// MARK: - A stand-in browser

/// Speaks to the app like the relay and the extension do together, with one process playing every
/// tab, like Chrome. So everything but Chrome itself is tested, and Chrome needs no permissions.
final class StandInBrowser {
    private struct Tab {
        let id: String, title: String, tone: Tone
        var queue: AudioQueueRef?
        var speaker: String?
    }

    /// How long Chrome takes to move a tab.
    private let delay: Double
    /// Tabs from before the extension, which it can't move.
    private var old: Set<String>
    private var wanted: [String: String] = [:]
    /// Everything about the tabs happens here, one thing after the other, as in the extension.
    private let work = DispatchQueue(label: "tabs")

    init(delay: Double, hasOldTab: Bool) {
        self.delay = delay
        old = hasOldTab ? ["s:2"] : []
    }

    private var tabs = [("s:1", "low tab", 440.0), ("s:2", "high tab", 5000.0)].map { id, title, hertz in
        let tone = Tone(hertz: hertz)
        return Tab(id: id, title: title, tone: tone, queue: startTone(tone, on: nil))
    }

    func run() -> Never {
        while true {
            if let socket = connect() {
                send(["browser": "exe:" + Bundle.main.executablePath!], to: socket)
                while let message = receive(from: socket) {
                    // The app says which extension it wants, and this is always the right one.
                    if let version = message["version"] as? String { work.sync { self.version = version; report(to: socket) } }
                    if let sounds = message["sounds"] as? [String: String] { obey(sounds, socket) }
                    if let id = message["reload"] as? String { work.async { [self] in reload(id, socket) } }
                }
                obey([:], socket)
                work.sync { _ = close(socket) }
            }
            Thread.sleep(forTimeInterval: 0.3)
        }
    }

    private var version = ""

    private func report(to socket: Int32) {
        let list = tabs.map { ["id": $0.id, "title": $0.title, "site": "", "icon": "", "isPlaying": $0.queue != nil] as [String: Any] }
        send(["version": version, "tabs": list], to: socket)
    }

    private func obey(_ sounds: [String: String], _ socket: Int32) {
        work.sync { wanted = sounds }
        for index in 0 ..< 2 {
            work.asyncAfter(deadline: .now() + delay) { [self] in place(index, socket) }
        }
    }

    private func place(_ index: Int, _ socket: Int32) {
        let id = tabs[index].id
        guard tabs[index].speaker != wanted[id], tabs[index].queue != nil else { return }
        if old.contains(id) { return send(["stuck": ["id": id, "reason": "reload", "problem": "older than the extension"]], to: socket) }
        tabs[index].speaker = wanted[id]
        AudioQueueDispose(tabs[index].queue!, true)
        play(index)
        if wanted[id] != nil { send(["moved": id], to: socket) }
    }

    private func play(_ index: Int) {
        let uid = outputs().first { text($0, kAudioObjectPropertyName) == tabs[index].speaker }
            .map { text($0, kAudioDevicePropertyDeviceUID) }
        tabs[index].queue = startTone(tabs[index].tone, on: uid)
    }

    /// The new page is silent until someone presses play a second later.
    private func reload(_ id: String, _ socket: Int32) {
        guard let index = tabs.firstIndex(where: { $0.id == id }), let queue = tabs[index].queue else { return }
        old.remove(id)
        AudioQueueDispose(queue, true)
        tabs[index].queue = nil
        report(to: socket)
        work.asyncAfter(deadline: .now() + 1) { [self] in
            tabs[index].speaker = wanted[id]
            play(index)
            report(to: socket)
            if wanted[id] != nil { send(["moved": id], to: socket) }
        }
    }

    private func connect() -> Int32? {
        let socket = Darwin.socket(AF_UNIX, SOCK_STREAM, 0)
        var address = sockaddr_un()
        address.sun_family = sa_family_t(AF_UNIX)
        let path = URL.applicationSupportDirectory.appending(path: "Router/browser.socket").path
        withUnsafeMutableBytes(of: &address.sun_path) { $0.copyBytes(from: path.utf8) }
        let status = withUnsafePointer(to: address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { Darwin.connect(socket, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) }
        }
        if status == 0 { return socket }
        close(socket)
        return nil
    }

    private func send(_ message: [String: Any], to socket: Int32) {
        let body = try! JSONSerialization.data(withJSONObject: message)
        let data = withUnsafeBytes(of: UInt32(body.count)) { Data($0) } + body
        _ = data.withUnsafeBytes { write(socket, $0.baseAddress!, data.count) }
    }

    private func receive(from socket: Int32) -> [String: Any]? {
        var length: UInt32 = 0
        guard recv(socket, &length, 4, MSG_WAITALL) == 4 else { return nil }
        var body = Data(count: Int(length))
        guard body.withUnsafeMutableBytes({ recv(socket, $0.baseAddress!, Int(length), MSG_WAITALL) }) == Int(length) else { return nil }
        return try? JSONSerialization.jsonObject(with: body) as? [String: Any]
    }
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
        useNoOutput(of: id, proc!)
        check(AudioDeviceStart(id, proc), "start reading")
        Thread.sleep(forTimeInterval: seconds)
        AudioDeviceStop(id, proc)
        AudioDeviceDestroyIOProcID(id, proc!)
        queue.sync {}
    }

    /// Without this, macOS says the meter is playing whenever the device also has outputs. Router then
    /// shows it as an app, and the icons beside it move when it leaves, just as the mouse aims at one.
    private func useNoOutput(of id: AudioObjectID, _ proc: @escaping AudioDeviceIOProcID) {
        let streams = objects(id, kAudioDevicePropertyStreams, kAudioObjectPropertyScopeOutput).count
        guard streams > 0 else { return }
        let flags = MemoryLayout<AudioHardwareIOProcStreamUsage>.offset(of: \.mStreamIsOn)!
        let size = flags + streams * MemoryLayout<UInt32>.size
        // All zeros, so every stream is off.
        let usage = UnsafeMutableRawPointer.allocate(byteCount: size, alignment: 8)
        defer { usage.deallocate() }
        usage.initializeMemory(as: UInt8.self, repeating: 0, count: size)
        usage.storeBytes(of: unsafeBitCast(proc, to: UnsafeMutableRawPointer.self), as: UnsafeMutableRawPointer.self)
        usage.storeBytes(of: UInt32(streams), toByteOffset: MemoryLayout<AudioHardwareIOProcStreamUsage>.offset(of: \.mNumberStreams)!,
                         as: UInt32.self)
        var address = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyIOProcStreamUsage,
                                                 mScope: kAudioObjectPropertyScopeOutput,
                                                 mElement: kAudioObjectPropertyElementMain)
        check(AudioObjectSetPropertyData(id, &address, 0, nil, UInt32(size), usage), "switch off the meter's output")
    }

    /// The loudest quarter second of one frequency, so a slightly different clock does not matter.
    func level(hertz: Double) -> Double { levels(hertz: hertz).max() ?? -120 }

    /// One frequency in each quarter second.
    func levels(hertz: Double, every length: Double = 0.25) -> [Double] {
        let window = Int(rate * length)
        return stride(from: 0, to: samples.count - window + 1, by: window).map { start in
            var (sine, cosine) = (0.0, 0.0)
            for index in 0 ..< window {
                let angle = 2 * .pi * hertz * Double(index) / rate
                // A Hann window: a tone that starts mid-window does not smear into other frequencies.
                let sample = Double(samples[start + index]) * (1 - cos(2 * .pi * Double(index) / Double(window)))
                sine += sample * sin(angle)
                cosine += sample * cos(angle)
            }
            let level = 2 * (sine * sine + cosine * cosine).squareRoot() / Double(window)
            return level < 1e-6 ? -120 : 20 * log10(level)
        }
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
        kAudioAggregateDeviceNameKey: "Router check",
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
case "volume":
    let id = device(arguments[1])
    // Setting a volume can unmute, and then a real speaker would be heard.
    guard property(id, kAudioDevicePropertyTransportType, kAudioObjectPropertyScopeGlobal, UInt32(0)) == kAudioDeviceTransportTypeVirtual
    else { fail("\(arguments[1]) is not a virtual speaker") }
    var address = AudioObjectPropertyAddress(mSelector: kAudioHardwareServiceDeviceProperty_VirtualMainVolume,
                                             mScope: kAudioDevicePropertyScopeOutput, mElement: kAudioObjectPropertyElementMain)
    if arguments.count > 2 {
        var level = Float32(number(2))
        check(AudioObjectSetPropertyData(id, &address, 0, nil, UInt32(MemoryLayout<Float32>.size), &level), "set the volume")
    }
    guard let level = property(id, address.mSelector, kAudioDevicePropertyScopeOutput, Float32(0)) else { fail("no volume") }
    print(String(format: "%.3f", level))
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
case "bursts":
    for index in 3 ..< arguments.count {
        if index > 3 { Thread.sleep(forTimeInterval: number(2)) }
        play(hertz: number(1), seconds: number(index), on: nil)
    }
case "browser":
    signal(SIGPIPE, SIG_IGN)
    DispatchQueue.main.asyncAfter(deadline: .now() + number(1)) { exit(0) }
    let standIn = StandInBrowser(delay: arguments.count > 2 ? number(2) : 0, hasOldTab: arguments.last == "old")
    Thread.detachNewThread { standIn.run() }
    dispatchMain()
case "loopback":
    let meter = Meter()
    meter.record(device(arguments[1]), seconds: number(2))
    if meter.isEmpty { fail("nothing arrived from the loopback") }
    meter.report((3 ..< arguments.count).map(number))
case "levels":
    let meter = Meter()
    meter.record(device(arguments[1]), seconds: number(2))
    let every = arguments.firstIndex(of: "every")
    let length = every.map { number($0 + 1) } ?? 0.25
    let levels = (3 ..< (every ?? arguments.count)).map { meter.levels(hertz: number($0), every: length) }
    for index in levels[0].indices { print(levels.map { String(format: "%.1f", $0[index]) }.joined(separator: "\t")) }
case "audible":
    let meter = Meter(), length = 0.02
    meter.record(device(arguments[1]), seconds: number(2))
    let seconds = (3 ..< arguments.count).map { index in
        "\"\(arguments[index])\": " + String(format: "%.2f", length * Double(meter.levels(hertz: number(index), every: length).filter { $0 > -50 }.count))
    }
    print("{\(seconds.joined(separator: ", "))}")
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
case "act":
    act(pid_t(number(1)), arguments[2], arguments[3], times: arguments.count > 4 ? Int(number(4)) : 1)
case "click":
    let target = place(pid_t(number(1)), arguments[2])
    let point = CGPoint(x: target.minX + target.width * (arguments.count > 3 ? number(3) : 0.5), y: target.midY)
    mouse(.mouseMoved, point); usleep(40000)
    mouse(.leftMouseDown, point); usleep(40000)
    mouse(.leftMouseUp, point); usleep(60000)
default:
    fail("see the top of main.swift for how to use this")
}
