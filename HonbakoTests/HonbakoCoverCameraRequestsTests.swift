@testable import Honbako
import AVFoundation
import Testing

struct HonbakoCoverCameraRequestsTests {
    @Test("The cover camera runs at 15 frames a second when it can, to save the battery, else at the nearest supported rate")
    func coverFrameRate() {
        #expect(HonbakoCoverCamera.coverFrameRate(supported: 1...60) == 15)
        #expect(HonbakoCoverCamera.coverFrameRate(supported: 1...240) == 15)
        #expect(HonbakoCoverCamera.coverFrameRate(supported: 24...30) == 24)
        #expect(HonbakoCoverCamera.coverFrameRate(supported: 1...10) == 10)
        #expect(HonbakoCoverCamera.coverFrameRate(supported: 2.5...2.7) == nil)
    }

    @Test("Closing invalidates a start still queued behind capture configuration")
    func closeInvalidatesQueuedStart() {
        let requests = HonbakoCoverCameraRequests()
        let start = requests.issue(running: true)
        let close = requests.issue(running: false)
        #expect(!requests.isCurrent(start))
        #expect(requests.isCurrent(close))
        #expect(!requests.wantsRunning)
        #expect(requests.cancel(start) == nil)
        #expect(requests.isCurrent(close))
    }

    @Test("Canceling a pending camera start immediately withdraws its intent")
    func cancellationWithdrawsStart() throws {
        let requests = HonbakoCoverCameraRequests()
        let start = requests.issue(running: true)
        let stop = try #require(requests.cancel(start))
        #expect(!requests.wantsRunning)
        #expect(!requests.isCurrent(start))
        #expect(requests.isCurrent(stop))
    }

    @Test("A stale cancellation or queued stop cannot override a newer foreground start")
    func staleCancellationCannotStopNewReader() throws {
        let requests = HonbakoCoverCameraRequests()
        let oldStart = requests.issue(running: true)
        let oldStop = try #require(requests.cancel(oldStart))
        let newStart = requests.issue(running: true)
        #expect(requests.cancel(oldStart) == nil)
        #expect(!requests.isCurrent(oldStop))
        #expect(requests.isCurrent(newStart))
        #expect(requests.wantsRunning)
    }
}

struct HonbakoCoverCameraOutputTests {
    private final class FrameReceiver: NSObject, AVCaptureVideoDataOutputSampleBufferDelegate {}

    @Test("The camera's only output is a video data output without a sample-buffer delegate")
    func onlyDelegateFreeVideoOutput() {
        let output = HonbakoCoverCamera.makeOutput()
        #expect(output.sampleBufferDelegate == nil)
        #expect(output.alwaysDiscardsLateVideoFrames)
        #expect(HonbakoCoverCamera.isDisplayOnly([output]))
        #expect(HonbakoCoverCamera.isDisplayOnly([]))
        let camera = HonbakoCoverCamera()
        #expect(HonbakoCoverCamera.isDisplayOnly(camera.sessionOutputs))
    }

    @Test("Photo, movie-file and metadata outputs, and a video output with a delegate, are refused")
    func capturingOutputsRefused() {
        let video = HonbakoCoverCamera.makeOutput()
        #expect(!HonbakoCoverCamera.isDisplayOnly([video, AVCapturePhotoOutput()]))
        #expect(!HonbakoCoverCamera.isDisplayOnly([AVCaptureMovieFileOutput()]))
        #expect(!HonbakoCoverCamera.isDisplayOnly([AVCaptureMetadataOutput()]))

        let receiving = HonbakoCoverCamera.makeOutput()
        let receiver = FrameReceiver()
        receiving.setSampleBufferDelegate(receiver, queue: DispatchQueue(label: "cover-camera-test"))
        #expect(!HonbakoCoverCamera.isDisplayOnly([receiving]))
        #expect(HonbakoCoverCamera.isVideoOnly([]))
    }

    @Test("The format with the fewest pixels that is quick enough is chosen, or the quickest there is")
    func lowestFormat() {
        #expect(HonbakoCoverCamera.lowestFormatIndex([]) == nil)
        let formats: [(width: Int32, height: Int32, highestFrameRate: Float64, isBinned: Bool)] = [
            (1920, 1080, 240, true), (640, 480, 60, true), (192, 144, 10, true), (352, 288, 60, false), (352, 288, 30, true), (480, 360, 60, false)
        ]
        #expect(HonbakoCoverCamera.lowestFormatIndex(formats) == 4)
        #expect(HonbakoCoverCamera.lowestFormatIndex([(1920, 1080, 12, false), (192, 144, 5, false), (640, 480, 12, false)]) == 2)
    }
}
