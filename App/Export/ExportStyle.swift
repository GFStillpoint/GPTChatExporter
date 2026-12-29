import SwiftUI
import UIKit

enum ExportStyle {
    static let ink = Color(uiColor: UIColor { traits in
        if traits.userInterfaceStyle == .dark {
            return UIColor(red: 0.73, green: 0.73, blue: 1, alpha: 1)
        }
        return UIColor(red: 0.275, green: 0.255, blue: 0.76, alpha: 1)
    })
    static let onInk = Color(uiColor: UIColor { $0.userInterfaceStyle == .dark ?
        UIColor(red: 0.10, green: 0.09, blue: 0.22, alpha: 1) : .white })
}

struct ExportButtonStyle: ButtonStyle {
    var primary = true
    @Environment(\.isEnabled) private var enabled
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.font(.headline)
            .foregroundStyle(primary ? ExportStyle.onInk : ExportStyle.ink)
            .padding(.horizontal, 14).padding(.vertical, 10)
            .frame(minWidth: 52, minHeight: 52)
            .background(primary ? ExportStyle.ink : ExportStyle.ink.opacity(0.10), in: Capsule())
            .opacity(enabled ? (configuration.isPressed ? 0.75 : 1) : 0.44)
            .contentShape(Capsule())
    }
}

/// A folded file is the visual focus of the result, independent of its title.
struct FileEmblem: View {
    let format: String
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(ExportStyle.ink.opacity(0.22)).frame(width: 62, height: 78)
                .rotationEffect(.degrees(-14)).offset(x: -8, y: 2)
            ZStack(alignment: .topTrailing) {
                DocumentShape()
                    .fill(LinearGradient(colors: [Color(red: 0.43, green: 0.42, blue: 0.93),
                                                  Color(red: 0.25, green: 0.23, blue: 0.70)],
                                         startPoint: .topLeading, endPoint: .bottomTrailing))
                    .shadow(color: .black.opacity(scheme == .dark ? 0.22 : 0.12), radius: 7, y: 5)
                UnevenRoundedRectangle(bottomLeadingRadius: 7)
                    .fill(.white.opacity(0.52)).frame(width: 21, height: 21)
                    .clipShape(DocumentCorner())
                VStack(alignment: .leading, spacing: 7) {
                    Image(systemName: format == "ZIP" ? "archivebox" : "curlybraces")
                        .font(.system(size: 21, weight: .semibold))
                    Text(verbatim: format).font(.system(size: 13, weight: .bold, design: .monospaced))
                        .tracking(0.8)
                }
                .foregroundStyle(.white).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
                .padding(11)
            }.frame(width: 66, height: 84).offset(x: 4)
        }.frame(width: 98, height: 96).accessibilityHidden(true)
    }
}

private struct DocumentShape: Shape {
    func path(in rect: CGRect) -> Path {
        let w = rect.width, h = rect.height
        var p = Path()
        p.move(to: .init(x: 10, y: 0))
        p.addLine(to: .init(x: w - 21, y: 0))
        p.addLine(to: .init(x: w, y: 21))
        p.addLine(to: .init(x: w, y: h - 10))
        p.addQuadCurve(to: .init(x: w - 10, y: h), control: .init(x: w, y: h))
        p.addLine(to: .init(x: 10, y: h))
        p.addQuadCurve(to: .init(x: 0, y: h - 10), control: .init(x: 0, y: h))
        p.addLine(to: .init(x: 0, y: 10))
        p.addQuadCurve(to: .init(x: 10, y: 0), control: .zero)
        p.closeSubpath()
        return p
    }
}

private struct DocumentCorner: Shape {
    func path(in rect: CGRect) -> Path {
        var p = Path()
        p.move(to: .zero)
        p.addLine(to: .init(x: rect.width, y: rect.height))
        p.addLine(to: .init(x: 0, y: rect.height))
        p.closeSubpath()
        return p
    }
}

struct ExportDock: View {
    let state: ExportState
    let hasConversation: Bool
    let start: () -> Void
    let open: () -> Void
    let importBackup: () -> Void
    @State private var confirm = false
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        VStack(spacing: 8) {
            if state.busy {
                progress
            } else if state.hasTask && state.phase != .cancelled {
                HStack(spacing: 12) {
                    Button(action: open) {
                        HStack(spacing: 12) {
                            Image(systemName: state.phase == .failed ? "exclamationmark.triangle" : "doc.text")
                                .font(.title2).foregroundStyle(ExportStyle.ink)
                            VStack(alignment: .leading, spacing: 3) {
                                Text(state.artifact?.url.lastPathComponent ?? state.taskTitle).font(.headline).lineLimit(1)
                                Text(L10n.text(state.phase == .completed ? "Ready to save" : state.phase.label))
                                    .font(.subheadline).foregroundStyle(.secondary)
                            }
                            Spacer(minLength: 0)
                            Image(systemName: "chevron.up").font(.subheadline)
                        }.frame(minHeight: 48).contentShape(Rectangle())
                    }.buttonStyle(.plain)
                    if hasConversation {
                        Button(action: start) { Image(systemName: "plus") }
                            .buttonStyle(ExportButtonStyle(primary: false)).accessibilityLabel(L10n.text("New export"))
                    }
                }
            } else if hasConversation {
                HStack(spacing: 12) {
                    Button(action: importBackup) { Image(systemName: "folder") }
                        .buttonStyle(ExportButtonStyle(primary: false)).accessibilityLabel(L10n.text("Import backup"))
                    Button(action: start) {
                        Label(L10n.text("Export current chat"), systemImage: "arrow.down.to.line")
                            .frame(maxWidth: .infinity)
                    }.buttonStyle(ExportButtonStyle())
                }
            } else {
                Button(action: importBackup) {
                    Label(L10n.text("Import backup"), systemImage: "folder")
                        .font(.body.weight(.medium)).frame(minHeight: 44).frame(maxWidth: .infinity)
                }
            }
        }
        .frame(maxWidth: 580)
        .padding(.horizontal, 18).padding(.vertical, 10)
        .frame(maxWidth: .infinity).background(.regularMaterial)
        .confirmationDialog(L10n.text("Stop this task?"), isPresented: $confirm, titleVisibility: .visible) {
            Button(L10n.text("Cancel task"), role: .destructive) { state.cancel() }
            Button(L10n.text("Continue task"), role: .cancel) {}
        }
    }

    private var progress: some View {
        HStack(spacing: 14) {
            Group {
                if let fraction = state.pageFraction, state.phase == .reading {
                    ZStack {
                        Circle().stroke(ExportStyle.ink.opacity(0.16), lineWidth: 3)
                        Circle().trim(from: 0, to: CGFloat(fraction))
                            .stroke(ExportStyle.ink, style: StrokeStyle(lineWidth: 3, lineCap: .round))
                            .rotationEffect(.degrees(-90))
                    }.padding(3)
                } else {
                    ProgressView().controlSize(.regular)
                }
            }.frame(width: 30, height: 30).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                Text(L10n.text(state.cancelling ? "Cancelling…" : state.phase.label)).font(.headline)
                if state.phase == .reading {
                    Text(pageSummary).font(.subheadline).foregroundStyle(.secondary).monospacedDigit()
                } else if state.phase == .writing, state.groupsTotal > 1 {
                    Text(String(format: L10n.text("%lld / %lld files"), Int64(state.groupsDone), Int64(state.groupsTotal)))
                        .font(.subheadline).foregroundStyle(.secondary)
                }
            }.accessibilityElement(children: .combine)
            Spacer(minLength: 0)
            if !typeSize.isAccessibilitySize, let start = state.startedAt {
                Text(start, style: .timer).font(.subheadline).monospacedDigit()
                    .foregroundStyle(.secondary).fixedSize()
            }
            Button { confirm = true } label: {
                Image(systemName: "xmark.circle.fill").font(.title2).symbolRenderingMode(.hierarchical)
                    .frame(width: 44, height: 44)
            }.accessibilityLabel(L10n.text("Cancel task")).disabled(state.cancelling)
        }.frame(minHeight: 52)
    }

    private var pageSummary: String {
        if let total = state.knownTotalPages, total >= state.pagesLoaded {
            return String(format: L10n.text(state.totalIsExact ? "%lld / %lld pages" : "%lld / about %lld pages"),
                          Int64(state.pagesLoaded), Int64(total))
        }
        return String(format: L10n.text("Read %lld pages"), Int64(state.pagesLoaded))
    }
}
