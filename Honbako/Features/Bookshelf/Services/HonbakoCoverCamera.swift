@preconcurrency import AVFoundation
import Foundation

final class HonbakoCoverCamera: @unchecked Sendable {
    private let queue = DispatchQueue(label: "Honbako.CoverDisplay.Camera", qos: .userInitiated)
    private let session = AVCaptureSession()
    private let requests = HonbakoCoverCameraRequests()
    private let haptics = HonbakoCoverCameraHaptics()
    private var configured = false
    private var device: AVCaptureDevice?
    private var startObserver: NSObjectProtocol?
    private var errorObserver: NSObjectProtocol?
    private var onRuntimeError: (@Sendable () -> Void)?

    func setRuntimeErrorHandler(_ handler: @escaping @Sendable () -> Void) {
        queue.async { [self] in onRuntimeError = handler }
    }

    var sessionOutputs: [AVCaptureOutput] { queue.sync { session.outputs } }

    static func makeOutput() -> AVCaptureVideoDataOutput {
        let output = AVCaptureVideoDataOutput()
        output.alwaysDiscardsLateVideoFrames = true
        return output
    }

    static func isDisplayOnly(_ outputs: [AVCaptureOutput]) -> Bool {
        outputs.allSatisfy { output in
            guard type(of: output) == AVCaptureVideoDataOutput.self, let video = output as? AVCaptureVideoDataOutput else { return false }
            return video.sampleBufferDelegate == nil
        }
    }

    static func isVideoOnly(_ inputs: [AVCaptureInput]) -> Bool {
        inputs.allSatisfy { input in
            guard let device = (input as? AVCaptureDeviceInput)?.device else { return false }
            return device.hasMediaType(.video) && !device.hasMediaType(.audio)
        }
    }

    static func lowestFormatIndex(_ formats: [(width: Int32, height: Int32, highestFrameRate: Float64, isBinned: Bool)]) -> Int? {
        formats.indices.min { left, right in
            let a = formats[left], b = formats[right]
            let rateA = min(a.highestFrameRate, frameRate), rateB = min(b.highestFrameRate, frameRate)
            guard rateA == rateB else { return rateA > rateB }
            let sizeA = Int64(a.width) * Int64(a.height), sizeB = Int64(b.width) * Int64(b.height)
            return sizeA == sizeB ? a.isBinned && !b.isBinned : sizeA < sizeB
        }
    }

    nonisolated static let frameRate: Double = 15

    func setRunning(_ running: Bool) async -> String {
        guard !Task.isCancelled else { return "stopped" }
        let request = requests.issue(running: running)
        return await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                queue.async { [self] in
                    guard requests.isCurrent(request) else {
                        continuation.resume(returning: session.isRunning ? "running" : "stopped")
                        return
                    }
                    if !running {
                        if session.isRunning { session.stopRunning() }
                        haptics.restore()
                        continuation.resume(returning: "stopped")
                        return
                    }
                    guard configure() else {
                        continuation.resume(returning: "unavailable")
                        return
                    }
                    guard requests.isCurrent(request) else {
                        stopIfNoLongerWanted()
                        continuation.resume(returning: session.isRunning ? "running" : "stopped")
                        return
                    }
                    haptics.allow()
                    if !session.isRunning { session.startRunning() }
                    if !session.isRunning { haptics.restore() }
                    applyAfterStart()
                    stopIfNoLongerWanted()
                    continuation.resume(returning: session.isRunning ? "running" : "stopped")
                }
            }
        } onCancel: { [self] in
            guard let stop = requests.cancel(request) else { return }
            queue.async { [self] in
                guard requests.isCurrent(stop) else { return }
                stopIfNoLongerWanted()
            }
        }
    }

    private func stopIfNoLongerWanted() {
        if !requests.wantsRunning {
            if session.isRunning { session.stopRunning() }
            haptics.restore()
        }
    }

    private func configure() -> Bool {
        guard !configured else { return true }
        guard AVCaptureDevice.authorizationStatus(for: .video) == .authorized,
              let device = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .back),
              let input = try? AVCaptureDeviceInput(device: device) else { return false }
        session.beginConfiguration()
        defer { session.commitConfiguration() }
        session.automaticallyConfiguresApplicationAudioSession = false
        session.automaticallyConfiguresCaptureDeviceForWideColor = false
        if session.canSetSessionPreset(.low) { session.sessionPreset = .low }
        let output = Self.makeOutput()
        guard session.canAddInput(input), session.canAddOutput(output) else { return false }
        session.addInput(input)
        session.addOutput(output)
        guard Self.isDisplayOnly(session.outputs), Self.isVideoOnly(session.inputs) else {
            for output in session.outputs { session.removeOutput(output) }
            for input in session.inputs { session.removeInput(input) }
            return false
        }
        Self.useLowestFormat(device)
        Self.darken(device)
        self.device = device
        observeStarts()
        configured = true
        return true
    }

    private static func useLowestFormat(_ device: AVCaptureDevice) {
        let formats = device.formats
        let candidates = formats.map { format in
            let size = CMVideoFormatDescriptionGetDimensions(format.formatDescription)
            let highest = format.videoSupportedFrameRateRanges.map(\.maxFrameRate).max() ?? 0
            return (width: size.width, height: size.height, highestFrameRate: highest, isBinned: format.isVideoBinned)
        }
        guard let index = lowestFormatIndex(candidates) else { return }
        let format = formats[index]
        do {
            try device.lockForConfiguration()
        } catch {
            AppLog.problem("Could not lock the cover camera to pick its format: \(error)")
            return
        }
        defer { device.unlockForConfiguration() }
        device.activeFormat = format
        device.automaticallyAdjustsVideoHDREnabled = false
        if format.isVideoHDRSupported, device.isVideoHDREnabled { device.isVideoHDREnabled = false }
        if device.isGeometricDistortionCorrectionSupported { device.isGeometricDistortionCorrectionEnabled = false }
        if let range = format.videoSupportedFrameRateRanges.max(by: { $0.maxFrameRate < $1.maxFrameRate }),
           let rate = Self.coverFrameRate(supported: range.minFrameRate...range.maxFrameRate) {
            let duration = CMTime(value: 1, timescale: CMTimeScale(rate))
            device.activeVideoMinFrameDuration = duration
            device.activeVideoMaxFrameDuration = duration
        }
    }

    nonisolated static func coverFrameRate(supported: ClosedRange<Double>) -> Int? {
        let low = Int(supported.lowerBound.rounded(.up)), high = Int(supported.upperBound.rounded(.down))
        guard low <= high else { return nil }
        return min(max(Int(frameRate), low), high)
    }

    private static func darken(_ device: AVCaptureDevice) {
        do {
            try device.lockForConfiguration()
        } catch {
            AppLog.problem("Could not lock the cover camera to darken it: \(error)")
            return
        }
        defer { device.unlockForConfiguration() }
        let format = device.activeFormat
        if device.isExposureModeSupported(.custom) {
            device.setExposureModeCustom(duration: format.minExposureDuration, iso: format.minISO, completionHandler: nil)
        }
        if device.isFocusModeSupported(.locked) { device.focusMode = .locked }
        if device.isWhiteBalanceModeSupported(.locked) { device.whiteBalanceMode = .locked }
    }

    private func observeStarts() {
        guard startObserver == nil else { return }
        errorObserver = NotificationCenter.default.addObserver(
            forName: AVCaptureSession.runtimeErrorNotification, object: session, queue: nil
        ) { [weak self] notification in
            let error = notification.userInfo?[AVCaptureSessionErrorKey] as? AVError
            AppLog.problem("The cover camera stopped: \(String(describing: error))")
            guard let self else { return }
            self.queue.async { [self] in
                guard self.requests.wantsRunning, !self.session.isRunning else { return }
                self.onRuntimeError?()
            }
        }
        startObserver = NotificationCenter.default.addObserver(
            forName: AVCaptureSession.didStartRunningNotification, object: session, queue: nil
        ) { [weak self] _ in
            guard let self else { return }
            self.queue.async { [self] in
                if let device = self.device { Self.darken(device) }
            }
        }
    }

    private func applyAfterStart() {
        if session.isRunning, let device { Self.darken(device) }
    }

    deinit {
        if let startObserver { NotificationCenter.default.removeObserver(startObserver) }
        if let errorObserver { NotificationCenter.default.removeObserver(errorObserver) }
        let session = session
        let haptics = haptics
        queue.async {
            if session.isRunning { session.stopRunning() }
            haptics.restore()
        }
    }
}
