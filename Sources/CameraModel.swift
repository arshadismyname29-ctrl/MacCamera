@preconcurrency import AVFoundation
import AppKit
import Photos
import SwiftUI

enum Mode: String, CaseIterable, Identifiable {
    case video = "VIDEO", photo = "PHOTO", portrait = "PORTRAIT"
    var id: String { rawValue }
}

func savePhoto(_ image: CIImage, to url: URL) throws {
    try ciContext.writeJPEGRepresentation(of: image, to: url, colorSpace: sRGB,
        options: [CIImageRepresentationOption(rawValue: kCGImageDestinationLossyCompressionQuality as String): 0.95])
}

/// Owns the camera session. Everything here except `init` runs on `queue`.
final class Engine: NSObject, @unchecked Sendable, AVCaptureVideoDataOutputSampleBufferDelegate, AVCaptureAudioDataOutputSampleBufferDelegate {
    let queue = DispatchQueue(label: "camera.engine", qos: .userInteractive)
    let session = AVCaptureSession()
    private let videoOut = AVCaptureVideoDataOutput()
    private let audioOut = AVCaptureAudioDataOutput()
    private let processor = Processor()
    private var lastBuffer: CVPixelBuffer?
    private(set) var recorder: Recorder?
    private var pendingURL: URL?
    private var demoTimer: DispatchSourceTimer?
    var settings = FrameSettings()

    var onFrame: ((CIImage, Bool) -> Void)?
    var onRecordFailure: ((String) -> Void)?

    func configure(camera: AVCaptureDevice?, mic: AVCaptureDevice?) throws {
        session.beginConfiguration()
        defer { session.commitConfiguration() }
        session.inputs.forEach(session.removeInput)
        if session.canSetSessionPreset(.high) { session.sessionPreset = .high }
        if let camera {
            let input = try AVCaptureDeviceInput(device: camera)
            if session.canAddInput(input) { session.addInput(input) }
        } else { lastBuffer = nil }
        if !session.outputs.contains(videoOut), session.canAddOutput(videoOut) {
            videoOut.videoSettings = [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA]
            videoOut.alwaysDiscardsLateVideoFrames = true
            videoOut.setSampleBufferDelegate(self, queue: queue)
            session.addOutput(videoOut)
        }
        if let mic {
            // A microphone problem must not stop the camera from working.
            if let input = try? AVCaptureDeviceInput(device: mic), session.canAddInput(input) { session.addInput(input) }
            if !session.outputs.contains(audioOut), session.canAddOutput(audioOut) {
                audioOut.setSampleBufferDelegate(self, queue: queue)
                session.addOutput(audioOut)
            }
        } else if session.outputs.contains(audioOut) { session.removeOutput(audioOut) }
    }

    func startDemo() {
        var n = 0
        let t = DispatchSource.makeTimerSource(queue: queue)
        t.schedule(deadline: .now(), repeating: 1.0 / 30)
        t.setEventHandler { [weak self] in
            n += 1
            self?.handle(DemoSource.frame(n), CMClockGetTime(CMClockGetHostTimeClock()))
        }
        t.resume()
        demoTimer = t
    }

    func captureOutput(_ output: AVCaptureOutput, didOutput sample: CMSampleBuffer, from connection: AVCaptureConnection) {
        if output === audioOut { recorder?.appendAudio(sample); return }
        guard let pb = CMSampleBufferGetImageBuffer(sample) else { return }
        handle(pb, CMSampleBufferGetPresentationTimeStamp(sample))
    }

    private func handle(_ pb: CVPixelBuffer, _ time: CMTime) {
        lastBuffer = pb
        let s = settings
        let img = processor.process(pb, s)
        if let url = pendingURL {
            pendingURL = nil
            let hasAudio = session.outputs.contains(audioOut) && !(audioOut.connections.isEmpty)
            let a = hasAudio ? audioOut.recommendedAudioSettingsForAssetWriter(writingTo: .mp4) : nil
            do { recorder = try Recorder(url: url, size: img.extent.size, audioSettings: a) }
            catch { onRecordFailure?(error.localizedDescription) }
        }
        if let r = recorder {
            r.append(s.saveMirrored ? Processor.mirrored(img) : img, at: time)
            if r.failed {
                recorder = nil
                r.finish { [weak self] _, e in self?.onRecordFailure?(e?.localizedDescription ?? "Unknown error") }
            }
        }
        onFrame?(s.mirrorPreview ? Processor.mirrored(img) : img, s.portrait && !processor.personFound)
    }

    func startRecording(to url: URL) { pendingURL = url }

    func stopRecording(_ done: @escaping (URL?, Error?) -> Void) {
        pendingURL = nil
        guard let r = recorder else { done(nil, nil); return }
        recorder = nil
        r.finish(done)
    }

    func takePhoto(to url: URL) throws {
        guard let pb = lastBuffer else { throw NSError(domain: "Camera", code: 1, userInfo: [NSLocalizedDescriptionKey: "No picture from the camera yet."]) }
        let img = processor.process(pb, settings, still: true)
        try savePhoto(settings.saveMirrored ? Processor.mirrored(img) : img, to: url)
    }

    /// Small samples for the filter strip.
    func lookThumbnails() -> [Look: CGImage] {
        guard let pb = lastBuffer else { return [:] }
        var s = FrameSettings(); s.aspect = .square
        var base = processor.process(pb, s)
        let k = 132 / base.extent.width
        base = base.transformed(by: CGAffineTransform(scaleX: k, y: k))
        if settings.mirrorPreview { base = Processor.mirrored(base) }
        guard let small = ciContext.createCGImage(base, from: CGRect(x: 0, y: 0, width: 132, height: 132)) else { return [:] }
        let ci = CIImage(cgImage: small)
        return Dictionary(uniqueKeysWithValues: Look.allCases.compactMap { l in
            ciContext.createCGImage(l.apply(ci), from: ci.extent).map { (l, $0) }
        })
    }
}

@MainActor
final class CameraModel: ObservableObject {
    static let shared = CameraModel()
    let demo = CommandLine.arguments.contains("--demo")
    let engine = Engine()
    let preview = PreviewView()
    /// Demo mode saves to a temporary folder, never to Pictures.
    let folder = CommandLine.arguments.contains("--demo")
        ? FileManager.default.temporaryDirectory.appendingPathComponent("CameraDemo")
        : FileManager.default.urls(for: .picturesDirectory, in: .userDomainMask)[0].appendingPathComponent("Camera")
    private let store = UserDefaults.standard

    @Published var mode: Mode = .photo { didSet { push(); if (mode == .video) != (oldValue == .video) { Task { await modeNeedsMic() } } } }
    @Published var zoom: CGFloat = 1 { didSet { push() } }
    @Published var look: Look = .original { didSet { push() } }
    @Published var exposure = 0.0 { didSet { push() } }
    @Published var aspect: Aspect { didSet { push(); store.set(aspect.rawValue, forKey: "aspect") } }
    @Published var mirrorPreview: Bool { didSet { push(); store.set(mirrorPreview, forKey: "mirrorPreview") } }
    @Published var saveMirrored: Bool { didSet { push(); store.set(saveMirrored, forKey: "saveMirrored") } }
    @Published var grid: Bool { didSet { store.set(grid, forKey: "grid") } }
    @Published var flash: Bool { didSet { store.set(flash, forKey: "flash") } }
    @Published var addToPhotos: Bool { didSet { store.set(addToPhotos, forKey: "addToPhotos") } }
    @Published var timer = 0
    @Published var showLooks = false
    @Published var showGallery = false
    @Published var galleryIndex = 0
    var pinchStart: CGFloat?
    var keys: Any?

    @Published var cameras: [AVCaptureDevice] = []
    @Published var mics: [AVCaptureDevice] = []
    @Published var cameraID: String?
    @Published var micID: String?          // nil = system default, "off" = no sound
    @Published var denied = false
    @Published var micDenied = false
    @Published var frameSize = CGSize(width: 16, height: 9)
    @Published var countdown: Int?
    @Published var recordingSince: Date?
    @Published var blink = false
    @Published var noPerson = false
    @Published var message: String?
    @Published var shots: [URL] = []
    @Published var thumb: NSImage?
    @Published var lookThumbs: [Look: CGImage] = [:]

    private var countdownTask: Task<Void, Never>?
    private var messageTask: Task<Void, Never>?
    private var capturing = false
    private var stopping = false
    private let shutterSound = NSSound(contentsOfFile: "/System/Library/Components/CoreAudio.component/Contents/SharedSupport/SystemSounds/system/Grab.aif", byReference: true)

    private init() {
        aspect = Aspect(rawValue: store.string(forKey: "aspect") ?? "") ?? .full
        mirrorPreview = store.object(forKey: "mirrorPreview") as? Bool ?? true
        saveMirrored = store.bool(forKey: "saveMirrored")
        grid = store.bool(forKey: "grid")
        flash = store.bool(forKey: "flash")
        addToPhotos = store.object(forKey: "addToPhotos") as? Bool ?? true
        cameraID = store.string(forKey: "cameraID")
        micID = store.string(forKey: "micID")
        engine.onFrame = { [weak self] img, noPerson in
            DispatchQueue.main.async {
                guard let self else { return }
                self.preview.show(img)
                if self.frameSize != img.extent.size { self.frameSize = img.extent.size }
                if self.noPerson != noPerson { self.noPerson = noPerson }
            }
        }
        engine.onRecordFailure = { [weak self] m in
            DispatchQueue.main.async { self?.recordingSince = nil; self?.say("Recording stopped: \(m)") }
        }
    }

    var recording: Bool { recordingSince != nil }

    func start() async {
        push()
        refreshShots()
        if demo { engine.queue.async { [engine] in engine.startDemo() }; return }
        for n in [AVCaptureDevice.wasConnectedNotification, AVCaptureDevice.wasDisconnectedNotification] {
            NotificationCenter.default.addObserver(forName: n, object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor in self?.devicesChanged() }
            }
        }
        NotificationCenter.default.addObserver(forName: AVCaptureSession.runtimeErrorNotification, object: engine.session, queue: .main) { [weak self] n in
            let e = n.userInfo?[AVCaptureSessionErrorKey] as? Error
            Task { @MainActor in self?.say("Camera problem: \(e?.localizedDescription ?? "unknown")") }
        }
        guard await AVCaptureDevice.requestAccess(for: .video) else { denied = true; return }
        findDevices()
        reconfigure()
    }

    private func findDevices() {
        cameras = AVCaptureDevice.DiscoverySession(deviceTypes: [.builtInWideAngleCamera, .external, .continuityCamera, .deskViewCamera],
                                                   mediaType: .video, position: .unspecified).devices
        mics = AVCaptureDevice.DiscoverySession(deviceTypes: [.microphone], mediaType: .audio, position: .unspecified).devices
    }

    private func devicesChanged() {
        let before = activeCamera?.uniqueID, micBefore = activeMic?.uniqueID
        findDevices()
        guard activeCamera?.uniqueID != before || activeMic?.uniqueID != micBefore else { return }
        if recording { stopRecording() }
        reconfigure()
    }

    var activeCamera: AVCaptureDevice? { cameras.first { $0.uniqueID == cameraID } ?? cameras.first }
    var activeMic: AVCaptureDevice? {
        guard mode == .video, micID != "off", AVCaptureDevice.authorizationStatus(for: .audio) == .authorized else { return nil }
        return mics.first { $0.uniqueID == micID } ?? AVCaptureDevice.default(for: .audio)
    }

    func choose(camera: AVCaptureDevice) {
        cameraID = camera.uniqueID; store.set(cameraID, forKey: "cameraID"); reconfigure()
    }
    func choose(mic: String?) {
        micID = mic; store.set(mic, forKey: "micID"); reconfigure()
    }

    private func modeNeedsMic() async {
        guard !demo, !denied else { return }
        if mode == .video { micDenied = !(await AVCaptureDevice.requestAccess(for: .audio)); findDevices() }
        reconfigure()
    }

    private func reconfigure() {
        guard !demo else { return }
        let cam = activeCamera, mic = activeMic
        engine.queue.async { [engine, weak self] in
            do {
                try engine.configure(camera: cam, mic: mic)
                if !engine.session.isRunning { engine.session.startRunning() }
            } catch { DispatchQueue.main.async { self?.say(error.localizedDescription) } }
        }
    }

    private func push() {
        let s = FrameSettings(zoom: zoom, aspect: aspect, look: look, exposure: exposure, portrait: mode == .portrait,
                              mirrorPreview: mirrorPreview, saveMirrored: saveMirrored)
        engine.queue.async { [engine] in engine.settings = s }
    }

    func say(_ m: String) {
        message = m
        messageTask?.cancel()
        messageTask = Task { try? await Task.sleep(for: .seconds(4)); if !Task.isCancelled { message = nil } }
    }

    func setZoom(_ z: CGFloat) { zoom = min(max(z, 1), 5) }

    // MARK: Shutter

    func shutter() {
        if recording { stopRecording(); return }
        if countdownTask != nil { cancelCountdown(); return }
        guard !capturing, !stopping, !denied, demo || activeCamera != nil else { return }
        guard timer > 0 else { fire(); return }
        countdownTask = Task {
            for n in stride(from: timer, to: 0, by: -1) {
                countdown = n
                if n <= 3 { NSSound(named: "Tink")?.play() }
                try? await Task.sleep(for: .seconds(1))
                if Task.isCancelled { return }
            }
            countdown = nil; countdownTask = nil
            fire()
        }
    }

    func cancelCountdown() { countdownTask?.cancel(); countdownTask = nil; countdown = nil }

    private func newURL(_ ext: String) -> URL? {
        do { try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true) }
        catch { say("Can't create \(folder.path)"); return nil }
        let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX"); f.dateFormat = "yyyy-MM-dd HH.mm.ss.SSS"
        return folder.appendingPathComponent("\(ext == "mp4" ? "Video" : "Photo") \(f.string(from: Date())).\(ext)")
    }

    private func fire() {
        if mode == .video {
            guard let url = newURL("mp4") else { return }
            recordingSince = Date()
            engine.queue.async { [engine] in engine.startRecording(to: url) }
        } else { Task { await photo() } }
    }

    private func photo() async {
        guard let url = newURL("jpg") else { return }
        capturing = true
        defer { capturing = false }
        var light: NSWindow?
        if flash, let screen = preview.window?.screen ?? NSScreen.main {
            let w = NSWindow(contentRect: screen.frame, styleMask: .borderless, backing: .buffered, defer: false)
            w.isReleasedWhenClosed = false
            w.backgroundColor = .white; w.level = .screenSaver; w.orderFrontRegardless()
            light = w
            try? await Task.sleep(for: .milliseconds(650))   // lets the camera adjust to the light
        }
        shutterSound?.stop(); shutterSound?.play()
        blink = true
        let error: Error? = await withCheckedContinuation { c in
            engine.queue.async { [engine] in
                do { try engine.takePhoto(to: url); c.resume(returning: nil) } catch { c.resume(returning: error) }
            }
        }
        light?.close()
        withAnimation(.easeOut(duration: 0.25)) { blink = false }
        if let error { say("Photo not saved: \(error.localizedDescription)") } else { refreshShots(); await sendToPhotos(url) }
    }

    func stopRecording(then: (() -> Void)? = nil) {
        recordingSince = nil
        stopping = true
        engine.queue.async { [engine, weak self] in
            engine.stopRecording { url, error in
                DispatchQueue.main.async {
                    self?.stopping = false
                    if let error { self?.say("Video not saved: \(error.localizedDescription)") }
                    else if url == nil { self?.say("Too short, nothing was recorded.") }
                    else if let url { Task { await self?.sendToPhotos(url) } }
                    self?.refreshShots()
                    then?()
                }
            }
        }
    }

    // MARK: Library

    /// Puts a copy in the Photos app. The file in `folder` stays, so nothing is lost if this fails.
    private func sendToPhotos(_ url: URL) async {
        guard addToPhotos, !demo else { return }
        let access = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
        guard access == .authorized || access == .limited else {
            say("Saved in Pictures only. Allow Camera under Privacy & Security > Photos."); return
        }
        do { try await Self.addAsset(url) }
        catch { say("Saved in Pictures, but not added to Photos: \(error.localizedDescription)") }
    }

    // Photos runs the change block on its own queue, so this must not belong to the main actor.
    nonisolated private static func addAsset(_ url: URL) async throws {
        try await PHPhotoLibrary.shared().performChanges {
            let r = PHAssetCreationRequest.forAsset()
            r.addResource(with: url.pathExtension == "mp4" ? .video : .photo, fileURL: url, options: nil)
        }
    }

    func refreshShots() {
        let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.creationDateKey])) ?? []
        func date(_ u: URL) -> Date { (try? u.resourceValues(forKeys: [.creationDateKey]).creationDate) ?? .distantPast }
        shots = files.filter { ["jpg", "mp4"].contains($0.pathExtension.lowercased()) }
            .map { ($0, date($0)) }.sorted { $0.1 > $1.1 }.map(\.0)
        guard let first = shots.first else { thumb = nil; return }
        Task.detached {
            let img = Self.thumbnail(first)
            await MainActor.run { self.thumb = img }
        }
    }

    nonisolated static func thumbnail(_ url: URL) -> NSImage? {
        if url.pathExtension == "mp4" {
            let g = AVAssetImageGenerator(asset: AVURLAsset(url: url))
            g.appliesPreferredTrackTransform = true
            g.maximumSize = CGSize(width: 200, height: 200)
            return (try? g.copyCGImage(at: .zero, actualTime: nil)).map { NSImage(cgImage: $0, size: .zero) }
        }
        guard let s = CGImageSourceCreateWithURL(url as CFURL, nil), let c = CGImageSourceCreateThumbnailAtIndex(s, 0, [
            kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceThumbnailMaxPixelSize: 200] as CFDictionary) else { return nil }
        return NSImage(cgImage: c, size: .zero)
    }

    func trash(_ url: URL) {
        do { try FileManager.default.trashItem(at: url, resultingItemURL: nil) } catch { say(error.localizedDescription) }
        refreshShots()
    }

    func updateLookThumbs() {
        engine.queue.async { [engine, weak self] in
            let t = engine.lookThumbnails()
            DispatchQueue.main.async { self?.lookThumbs = t }
        }
    }
}
