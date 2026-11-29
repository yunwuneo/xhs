import SwiftUI

struct NoteCard: View {
    let note: Note
    let proxy: ProxyClient?
    let density: FeedDensity
    @Environment(AppState.self) private var appState

    private var liked: Bool { appState.isLiked(note.id) }
    private var bookmarked: Bool { appState.isBookmarked(note.id) }
    private var radius: CGFloat { density == .compact ? Metrics.compactCardRadius : Metrics.cardRadius }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            coverMedia
            metadata
        }
        .background(Palette.card)
        .clipShape(.rect(cornerRadius: radius, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: radius, style: .continuous)
                .strokeBorder(Palette.cardBorder, lineWidth: 0.75)
        }
        .shadow(color: .black.opacity(0.045), radius: 6, x: 0, y: 2)
        .contentShape(.rect(cornerRadius: radius, style: .continuous))
        .contextMenu {
            Button(bookmarked ? "移出收藏" : "加入收藏", systemImage: bookmarked ? "bookmark.slash" : "bookmark") {
                appState.toggleBookmark(for: note)
            }
            Button(liked ? "取消喜欢" : "喜欢笔记", systemImage: liked ? "heart.slash" : "heart") {
                appState.toggleLike(for: note)
            }
            Button("复制标题", systemImage: "doc.on.doc") {
                appState.copyText(note.title, confirmation: "已复制标题")
            }
            if let author = note.author {
                Divider()
                Button("屏蔽作者「\(author)」", systemImage: "eye.slash", role: .destructive) {
                    appState.blockAuthor(author)
                }
            }
        }
    }

    @ViewBuilder
    private var coverMedia: some View {
        if let cover = note.cover {
            PhotoView(media: cover.media, proxy: proxy, contentMode: .fill, maxPixelSize: 900)
                .aspectRatio(cover.cardRatio, contentMode: .fit)
                .overlay(alignment: .topTrailing) {
                    mediaBadge
                        .padding(7)
                }
        } else {
            ZStack {
                Palette.elevatedSurface
                Image(systemName: note.isVideo ? "video" : "text.alignleft")
                    .font(.title3)
                    .foregroundStyle(.secondary)
            }
            .aspectRatio(1.1, contentMode: .fit)
        }
    }

    @ViewBuilder
    private var mediaBadge: some View {
        if note.isVideo {
            HStack(spacing: 3) {
                Image(systemName: "play.fill")
                    .font(.system(size: 9, weight: .bold))
                if let duration = Formatters.duration(note.videoDuration) {
                    Text(duration)
                        .font(.system(size: 10, weight: .semibold, design: .rounded))
                        .monospacedDigit()
                }
            }
            .foregroundStyle(.white)
            .padding(.horizontal, 7)
            .padding(.vertical, 4)
            .background(.black.opacity(0.52), in: .capsule)
            .overlay {
                Capsule().strokeBorder(.white.opacity(0.18), lineWidth: 0.5)
            }
            .accessibilityLabel("视频")
        } else if note.photoCount > 1 {
            HStack(spacing: 3) {
                Image(systemName: "square.on.square")
                    .font(.system(size: 9.5, weight: .semibold))
                Text("\(note.photoCount)")
                    .font(.system(size: 10, weight: .semibold, design: .rounded))
                    .monospacedDigit()
            }
            .foregroundStyle(.white)
            .padding(.horizontal, 6)
            .padding(.vertical, 3.5)
            .background(.black.opacity(0.45), in: .capsule)
            .overlay {
                Capsule().strokeBorder(.white.opacity(0.16), lineWidth: 0.5)
            }
            .accessibilityLabel("共 \(note.photoCount) 张图")
        }
    }

    private var metadata: some View {
        VStack(alignment: .leading, spacing: density == .compact ? 6 : 8) {
            Text(note.title)
                .font(density == .compact ? .footnote.weight(.medium) : .subheadline.weight(.medium))
                .foregroundStyle(.primary)
                .lineLimit(2)
                .lineSpacing(2)
                .multilineTextAlignment(.leading)
                .frame(maxWidth: .infinity, alignment: .leading)

            HStack(spacing: 5) {
                if let author = note.author {
                    AvatarView(name: author, avatarURL: note.authorAvatar, proxy: proxy, size: 17)
                    Text(author)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Spacer(minLength: 4)
                Button {
                    appState.toggleLike(for: note)
                } label: {
                    HStack(spacing: 3) {
                        Image(systemName: liked ? "heart.fill" : "heart")
                            .font(.system(size: 11.5, weight: .medium))
                            .foregroundStyle(liked ? Palette.accent : .secondary)
                            .symbolEffect(.bounce, value: liked)
                        if let likes = Formatters.compactCount(note.likes, delta: liked ? 1 : 0) {
                            Text(likes)
                                .font(.caption2.weight(.medium))
                                .monospacedDigit()
                                .foregroundStyle(liked ? Palette.accent : .secondary)
                        }
                    }
                    .padding(.vertical, 2)
                    .padding(.leading, 4)
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(liked ? "已喜欢" : "喜欢")
            }
        }
        .padding(.horizontal, 9)
        .padding(.vertical, density == .compact ? 7 : 9)
    }
}
