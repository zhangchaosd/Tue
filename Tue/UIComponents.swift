import Observation
import SwiftUI
import UIKit

/// A wrapping horizontal layout that places chips across rows when width is constrained.
struct FlowLayout: Layout {
    var spacing: CGFloat = 6
    var lineSpacing: CGFloat = 6
    var alignment: HorizontalAlignment = .leading

    private struct Row {
        var indices: [Int] = []
        var width: CGFloat = 0
        var height: CGFloat = 0
    }

    private func computeRows(maxWidth: CGFloat, subviews: Subviews) -> (rows: [Row], maxRowWidth: CGFloat, totalHeight: CGFloat) {
        var rows: [Row] = []
        var currentRow = Row()
        var currentX: CGFloat = 0
        var maxRowWidth: CGFloat = 0

        for (index, subview) in subviews.enumerated() {
            let size = subview.sizeThatFits(.unspecified)
            let neededWidth = currentRow.indices.isEmpty ? size.width : currentX + spacing + size.width
            if !currentRow.indices.isEmpty && neededWidth > maxWidth {
                currentRow.width = currentX
                maxRowWidth = max(maxRowWidth, currentRow.width)
                rows.append(currentRow)
                currentRow = Row(indices: [index], width: size.width, height: size.height)
                currentX = size.width
            } else {
                currentRow.indices.append(index)
                currentX = neededWidth
                currentRow.width = currentX
                currentRow.height = max(currentRow.height, size.height)
            }
        }

        if !currentRow.indices.isEmpty {
            maxRowWidth = max(maxRowWidth, currentRow.width)
            rows.append(currentRow)
        }

        let totalHeight = rows.enumerated().reduce(CGFloat(0)) { partial, item in
            partial + item.element.height + (item.offset > 0 ? lineSpacing : 0)
        }
        return (rows, maxRowWidth, totalHeight)
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let maxWidth = proposal.width ?? .infinity
        let result = computeRows(maxWidth: maxWidth, subviews: subviews)
        let width = proposal.width ?? min(result.maxRowWidth, maxWidth)
        return CGSize(width: width, height: result.totalHeight)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let result = computeRows(maxWidth: bounds.width, subviews: subviews)
        var currentY = bounds.minY

        for row in result.rows {
            let startX: CGFloat = switch alignment {
            case .center:
                bounds.minX + (bounds.width - row.width) / 2
            case .trailing:
                bounds.maxX - row.width
            default:
                bounds.minX
            }

            var currentX = startX
            for index in row.indices {
                let subview = subviews[index]
                let size = subview.sizeThatFits(.unspecified)
                let yOffset = currentY + (row.height - size.height) / 2
                subview.place(at: CGPoint(x: currentX, y: yOffset), proposal: ProposedViewSize(size))
                currentX += size.width + spacing
            }

            currentY += row.height + lineSpacing
        }
    }
}

struct CopyToast: Identifiable, Equatable {
    let id = UUID()
    let title: String
    let detail: String?
}

@Observable
final class CopyFeedbackState {
    private(set) var toast: CopyToast?
    @ObservationIgnored private var dismissTask: Task<Void, Never>?

    func copy(_ value: String, label: String, showDetail: Bool = true) {
        UIPasteboard.general.string = value

        let message = String(localized: "Copied \(label)")
        withAnimation(.snappy(duration: 0.25)) {
            toast = CopyToast(title: message, detail: showDetail ? value : nil)
        }

        AccessibilityNotification.Announcement(message).post()

        dismissTask?.cancel()
        dismissTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(1.8))
            guard !Task.isCancelled else { return }
            withAnimation(.snappy(duration: 0.25)) {
                self?.toast = nil
            }
        }
    }
}

private struct CopyToastOverlayModifier: ViewModifier {
    let feedback: CopyFeedbackState
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content
            .overlay(alignment: .top) {
                if let toast = feedback.toast {
                    HStack(spacing: 10) {
                        Image(systemName: "checkmark.circle.fill")
                            .font(.body.weight(.semibold))
                            .foregroundStyle(.green)

                        VStack(alignment: .leading, spacing: 1) {
                            Text(verbatim: toast.title)
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(.primary)
                                .lineLimit(1)

                            if let detail = toast.detail, !detail.isEmpty {
                                Text(verbatim: detail)
                                    .font(.caption.monospaced())
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                                    .truncationMode(.middle)
                            }
                        }
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 10)
                    .background(.ultraThinMaterial, in: Capsule())
                    .overlay {
                        Capsule()
                            .strokeBorder(.primary.opacity(0.08), lineWidth: 1)
                    }
                    .shadow(color: .black.opacity(0.12), radius: 14, y: 6)
                    .padding(.horizontal, 20)
                    .padding(.top, 8)
                    .transition(
                        reduceMotion
                            ? .opacity
                            : .move(edge: .top).combined(with: .opacity).combined(with: .scale(scale: 0.94))
                    )
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
                }
            }
            .animation(reduceMotion ? .easeInOut(duration: 0.2) : .snappy(duration: 0.28), value: feedback.toast?.id)
            .sensoryFeedback(.success, trigger: feedback.toast?.id) { _, newValue in newValue != nil }
    }
}

extension View {
    func copyToastOverlay(feedback: CopyFeedbackState) -> some View {
        modifier(CopyToastOverlayModifier(feedback: feedback))
    }
}
