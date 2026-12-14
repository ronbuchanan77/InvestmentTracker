// Demo Recorder: records one app's windows, inside a rectangle of the main display, to a 1920×1080 H.264 movie with
// the window placed on a soft backdrop with a shadow. Started by Investment Tracker's recorded demo tour
// (DemoTour.swift), which passes:
//   --pid <app to record> --out <movie.mp4> --control <folder> --rect x,y,w,h (display points, top-left) --scale 2
// It writes <folder>/started (the first frame's host time, or an error message), records until <folder>/stop
// appears, then saves the movie and writes <folder>/done. Kept apart from the app, and built once by
// scripts/record-demo.sh, so macOS's screen-recording permission isn't lost on every rebuild of the app.
import AppKit
import AVFoundation
import CoreImage
import ScreenCaptureKit

final class Recorder: NSObject, SCStreamOutput, @unchecked Sendable {
    let pid: pid_t, output: URL, control: URL, rect: CGRect, scale: CGFloat
    let outSize = CGSize(width: 1920, height: 1080)
    let queue = DispatchQueue(label: "recorder")
    let ci = CIContext()
    var stream: SCStream?
    var writer: AVAssetWriter?
    var input: AVAssetWriterInput?
    var adaptor: AVAssetWriterInputPixelBufferAdaptor?
    var startTime: CMTime?
    var lastFrame: CVPixelBuffer?
    lazy var backdrop: CIImage = {
        CIFilter(name: "CILinearGradient", parameters: [
            "inputPoint0": CIVector(x: 0, y: outSize.height), "inputPoint1": CIVector(x: outSize.width, y: 0),
            "inputColor0": CIColor(red: 0.05, green: 0.30, blue: 0.38), "inputColor1": CIColor(red: 0.09, green: 0.13, blue: 0.24),
        ])!.outputImage!.cropped(to: CGRect(origin: .zero, size: outSize))
    }()

    init(pid: pid_t, output: URL, control: URL, rect: CGRect, scale: CGFloat) {
        self.pid = pid; self.output = output; self.control = control; self.rect = rect; self.scale = scale
    }

    func file(_ name: String) -> URL { control.appendingPathComponent(name) }

    func run() async {
        do {
            try await start()
            for _ in 0..<200 where queue.sync(execute: { startTime == nil }) { try? await Task.sleep(for: .milliseconds(20)) }
            let t = queue.sync { startTime?.seconds ?? CACurrentMediaTime() }
            try String(t).write(to: file("started"), atomically: true, encoding: .utf8)
            while !FileManager.default.fileExists(atPath: file("stop").path) { try? await Task.sleep(for: .milliseconds(30)) }
            await stop()
            try? Data().write(to: file("done"))
        } catch {
            try? "recording failed: \(error.localizedDescription)".write(to: file("started"), atomically: true, encoding: .utf8)
        }
        exit(0)
    }

    func start() async throws {
        let content = try await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: true)
        guard let display = content.displays.first(where: { $0.displayID == CGMainDisplayID() }) ?? content.displays.first,
              let app = content.applications.first(where: { $0.processID == pid }) else {
            throw NSError(domain: "Recorder", code: 1, userInfo: [NSLocalizedDescriptionKey: "The app to record wasn't found."])
        }
        let cfg = SCStreamConfiguration()
        cfg.sourceRect = rect
        cfg.width = Int(rect.width * scale)
        cfg.height = Int(rect.height * scale)
        cfg.pixelFormat = kCVPixelFormatType_32BGRA
        cfg.backgroundColor = .clear
        cfg.showsCursor = true
        cfg.minimumFrameInterval = CMTime(value: 1, timescale: 60)
        cfg.queueDepth = 8

        try? FileManager.default.removeItem(at: output)
        let w = try AVAssetWriter(outputURL: output, fileType: .mp4)
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264,
            AVVideoWidthKey: Int(outSize.width), AVVideoHeightKey: Int(outSize.height),
            AVVideoCompressionPropertiesKey: [AVVideoAverageBitRateKey: 14_000_000, AVVideoProfileLevelKey: AVVideoProfileLevelH264HighAutoLevel],
        ])
        input.expectsMediaDataInRealTime = true
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey as String: Int(outSize.width), kCVPixelBufferHeightKey as String: Int(outSize.height),
        ])
        w.add(input)
        guard w.startWriting() else { throw w.error ?? NSError(domain: "Recorder", code: 2) }
        writer = w; self.input = input; self.adaptor = adaptor

        let s = SCStream(filter: SCContentFilter(display: display, including: [app], exceptingWindows: []), configuration: cfg, delegate: nil)
        try s.addStreamOutput(self, type: .screen, sampleHandlerQueue: queue)
        try await s.startCapture()
        stream = s
    }

    func stop() async {
        try? await stream?.stopCapture()
        let end = CMClockGetTime(CMClockGetHostTimeClock())
        await withCheckedContinuation { (done: CheckedContinuation<Void, Never>) in
            queue.async { [self] in
                if let last = lastFrame, input?.isReadyForMoreMediaData == true { adaptor?.append(last, withPresentationTime: end) }
                input?.markAsFinished()
                writer?.finishWriting { done.resume() }
            }
        }
    }

    func stream(_ stream: SCStream, didOutputSampleBuffer sample: CMSampleBuffer, of type: SCStreamOutputType) {
        guard type == .screen, let pb = sample.imageBuffer,
              let info = (CMSampleBufferGetSampleAttachmentsArray(sample, createIfNecessary: false) as? [[SCStreamFrameInfo: Any]])?.first,
              (info[.status] as? Int).flatMap(SCFrameStatus.init(rawValue:)) == .complete,
              let writer, let input, let adaptor, let pool = adaptor.pixelBufferPool else { return }
        let pts = sample.presentationTimeStamp
        if startTime == nil { startTime = pts; writer.startSession(atSourceTime: pts) }
        guard input.isReadyForMoreMediaData else { return }
        var out: CVPixelBuffer?
        CVPixelBufferPoolCreatePixelBuffer(nil, pool, &out)
        guard let out else { return }
        ci.render(compose(CIImage(cvPixelBuffer: pb)), to: out)
        adaptor.append(out, withPresentationTime: pts)
        lastFrame = out
    }

    /// The window, scaled to fit with a margin, over the backdrop with a soft shadow.
    func compose(_ frame: CIImage) -> CIImage {
        let e = frame.extent
        let s = min((outSize.width - 120) / e.width, (outSize.height - 90) / e.height)
        let placed = frame.transformed(by: CGAffineTransform(scaleX: s, y: s))
        let moved = placed.transformed(by: CGAffineTransform(translationX: (outSize.width - placed.extent.width) / 2 - placed.extent.minX,
                                                             y: (outSize.height - placed.extent.height) / 2 - placed.extent.minY))
        let zero = CIVector(x: 0, y: 0, z: 0, w: 0)
        let shadow = moved
            .applyingFilter("CIColorMatrix", parameters: ["inputRVector": zero, "inputGVector": zero, "inputBVector": zero,
                                                          "inputAVector": CIVector(x: 0, y: 0, z: 0, w: 0.45)])
            .applyingGaussianBlur(sigma: 18)
            .transformed(by: CGAffineTransform(translationX: 0, y: -10))
        return moved.composited(over: shadow.composited(over: backdrop)).cropped(to: CGRect(origin: .zero, size: outSize))
    }
}

func arg(_ name: String) -> String? {
    let a = CommandLine.arguments
    guard let i = a.firstIndex(of: name), i + 1 < a.count else { return nil }
    return a[i + 1]
}

guard let pid = arg("--pid").flatMap(Int32.init), let out = arg("--out"), let control = arg("--control"),
      let r = arg("--rect")?.split(separator: ",").compactMap({ Double($0) }), r.count == 4 else {
    FileHandle.standardError.write(Data("usage: --pid N --out movie.mp4 --control dir --rect x,y,w,h [--scale 2]\n".utf8))
    exit(2)
}
let recorder = Recorder(pid: pid, output: URL(fileURLWithPath: out), control: URL(fileURLWithPath: control),
                        rect: CGRect(x: r[0], y: r[1], width: r[2], height: r[3]), scale: CGFloat(arg("--scale").flatMap(Double.init) ?? 2))
NSApplication.shared.setActivationPolicy(.accessory)
Task { await recorder.run() }
NSApplication.shared.run()
