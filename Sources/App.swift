import AVFoundation
import Combine
import SwiftUI

@main
enum Main {
    static func main() {
        let a = CommandLine.arguments
        if a.count > 2, a[1] == "--selftest" { runSelfTest(URL(fileURLWithPath: a[2])) }
        CameraApp.main()
    }
}

struct CameraApp: App {
    @NSApplicationDelegateAdaptor(Delegate.self) var delegate
    var body: some Scene {
        Window("Camera", id: "main") {
            ContentView(m: .shared).frame(minWidth: 680, minHeight: 600).preferredColorScheme(.dark)
        }
        .defaultSize(width: 980, height: 800)
        .windowStyle(.hiddenTitleBar)
    }
}

final class Delegate: NSObject, NSApplicationDelegate {
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        // Finish the file first so quitting never loses a video.
        guard CameraModel.shared.recording else { return .terminateNow }
        CameraModel.shared.stopRecording { NSApp.reply(toApplicationShouldTerminate: true) }
        return .terminateLater
    }
}

struct ContentView: View {
    @ObservedObject var m: CameraModel
    private let thumbTick = Timer.publish(every: 1, on: .main, in: .common).autoconnect()

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            VStack(spacing: 0) {
                topBar
                viewfinder.frame(maxWidth: .infinity, maxHeight: .infinity).padding(.horizontal, 12)
                if m.showLooks { looks.transition(.move(edge: .bottom).combined(with: .opacity)) }
                bottomBar
            }
            if m.showGallery { Gallery(m: m, index: $m.galleryIndex) }
        }
        .ignoresSafeArea()
        .task { await m.start() }
        .onAppear { if m.keys == nil { m.keys = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { key($0) ? nil : $0 } } }
        .onReceive(thumbTick) { _ in if m.showLooks { m.updateLookThumbs() } }
    }

    private func key(_ e: NSEvent) -> Bool {
        guard e.modifierFlags.intersection([.command, .control, .option]).isEmpty else { return false }
        if m.showGallery {
            switch e.keyCode {
            case 53: m.showGallery = false
            case 123: if m.galleryIndex > 0 { m.galleryIndex -= 1 }
            case 124: if m.galleryIndex < m.shots.count - 1 { m.galleryIndex += 1 }
            default: return false
            }
            return true
        }
        if e.keyCode == 53, m.countdown != nil { m.cancelCountdown(); return true }
        switch e.charactersIgnoringModifiers?.lowercased() {
        case " ": if !e.isARepeat { m.shutter() }
        case "g": m.grid.toggle()
        case "f": toggleLooks()
        case "t": cycleTimer()
        case "m": m.mirrorPreview.toggle()
        case "=", "+": m.setZoom(m.zoom + 0.25)
        case "-": m.setZoom(m.zoom - 0.25)
        case "1" where !busy: m.mode = .video
        case "2" where !busy: m.mode = .photo
        case "3" where !busy: m.mode = .portrait
        default: return false
        }
        return true
    }

    private var busy: Bool { m.recording || m.countdown != nil }
    private func cycleTimer() { if !busy { m.timer = m.timer == 0 ? 3 : m.timer == 3 ? 10 : 0 } }
    private func toggleLooks() {
        withAnimation(.snappy(duration: 0.25)) { m.showLooks.toggle() }
        if m.showLooks { m.updateLookThumbs() }
    }

    // MARK: Top

    private var topBar: some View {
        ZStack {
            HStack(spacing: 20) {
                Spacer()
                if m.mode != .video {
                    icon(m.flash ? "bolt.fill" : "bolt.slash", m.flash, "Screen flash") { m.flash.toggle() }
                }
                Button(action: cycleTimer) {
                    HStack(spacing: 3) {
                        Image(systemName: "timer")
                        if m.timer > 0 { Text("\(m.timer)s").font(.system(size: 12, weight: .semibold)) }
                    }.foregroundStyle(m.timer > 0 ? .yellow : .white).frame(height: 30).contentShape(Rectangle())
                }.buttonStyle(.plain).help("Timer (T)").accessibilityLabel("Timer")
                icon("grid", m.grid, "Grid (G)") { m.grid.toggle() }
                Menu {
                    Picker("Shape", selection: $m.aspect) {
                        ForEach(Aspect.allCases) { Text($0 == .vertical ? "9:16 (Reels)" : $0.rawValue).tag($0) }
                    }.pickerStyle(.inline)
                } label: { Text(m.aspect.rawValue).font(.system(size: 13, weight: .semibold)) }
                    .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().help("Picture shape")
                settings
            }
            .font(.system(size: 16, weight: .medium)).disabled(busy).opacity(busy ? 0.35 : 1)
            .padding(.leading, 90).padding(.trailing, 20)
            if let since = m.recordingSince {
                TimelineView(.periodic(from: since, by: 0.5)) { t in
                    let s = max(0, Int(t.date.timeIntervalSince(since)))
                    Text(String(format: "%02d:%02d:%02d", s / 3600, s / 60 % 60, s % 60))
                        .font(.system(size: 15, weight: .semibold)).monospacedDigit()
                        .padding(.horizontal, 10).padding(.vertical, 4).background(.red, in: RoundedRectangle(cornerRadius: 6))
                }
            }
        }
        .foregroundStyle(.white).frame(height: 48)
    }

    private func icon(_ name: String, _ on: Bool, _ help: String, _ go: @escaping () -> Void) -> some View {
        Button(action: go) {
            Image(systemName: name).foregroundStyle(on ? .yellow : .white).frame(width: 30, height: 30).contentShape(Rectangle())
        }.buttonStyle(.plain).help(help).accessibilityLabel(help)
    }

    private var settings: some View {
        Menu {
            Section("Camera") {
                ForEach(m.cameras, id: \.uniqueID) { c in
                    Toggle(c.localizedName, isOn: Binding(get: { m.activeCamera?.uniqueID == c.uniqueID }, set: { _ in m.choose(camera: c) }))
                }
            }
            Section("Microphone (video)") {
                Toggle("System default", isOn: Binding(get: { m.micID == nil }, set: { _ in m.choose(mic: nil) }))
                ForEach(m.mics, id: \.uniqueID) { d in
                    Toggle(d.localizedName, isOn: Binding(get: { m.micID == d.uniqueID }, set: { _ in m.choose(mic: d.uniqueID) }))
                }
                Toggle("No sound", isOn: Binding(get: { m.micID == "off" }, set: { _ in m.choose(mic: "off") }))
            }
            Section("Mirror") {
                Toggle("Mirror the preview", isOn: $m.mirrorPreview)
                Toggle("Save photos and videos mirrored", isOn: $m.saveMirrored)
            }
            Toggle("Add to the Photos app", isOn: $m.addToPhotos)
            Button("Show Files in Finder") {
                try? FileManager.default.createDirectory(at: m.folder, withIntermediateDirectories: true)
                NSWorkspace.shared.open(m.folder)
            }
        } label: { Image(systemName: "gearshape").font(.system(size: 16, weight: .medium)) }
            .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().help("Settings").accessibilityLabel("Settings")
    }

    // MARK: Viewfinder

    private var viewfinder: some View {
        ZStack {
            if m.denied { permissionHelp }
            else if m.cameras.isEmpty && !m.demo { Text("Looking for a camera…").foregroundStyle(.secondary) }
            else {
                Preview(view: m.preview)
                    .overlay { if m.grid { GridLines().stroke(.white.opacity(0.45), lineWidth: 1) } }
                    .overlay { Color.black.opacity(m.blink ? 1 : 0) }
                    .overlay(alignment: .bottom) { zoomPills.padding(.bottom, 14) }
                    .overlay(alignment: .top) { notice.padding(.top, 14) }
                    .overlay {
                        if let n = m.countdown {
                            Text("\(n)").font(.system(size: 150, weight: .semibold, design: .rounded)).monospacedDigit()
                                .shadow(color: .black.opacity(0.5), radius: 14).contentTransition(.numericText(countsDown: true))
                                .animation(.snappy, value: n)
                        }
                    }
                    .clipShape(RoundedRectangle(cornerRadius: 12))
                    .aspectRatio(m.frameSize.width / m.frameSize.height, contentMode: .fit)
                    .gesture(MagnifyGesture()
                        .onChanged { v in
                            if m.pinchStart == nil { m.pinchStart = m.zoom }
                            m.setZoom(m.pinchStart! * v.magnification)
                        }
                        .onEnded { _ in m.pinchStart = nil })
            }
        }
    }

    @ViewBuilder private var notice: some View {
        let text = m.message ?? (m.noPerson && m.mode == .portrait ? "Move into the picture to blur the background"
            : m.micDenied && m.mode == .video ? "Microphone is off, so videos will have no sound" : nil)
        if let text {
            Text(text).font(.system(size: 13, weight: .medium)).padding(.horizontal, 12).padding(.vertical, 7)
                .background(.black.opacity(0.6), in: Capsule())
        }
    }

    private var permissionHelp: some View {
        VStack(spacing: 12) {
            Image(systemName: "video.slash").font(.system(size: 40))
            Text("Camera access is off").font(.title2.bold())
            Text("Turn on Camera in System Settings, then reopen the app.").foregroundStyle(.secondary)
            Button("Open System Settings") {
                NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Camera")!)
            }
        }
    }

    private var zoomPills: some View {
        let stops: [CGFloat] = [1, 2, 3]
        let near = stops.last { $0 <= m.zoom + 0.001 } ?? 1
        return HStack(spacing: 6) {
            ForEach(stops, id: \.self) { z in
                let on = z == near
                let label = on ? (m.zoom == m.zoom.rounded() ? "\(Int(m.zoom))×" : String(format: "%.1f×", m.zoom)) : "\(Int(z))"
                Button { m.setZoom(z) } label: {
                    Text(label).font(.system(size: on ? 13 : 12, weight: .semibold)).foregroundStyle(on ? .yellow : .white)
                        .frame(width: on ? 40 : 30, height: on ? 40 : 30).background(.black.opacity(0.55), in: Circle()).contentShape(Circle())
                }.buttonStyle(.plain).accessibilityLabel("Zoom \(Int(z))×")
            }
        }.padding(4).background(.black.opacity(0.25), in: Capsule())
    }

    // MARK: Bottom

    private var looks: some View {
        VStack(spacing: 8) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 10) {
                    ForEach(Look.allCases) { l in
                        Button { m.look = l } label: {
                            VStack(spacing: 4) {
                                Group {
                                    if let t = m.lookThumbs[l] { Image(decorative: t, scale: 2).resizable() } else { Color.gray.opacity(0.3) }
                                }
                                .frame(width: 56, height: 56).clipShape(RoundedRectangle(cornerRadius: 8))
                                .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(m.look == l ? .yellow : .clear, lineWidth: 2))
                                Text(l.rawValue).font(.system(size: 11, weight: .medium)).foregroundStyle(m.look == l ? .yellow : .white)
                            }.contentShape(Rectangle())
                        }.buttonStyle(.plain)
                    }
                }.padding(.horizontal, 20)
            }.fixedSize(horizontal: false, vertical: true).frame(maxWidth: 640)
            HStack(spacing: 10) {
                Image(systemName: "sun.min")
                Slider(value: $m.exposure, in: -2...2).frame(width: 220).accessibilityLabel("Brightness")
                Image(systemName: "sun.max")
                Button("Reset") { m.exposure = 0; m.look = .original }.buttonStyle(.plain).foregroundStyle(.yellow)
                    .opacity(m.exposure != 0 || m.look != .original ? 1 : 0)
            }.font(.system(size: 13))
        }.padding(.top, 12)
    }

    private var bottomBar: some View {
        VStack(spacing: 12) {
            HStack(spacing: 22) {
                ForEach(Mode.allCases) { mode in
                    Button { m.mode = mode } label: {
                        Text(mode.rawValue).font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(m.mode == mode ? .yellow : .white.opacity(0.75)).padding(.vertical, 4).contentShape(Rectangle())
                    }.buttonStyle(.plain)
                }
            }.disabled(busy).opacity(m.recording ? 0 : 1)
            HStack {
                Button { m.galleryIndex = 0; m.refreshShots(); m.showGallery = true } label: {
                    Group {
                        if let t = m.thumb { Image(nsImage: t).resizable().scaledToFill() }
                        else { Image(systemName: "photo").foregroundStyle(.secondary).frame(maxWidth: .infinity, maxHeight: .infinity).background(.white.opacity(0.1)) }
                    }.frame(width: 52, height: 52).clipShape(RoundedRectangle(cornerRadius: 9)).contentShape(Rectangle())
                }.buttonStyle(.plain).disabled(busy).help("Your photos and videos").accessibilityLabel("Gallery")
                Spacer()
                shutter
                Spacer()
                Button(action: toggleLooks) {
                    Image(systemName: "camera.filters").font(.system(size: 21))
                        .foregroundStyle(m.showLooks || m.look != .original ? .yellow : .white)
                        .frame(width: 52, height: 52).background(.white.opacity(0.1), in: Circle()).contentShape(Circle())
                }.buttonStyle(.plain).help("Filters and brightness (F)").accessibilityLabel("Filters")
            }.frame(width: 340)
        }.foregroundStyle(.white).padding(.top, 12).padding(.bottom, 18)
    }

    private var shutter: some View {
        Button { m.shutter() } label: {
            ZStack {
                Circle().strokeBorder(.white, lineWidth: 4).frame(width: 72, height: 72)
                if m.countdown != nil { Image(systemName: "xmark").font(.system(size: 24, weight: .bold)) }
                else {
                    RoundedRectangle(cornerRadius: m.recording ? 7 : 30).fill(m.mode == .video ? .red : .white)
                        .frame(width: m.recording ? 30 : 58, height: m.recording ? 30 : 58)
                }
            }.contentShape(Circle()).animation(.snappy(duration: 0.2), value: m.recording)
        }.buttonStyle(ShutterStyle()).help("Space").accessibilityLabel(m.recording ? "Stop recording" : m.mode == .video ? "Record" : "Take photo")
    }
}

struct ShutterStyle: ButtonStyle {
    func makeBody(configuration c: Configuration) -> some View {
        c.label.scaleEffect(c.isPressed ? 0.92 : 1).animation(.easeOut(duration: 0.1), value: c.isPressed)
    }
}

struct GridLines: Shape {
    func path(in r: CGRect) -> Path {
        var p = Path()
        for i in 1...2 {
            let x = r.width * CGFloat(i) / 3, y = r.height * CGFloat(i) / 3
            p.move(to: CGPoint(x: x, y: 0)); p.addLine(to: CGPoint(x: x, y: r.height))
            p.move(to: CGPoint(x: 0, y: y)); p.addLine(to: CGPoint(x: r.width, y: y))
        }
        return p
    }
}
