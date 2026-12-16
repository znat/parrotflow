import AVFoundation
import CoreAudio
import Foundation

/// Records what the Mac plays, from every app but this one, as 16 kHz mono.
///
/// A Core Audio process tap inside a private aggregate device. Needs the
/// "System Audio Recording" permission; without it the tap delivers zeros
/// rather than failing, and `heardAnything` says so.
///
/// The device only calls back while some app is playing: measured 7s of
/// buffers in a 10s take with 4s of sound. Each buffer is placed by its host
/// time and the gaps filled with silence, so sample N is always N/16000 s
/// after `startedAt`.
@available(macOS 14.2, *)
final class SystemAudioTap {

    private var tapID = AudioObjectID(kAudioObjectUnknown)
    private var aggregateID = AudioObjectID(kAudioObjectUnknown)
    private var procID: AudioDeviceIOProcID?
    private let queue = DispatchQueue(label: "parrotflow.meeting.tap")
    private let lock = NSLock()
    private var collected: [Float] = []
    private var converter: AVAudioConverter?
    private var monoFormat: AVAudioFormat?
    private let rate = 16_000.0
    private let target = AVAudioFormat(standardFormatWithSampleRate: 16_000, channels: 1)
    private var peak: Float = 0

    private(set) var startedAt = Date()
    private var startHost: UInt64 = 0

    var heardAnything: Bool { lock.withLock { peak > 0 } }

    /// Leaves nothing behind when it throws.
    func start() throws {
        do {
            try open()
        } catch {
            _ = stop()
            throw error
        }
    }

    private func open() throws {
        let description = CATapDescription(stereoGlobalTapButExcludeProcesses: Self.ownProcess.map { [$0] } ?? [])
        description.uuid = UUID()
        description.isPrivate = true
        description.muteBehavior = .unmuted

        try check(AudioHardwareCreateProcessTap(description, &tapID), "create the tap")

        guard let output = Self.defaultOutputUID() else { throw MeetingError.noSystemAudio("no output device") }
        let aggregate: [String: Any] = [
            kAudioAggregateDeviceNameKey: "ParrotFlow meeting",
            kAudioAggregateDeviceUIDKey: UUID().uuidString,
            kAudioAggregateDeviceMainSubDeviceKey: output,
            kAudioAggregateDeviceIsPrivateKey: true,
            kAudioAggregateDeviceIsStackedKey: false,
            kAudioAggregateDeviceTapAutoStartKey: true,
            kAudioAggregateDeviceSubDeviceListKey: [[kAudioSubDeviceUIDKey: output]],
            kAudioAggregateDeviceTapListKey: [[
                kAudioSubTapDriftCompensationKey: true,
                kAudioSubTapUIDKey: description.uuid.uuidString,
            ]],
        ]
        try check(AudioHardwareCreateAggregateDevice(aggregate as CFDictionary, &aggregateID), "create the device")

        var format = AudioStreamBasicDescription()
        var size = UInt32(MemoryLayout<AudioStreamBasicDescription>.size)
        var address = Self.address(kAudioTapPropertyFormat)
        try check(AudioObjectGetPropertyData(tapID, &address, 0, nil, &size, &format), "read the tap format")
        // The tap reports 48 kHz while the device runs at the output's rate:
        // measured 45s of a 44.1 kHz output arriving as 41.3s.
        var rate = Float64(0)
        size = UInt32(MemoryLayout<Float64>.size)
        address = Self.address(kAudioDevicePropertyNominalSampleRate)
        if AudioObjectGetPropertyData(aggregateID, &address, 0, nil, &size, &rate) == noErr, rate > 0 {
            format.mSampleRate = rate
        }
        guard let tapFormat = AVAudioFormat(streamDescription: &format),
              let mono = AVAudioFormat(
                commonFormat: .pcmFormatFloat32, sampleRate: tapFormat.sampleRate, channels: 1, interleaved: false
              ) else { throw MeetingError.noSystemAudio("unexpected tap format") }
        guard let target else { throw MeetingError.noSystemAudio("no 16 kHz format") }
        monoFormat = mono
        converter = AVAudioConverter(from: mono, to: target)

        try check(AudioDeviceCreateIOProcIDWithBlock(&procID, aggregateID, queue) { [weak self] _, input, time, _, _ in
            self?.receive(input, at: time.pointee, format: tapFormat)
        }, "attach to the device")
        startedAt = Date()
        startHost = AudioGetCurrentHostTime()
        try check(AudioDeviceStart(aggregateID, procID), "start the device")
    }

    /// Stops the tap and returns everything it heard, at 16 kHz.
    func stop() -> [Float] {
        if let procID {
            AudioDeviceStop(aggregateID, procID)
            AudioDeviceDestroyIOProcID(aggregateID, procID)
        }
        queue.sync {}
        if aggregateID != kAudioObjectUnknown { AudioHardwareDestroyAggregateDevice(aggregateID) }
        if tapID != kAudioObjectUnknown { AudioHardwareDestroyProcessTap(tapID) }
        procID = nil
        aggregateID = AudioObjectID(kAudioObjectUnknown)
        tapID = AudioObjectID(kAudioObjectUnknown)
        let elapsed = Int(Date().timeIntervalSince(startedAt) * rate)
        return lock.withLock {
            if elapsed > collected.count { collected.append(contentsOf: repeatElement(0, count: elapsed - collected.count)) }
            return collected
        }
    }

    private func receive(_ input: UnsafePointer<AudioBufferList>, at time: AudioTimeStamp, format: AVAudioFormat) {
        guard let buffer = AVAudioPCMBuffer(pcmFormat: format, bufferListNoCopy: input, deallocator: nil),
              buffer.frameLength > 0, let monoFormat, let converter, let target,
              let mono = AVAudioPCMBuffer(pcmFormat: monoFormat, frameCapacity: buffer.frameLength),
              let dest = mono.floatChannelData?[0] else { return }
        let frames = Int(buffer.frameLength)
        let channels = Int(format.channelCount)
        var loudest: Float = 0
        if format.isInterleaved, let source = buffer.audioBufferList.pointee.mBuffers.mData?
            .assumingMemoryBound(to: Float.self) {
            for frame in 0..<frames {
                var sum: Float = 0
                for channel in 0..<channels { sum += source[frame * channels + channel] }
                dest[frame] = sum / Float(channels)
                loudest = max(loudest, abs(dest[frame]))
            }
        } else if let source = buffer.floatChannelData {
            for frame in 0..<frames {
                var sum: Float = 0
                for channel in 0..<channels { sum += source[channel][frame] }
                dest[frame] = sum / Float(channels)
                loudest = max(loudest, abs(dest[frame]))
            }
        } else { return }
        mono.frameLength = buffer.frameLength

        let capacity = AVAudioFrameCount(Double(frames) * target.sampleRate / monoFormat.sampleRate) + 64
        guard let out = AVAudioPCMBuffer(pcmFormat: target, frameCapacity: capacity) else { return }
        var given = false
        _ = converter.convert(to: out, error: nil) { _, state in
            if given { state.pointee = .noDataNow; return nil }
            given = true
            state.pointee = .haveData
            return mono
        }
        guard let data = out.floatChannelData?[0] else { return }
        let samples = UnsafeBufferPointer(start: data, count: Int(out.frameLength))
        lock.withLock {
            if time.mFlags.contains(.hostTimeValid), time.mHostTime > startHost {
                let seconds = Double(AudioConvertHostTimeToNanos(time.mHostTime - startHost)) / 1e9
                let gap = Int(seconds * rate) - collected.count
                if gap > Int(rate / 10) {
                    collected.append(contentsOf: repeatElement(0, count: gap))
                }
            }
            collected.append(contentsOf: samples)
            peak = max(peak, loudest)
        }
    }

    private func check(_ status: OSStatus, _ step: String) throws {
        guard status == noErr else {
            throw MeetingError.noSystemAudio("could not \(step) (OSStatus \(status))")
        }
    }

    private static func address(_ selector: AudioObjectPropertySelector) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(
            mSelector: selector, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain
        )
    }

    private static var ownProcess: AudioObjectID? {
        var pid = ProcessInfo.processInfo.processIdentifier
        var object = AudioObjectID(kAudioObjectUnknown)
        var size = UInt32(MemoryLayout<AudioObjectID>.size)
        var address = address(kAudioHardwarePropertyTranslatePIDToProcessObject)
        let status = AudioObjectGetPropertyData(
            AudioObjectID(kAudioObjectSystemObject), &address,
            UInt32(MemoryLayout<pid_t>.size), &pid, &size, &object
        )
        return status == noErr && object != kAudioObjectUnknown ? object : nil
    }

    private static func defaultOutputUID() -> String? {
        var device = AudioObjectID(kAudioObjectUnknown)
        var size = UInt32(MemoryLayout<AudioObjectID>.size)
        var address = address(kAudioHardwarePropertyDefaultSystemOutputDevice)
        guard AudioObjectGetPropertyData(
            AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size, &device
        ) == noErr else { return nil }
        var uid: Unmanaged<CFString>?
        size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        address = Self.address(kAudioDevicePropertyDeviceUID)
        guard AudioObjectGetPropertyData(device, &address, 0, nil, &size, &uid) == noErr,
              let value = uid?.takeRetainedValue() else { return nil }
        return value as String
    }
}
