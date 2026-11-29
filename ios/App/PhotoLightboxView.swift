import SwiftUI
import UIKit

struct PhotoLightboxView: View {
    let photos: [Photo]
    let proxy: ProxyClient?
    @State var currentIndex: Int
    @Environment(\.dismiss) private var dismiss
    @State private var dragOffset: CGFloat = 0
    @State private var shareImage: UIImage?
    @State private var preparingShare = false

    var body: some View {
        ZStack {
            Color.black
                .opacity(max(0.25, 1.0 - abs(dragOffset) / 380.0))
                .ignoresSafeArea()

            TabView(selection: $currentIndex) {
                ForEach(photos.indices, id: \.self) { index in
                    ZoomablePhotoSlide(media: photos[index].media, proxy: proxy)
                        .tag(index)
                }
            }
            .tabViewStyle(.page(indexDisplayMode: .never))
            .offset(y: dragOffset)
            .simultaneousGesture(
                DragGesture(minimumDistance: 24)
                    .onChanged { value in
                        if abs(value.translation.height) > abs(value.translation.width) * 1.4,
                           value.translation.height > 0 {
                            dragOffset = value.translation.height
                        }
                    }
                    .onEnded { value in
                        if dragOffset > 110 || value.predictedEndTranslation.height > 260 {
                            dismiss()
                        } else {
                            withAnimation(.spring(duration: 0.28, bounce: 0.15)) {
                                dragOffset = 0
                            }
                        }
                    }
            )
            .ignoresSafeArea()

            VStack {
                HStack(spacing: 10) {
                    if photos.count > 1 {
                        Text("\(currentIndex + 1) / \(photos.count)")
                            .font(.subheadline.weight(.semibold))
                            .monospacedDigit()
                            .foregroundStyle(.white)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 7)
                            .glassEffect(.regular, in: .capsule)
                    }
                    Spacer()

                    Button {
                        prepareShareCurrentPhoto()
                    } label: {
                        Group {
                            if preparingShare {
                                ProgressView().controlSize(.small).tint(.white)
                            } else {
                                Image(systemName: "square.and.arrow.up")
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(.white)
                            }
                        }
                        .frame(width: 36, height: 36)
                        .glassEffect(.regular.interactive(), in: .circle)
                    }
                    .buttonStyle(.plain)
                    .disabled(preparingShare)
                    .accessibilityLabel("分享或保存图片")

                    Button {
                        dismiss()
                    } label: {
                        Image(systemName: "xmark")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.white)
                            .frame(width: 36, height: 36)
                            .glassEffect(.regular.interactive(), in: .circle)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("关闭大图")
                }
                .padding(.horizontal, 18)
                .padding(.top, 12)

                Spacer()

                Text("双指缩放 · 双击放大 · 下滑关闭")
                    .font(.caption2)
                    .foregroundStyle(.white.opacity(0.62))
                    .padding(.bottom, 18)
            }
        }
        .preferredColorScheme(.dark)
        .sheet(isPresented: Binding(
            get: { shareImage != nil },
            set: { if !$0 { shareImage = nil } }
        )) {
            if let shareImage {
                ActivityShareSheet(items: [shareImage])
                    .presentationDetents([.medium, .large])
            }
        }
    }

    private func prepareShareCurrentPhoto() {
        guard photos.indices.contains(currentIndex) else { return }
        let media = photos[currentIndex].media
        switch media {
        case .asset(let name):
            shareImage = UIImage(named: name)
        case .remote(let url):
            guard let proxy else { return }
            preparingShare = true
            Task {
                defer { preparingShare = false }
                if let loaded = try? await MediaCache.shared.image(for: url, proxy: proxy, maxPixelSize: 2400) {
                    shareImage = loaded
                }
            }
        }
    }
}

private struct ActivityShareSheet: UIViewControllerRepresentable {
    let items: [Any]

    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: items, applicationActivities: nil)
    }

    func updateUIViewController(_ uiViewController: UIActivityViewController, context: Context) {}
}

private struct ZoomablePhotoSlide: View {
    let media: Media
    let proxy: ProxyClient?
    @State private var scale: CGFloat = 1.0
    @State private var committedScale: CGFloat = 1.0
    @State private var offset: CGSize = .zero
    @State private var committedOffset: CGSize = .zero

    var body: some View {
        PhotoView(media: media, proxy: proxy, contentMode: .fit, maxPixelSize: 2200)
            .scaleEffect(scale)
            .offset(offset)
            .gesture(
                MagnifyGesture()
                    .onChanged { value in
                        scale = min(4.0, max(1.0, committedScale * value.magnification))
                    }
                    .onEnded { _ in
                        if scale <= 1.05 {
                            resetZoom()
                        } else {
                            committedScale = scale
                        }
                    }
            )
            .simultaneousGesture(
                DragGesture()
                    .onChanged { value in
                        guard scale > 1.05 else { return }
                        offset = CGSize(
                            width: committedOffset.width + value.translation.width,
                            height: committedOffset.height + value.translation.height
                        )
                    }
                    .onEnded { _ in
                        guard scale > 1.05 else { return }
                        committedOffset = offset
                    }
            )
            .onTapGesture(count: 2) {
                withAnimation(.spring(duration: 0.3, bounce: 0.1)) {
                    if scale > 1.1 {
                        scale = 1.0
                        committedScale = 1.0
                        offset = .zero
                        committedOffset = .zero
                    } else {
                        scale = 2.4
                        committedScale = 2.4
                    }
                }
            }
    }

    private func resetZoom() {
        withAnimation(.spring(duration: 0.25)) {
            scale = 1.0
            committedScale = 1.0
            offset = .zero
            committedOffset = .zero
        }
    }
}
