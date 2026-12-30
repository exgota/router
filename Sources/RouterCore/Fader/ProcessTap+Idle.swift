import AudioToolbox
import CoreAudio
import Foundation
import os

extension ProcessTap {
    /// Park long-idle IO without letting the process escape at full volume, and arm it again.
    /// `.muted` keeps native output silent meanwhile. Because of the aggregate's auto-start, the
    /// armed IO leaves the speaker asleep until the process plays, and Core Audio then starts both
    /// together. Starting it from here instead would cut off the beginning of the sound.
    @MainActor
    func updatePlaybackState(isPlaying: Bool) {
        guard isPlaying != isProcessPlaying else { return }
        isProcessPlaying = isPlaying
        idleTask?.cancel()
        idleTask = nil

        if isPlaying {
            if isSuspended { resumeIO() }
            return
        }

        idleTask = Task { @MainActor [weak self] in
            do {
                try await Task.sleep(for: .seconds(30), tolerance: .seconds(2))
            } catch {
                return
            }
            guard let self, !isProcessPlaying else { return }
            idleTask = nil
            suspendIO()
        }
    }

    /// Safe to call away from the main actor. Core Audio property reads are
    /// synchronous IPC and can take milliseconds even though they use no CPU.
    nonisolated var hasRunningOutput: Bool {
        // An armed IO can start and the process stop again between two polls.
        if hasRendered { return true }
        return switch processes {
        case let .only(ids): ids.contains { $0.readProcessIsRunningOutput() }
        case let .allBut(ids, speaker):
            ((try? AudioObjectID.readProcessList()) ?? []).contains { process in
                !ids.contains(process) && process.readSpeakersInUse().contains(speaker)
            }
        }
    }

    @MainActor
    func resumeAfterOutputStarted() {
        guard isSuspended else { return }
        isProcessPlaying = true
        resumeIO()
    }

    @MainActor
    func stopIdleLifecycle() {
        idleTask?.cancel()
        idleTask = nil
        if isSuspended { ProcessTapWakeMonitor.shared.unwatch(self) }
        isSuspended = false
        isArmed = false
    }

    @MainActor
    private func suspendIO() {
        guard !isSuspended, aggregateID.isValid, let procID else { return }
        do {
            try setTapMuteBehavior(.muted)
            do {
                try checked(AudioDeviceStop(aggregateID, procID), "suspend aggregate device")
            } catch {
                try? setTapMuteBehavior(.mutedWhenTapped)
                throw error
            }
            armIO()
            isSuspended = true
            healthTask?.cancel()
            ProcessTapWakeMonitor.shared.watch(self)
            let id = tapID
            Self.logger.debug("Suspended idle tap \(id)")
        } catch {
            Self.logger.error("Failed to suspend idle tap: \(error.localizedDescription)")
        }
    }

    /// If this fails, `resumeIO` starts the IO when the process plays, which costs the first moment.
    @MainActor
    private func armIO() {
        clearHasRendered()
        do {
            try checked(AudioDeviceStart(aggregateID, procID), "arm aggregate device")
            isArmed = true
        } catch {
            Self.logger.error("Failed to arm idle tap: \(error.localizedDescription)")
        }
    }

    /// The tap stays `.muted`: changing that while the IO runs makes Core Audio stop and restart it,
    /// which is heard as a click or a missing beginning.
    @MainActor
    private func resumeIO() {
        guard isSuspended, aggregateID.isValid, let procID else { return }
        idleTask?.cancel()
        idleTask = nil
        do {
            if !isArmed { try checked(AudioDeviceStart(aggregateID, procID), "resume aggregate device") }
            isArmed = false
            isSuspended = false
            // Silence from before the pause says nothing about the tap now. Counting it could replace
            // the tap in the middle of the first sound.
            health = TapHealth()
            watchHealth()
            ProcessTapWakeMonitor.shared.unwatch(self)
            let id = tapID
            Self.logger.debug("Resumed tap \(id)")
            onOutputResumed?()
        } catch {
            Self.logger.error("Failed to resume tap: \(error.localizedDescription)")
            // Destroying the tap would restore native audio at full volume;
            // stay silent and let MixerEngine build a replacement.
            holdSilent()
            onBroken?()
        }
    }

    @MainActor
    func holdSilent() {
        isHeld = true
        stopIdleLifecycle()
        healthTask?.cancel()
        do {
            try setTapMuteBehavior(.muted)
        } catch {
            Self.logger.error("Failed to hold tap silent: \(error.localizedDescription)")
        }
        if aggregateID.isValid, let procID {
            AudioDeviceStop(aggregateID, procID)
        }
    }

    @MainActor
    private func setTapMuteBehavior(_ behavior: CATapMuteBehavior) throws {
        guard tapID.isValid, let tapDescription, tapDescription.muteBehavior != behavior else { return }
        let previous = tapDescription.muteBehavior
        tapDescription.muteBehavior = behavior
        do {
            try tapID.writeObjectReference(kAudioTapPropertyDescription, value: tapDescription)
        } catch {
            tapDescription.muteBehavior = previous
            throw error
        }
    }
}
