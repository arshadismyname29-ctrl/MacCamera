import AVKit
import SwiftUI

struct Player: NSViewRepresentable {
    let url: URL
    func makeNSView(context: Context) -> AVPlayerView {
        let v = AVPlayerView(); v.controlsStyle = .inline; v.player = AVPlayer(url: url); return v
    }
    func updateNSView(_ v: AVPlayerView, context: Context) {
        if (v.player?.currentItem?.asset as? AVURLAsset)?.url != url { v.player?.pause(); v.player = AVPlayer(url: url) }
    }
    static func dismantleNSView(_ v: AVPlayerView, coordinator: ()) { v.player?.pause(); v.player = nil }
}

struct Gallery: View {
    @ObservedObject var m: CameraModel
    @Binding var index: Int

    var body: some View {
        let url = m.shots.indices.contains(index) ? m.shots[index] : nil
        VStack(spacing: 0) {
            HStack(spacing: 18) {
                Button { m.showGallery = false } label: { Label("Camera", systemImage: "chevron.left") }
                Spacer()
                if let url {
                    Text("\(index + 1) of \(m.shots.count)").foregroundStyle(.secondary).monospacedDigit()
                    Spacer()
                    ShareLink(item: url) { Image(systemName: "square.and.arrow.up") }.help("Share")
                    Button { NSWorkspace.shared.activateFileViewerSelecting([url]) } label: { Image(systemName: "folder") }.help("Show in Finder")
                    Button { m.trash(url); index = max(0, min(index, m.shots.count - 1)) } label: { Image(systemName: "trash") }.help("Move to Trash")
                }
            }
            .buttonStyle(.plain).font(.system(size: 15, weight: .medium)).padding(.leading, 90).padding(.trailing, 20).frame(height: 48)
            ZStack {
                if let url {
                    if url.pathExtension == "mp4" { Player(url: url) }
                    else if let img = NSImage(contentsOf: url) { Image(nsImage: img).resizable().scaledToFit() }
                    HStack {
                        arrow("chevron.left", index > 0) { index -= 1 }
                        Spacer()
                        arrow("chevron.right", index < m.shots.count - 1) { index += 1 }
                    }.padding(16)
                } else { Text("No photos or videos yet").foregroundStyle(.secondary) }
            }.frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .background(Color.black)
    }

    private func arrow(_ icon: String, _ on: Bool, _ go: @escaping () -> Void) -> some View {
        Button(action: go) {
            Image(systemName: icon).font(.system(size: 17, weight: .semibold)).frame(width: 40, height: 40)
                .background(.black.opacity(0.5), in: Circle()).contentShape(Circle())
        }.buttonStyle(.plain).opacity(on ? 1 : 0).disabled(!on)
    }
}
