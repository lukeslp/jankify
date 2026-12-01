import SwiftUI
import PhotosUI

struct ContentView: View {
    @StateObject private var bridge = BridgeController()
    @State private var selectedMedia: PhotosPickerItem?
    @State private var hasHinge = false

    var body: some View {
        ZStack {
            Color(uiColor: .systemBackground).ignoresSafeArea()
            // iPhone Duo reports a side safe area as tall as the screen for the
            // corner camera (front screen) and for the clock and status ring
            // (open inner screen). Kept inside it, the page left an empty strip
            // down the right. On a device with a hinge the page runs to the side
            // edges and keeps only its header clear (offline.css). Other
            // devices keep the side safe area, so nothing moves there.
            JankifyWebView(controller: bridge)
                .ignoresSafeArea(.container, edges: hasHinge ? [.bottom, .horizontal] : .bottom)
            HingeProbe(hasHinge: $hasHinge)
                .frame(width: 0, height: 0)
                .accessibilityHidden(true)
        }
        .photosPicker(
            isPresented: $bridge.isPhotoPickerPresented,
            selection: $selectedMedia,
            matching: .any(of: [.images, .videos])
        )
        .onChange(of: selectedMedia) { _, item in
            Task { await bridge.importMedia(item) }
        }
        .onChange(of: bridge.pendingClipboardText) { _, text in
            guard let text else { return }
            UIPasteboard.general.string = text
            bridge.pendingClipboardText = nil
        }
        .sheet(item: $bridge.pendingShare) { item in
            ActivityView(items: [item.url])
        }
        .alert(
            "Jankify",
            isPresented: Binding(
                get: { bridge.errorMessage != nil },
                set: { if !$0 { bridge.errorMessage = nil } }
            )
        ) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(bridge.errorMessage ?? "")
        }
    }
}

/// Reports whether this device has a hinge (iOS 27.1 and later).
private struct HingeProbe: UIViewRepresentable {
    @Binding var hasHinge: Bool

    func makeUIView(context: Context) -> UIView {
        let view = UIView()
        view.isUserInteractionEnabled = false
        if #available(iOS 27.1, *) {
            let binding = $hasHinge
            view.addInteraction(UIHingeInteraction { _, update in
                let found = update.hinge != nil
                MainActor.assumeIsolated {
                    if binding.wrappedValue != found { binding.wrappedValue = found }
                }
            })
        }
        return view
    }

    func updateUIView(_ uiView: UIView, context: Context) {}
}

private struct ActivityView: UIViewControllerRepresentable {
    let items: [Any]

    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: items, applicationActivities: nil)
    }

    func updateUIViewController(
        _ uiViewController: UIActivityViewController,
        context: Context
    ) {}
}
