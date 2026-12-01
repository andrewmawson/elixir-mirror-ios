import SwiftUI

@main
struct ElixirMirrorApp: App {
    @StateObject private var mirror = MirrorClient()

    var body: some Scene {
        WindowGroup {
            MirrorView(mirror: mirror)
        }
    }
}

struct MirrorView: View {
    @ObservedObject var mirror: MirrorClient
    @State private var rotation = 0
    @State private var smooth = false
    @State private var showUI = true

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            if let img = mirror.image {
                Image(decorative: img, scale: 1)
                    .interpolation(smooth ? .high : .none)
                    .resizable()
                    .aspectRatio(1, contentMode: .fit)
                    .rotationEffect(.degrees(Double(rotation) * 90))
                    .padding(showUI ? 60 : 0)
            }
            VStack {
                if showUI {
                    HStack {
                        Text(mirror.status).foregroundColor(.white)
                        Spacer()
                        Button("Rotate") { rotation = (rotation + 1) % 4 }
                        Button(smooth ? "Sharp" : "Smooth") { smooth.toggle() }
                        Button("Reconnect") { mirror.scan() }
                    }
                    .padding()
                    .background(Color.black.opacity(0.6))
                }
                Spacer()
            }
        }
        .statusBarHidden(!showUI)
        .contentShape(Rectangle())
        .onTapGesture { showUI.toggle() }
    }
}
