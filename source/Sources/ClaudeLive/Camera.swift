import AVFoundation
import CoreImage

final class Camera: NSObject, AVCaptureVideoDataOutputSampleBufferDelegate {
    let session = AVCaptureSession()
    let frames = Frames(threshold: 12) // light and noise move a camera picture by a few shades

    func start() throws {
        let found = AVCaptureDevice.DiscoverySession(deviceTypes: [.external, .builtInWideAngleCamera, .continuityCamera], mediaType: .video, position: .unspecified).devices
        // A webcam comes before a nearby iPhone, which would otherwise wake up.
        guard let device = found.first(where: { !$0.isContinuityCamera }) ?? found.first else { throw AppError("No camera was found.") }
        session.beginConfiguration()
        defer { session.commitConfiguration() }
        session.inputs.forEach(session.removeInput)
        session.outputs.forEach(session.removeOutput)
        let input = try AVCaptureDeviceInput(device: device)
        let output = AVCaptureVideoDataOutput()
        output.alwaysDiscardsLateVideoFrames = true
        output.setSampleBufferDelegate(self, queue: frames.queue)
        guard session.canAddInput(input), session.canAddOutput(output) else { throw AppError("The camera can't be used right now.") }
        session.addInput(input)
        session.addOutput(output)
        frames.queue.async { [session] in session.startRunning() }
    }

    func stop() {
        frames.queue.async { [session] in session.stopRunning() }
        frames.clear()
    }

    func captureOutput(_ output: AVCaptureOutput, didOutput buffer: CMSampleBuffer, from connection: AVCaptureConnection) {
        if let pixels = CMSampleBufferGetImageBuffer(buffer) { frames.add(CIImage(cvPixelBuffer: pixels)) }
    }
}
