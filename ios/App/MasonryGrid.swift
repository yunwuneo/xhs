import SwiftUI

struct MasonryGrid: View {
    let notes: [Note]
    let proxy: ProxyClient?
    let density: FeedDensity
    let namespace: Namespace.ID
    var onNearEnd: (() -> Void)? = nil
    var onSelect: (Note) -> Void

    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Environment(\.dynamicTypeSize) private var dynamicType

    private var columnCount: Int {
        if dynamicType.isAccessibilitySize { return 1 }
        return horizontalSizeClass == .regular ? 3 : 2
    }

    var body: some View {
        let distributed = distribute(notes, into: columnCount)
        let prefetchIDs = Set(notes.suffix(3).map(\.id))

        HStack(alignment: .top, spacing: Metrics.feedColumnSpacing) {
            ForEach(0..<distributed.count, id: \.self) { columnIndex in
                LazyVStack(spacing: Metrics.feedRowSpacing) {
                    ForEach(distributed[columnIndex]) { note in
                        Button {
                            onSelect(note)
                        } label: {
                            NoteCard(note: note, proxy: proxy, density: density)
                        }
                        .buttonStyle(CardPressStyle())
                        .matchedTransitionSource(id: note.id, in: namespace)
                        .accessibilityIdentifier("note-\(note.id)")
                        .onAppear {
                            if prefetchIDs.contains(note.id) {
                                onNearEnd?()
                            }
                        }
                    }
                }
                .frame(maxWidth: .infinity)
            }
        }
    }

    private func distribute(_ items: [Note], into count: Int) -> [[Note]] {
        let safeCount = max(1, count)
        var columns = Array(repeating: [Note](), count: safeCount)
        var heights = Array(repeating: 0.0, count: safeCount)

        for note in items {
            let shortestIndex = heights.enumerated().min(by: { $0.element < $1.element })?.offset ?? 0
            columns[shortestIndex].append(note)
            let ratio = note.cover?.cardRatio ?? 1.1
            let titleWeight = note.title.count > 13 ? 0.42 : 0.30
            heights[shortestIndex] += (1.0 / ratio) + titleWeight
        }
        return columns
    }
}

private struct CardPressStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.975 : 1.0)
            .opacity(configuration.isPressed ? 0.94 : 1.0)
            .animation(.spring(duration: 0.22, bounce: 0.15), value: configuration.isPressed)
    }
}

struct MasonrySkeletonGrid: View {
    private let leftRatios: [CGFloat] = [0.75, 1.05, 0.78]
    private let rightRatios: [CGFloat] = [1.0, 0.74, 0.92]

    var body: some View {
        HStack(alignment: .top, spacing: Metrics.feedColumnSpacing) {
            skeletonColumn(ratios: leftRatios)
            skeletonColumn(ratios: rightRatios)
        }
        .accessibilityLabel("正在加载内容")
    }

    private func skeletonColumn(ratios: [CGFloat]) -> some View {
        VStack(spacing: Metrics.feedRowSpacing) {
            ForEach(ratios.indices, id: \.self) { index in
                VStack(alignment: .leading, spacing: 8) {
                    RoundedRectangle(cornerRadius: Metrics.cardRadius, style: .continuous)
                        .fill(Palette.placeholder)
                        .aspectRatio(ratios[index], contentMode: .fit)
                        .shimmer()

                    VStack(alignment: .leading, spacing: 6) {
                        Capsule()
                            .fill(Palette.placeholder)
                            .frame(height: 11)
                            .shimmer()
                        Capsule()
                            .fill(Palette.placeholder)
                            .frame(width: 96, height: 11)
                            .shimmer()
                        HStack {
                            Circle()
                                .fill(Palette.placeholder)
                                .frame(width: 16, height: 16)
                            Capsule()
                                .fill(Palette.placeholder)
                                .frame(width: 54, height: 9)
                            Spacer()
                            Capsule()
                                .fill(Palette.placeholder)
                                .frame(width: 28, height: 9)
                        }
                    }
                    .padding(.horizontal, 9)
                    .padding(.bottom, 9)
                }
                .background(Palette.card)
                .clipShape(.rect(cornerRadius: Metrics.cardRadius, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: Metrics.cardRadius, style: .continuous)
                        .strokeBorder(Palette.cardBorder, lineWidth: 0.75)
                }
            }
        }
        .frame(maxWidth: .infinity)
    }
}
