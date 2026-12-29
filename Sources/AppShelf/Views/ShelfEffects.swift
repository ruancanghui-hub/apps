import SwiftUI

/// Short one-shot effects. Timeline work stops when the interaction ends.
struct FavoriteBurst: View {
    let trigger: Int

    var body: some View {
        Color.clear
            .keyframeAnimator(initialValue: CGFloat.zero, trigger: trigger) { view, phase in
                view.overlay {
                    if phase > 0 && phase < 1 {
                        ZStack {
                            ForEach(0..<8, id: \.self) { n in
                                Capsule()
                                    .fill(n.isMultiple(of: 2) ? .orange : .yellow)
                                    .frame(width: 2.1, height: 5)
                                    .offset(y: -8 - 14 * phase)
                                    .rotationEffect(.degrees(Double(n) * 45))
                            }
                        }.opacity(1 - phase * phase)
                    }
                }
            } keyframes: { _ in
                MoveKeyframe(0)
                CubicKeyframe(1, duration: 0.45)
            }
            .allowsHitTesting(false).accessibilityHidden(true)
    }
}

struct SelectionGleam: View {
    let selected: Bool
    @Environment(\.accessibilityReduceMotion) private var reduce
    var body: some View {
        GeometryReader { geo in
            let size = geo.size
            let radius: CGFloat = 16
            if !reduce {
                Color.clear.keyframeAnimator(initialValue: CGFloat(1), trigger: selected) { color, phase in
                    color.overlay {
                        if selected && phase < 1 {
                            LinearGradient(
                                colors: [.clear, .accentColor.opacity(0.12), .clear],
                                startPoint: .leading, endPoint: .trailing
                            )
                            .frame(width: size.width * 0.45, height: size.height * 1.5)
                            .rotationEffect(.degrees(17))
                            .offset(x: size.width * (phase * 2 - 1))
                        }
                    }
                } keyframes: { _ in
                    MoveKeyframe(0)
                    CubicKeyframe(1, duration: 0.45)
                }
                .clipShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
            }
        }.allowsHitTesting(false).accessibilityHidden(true)
    }
}

struct ScanningFolder: View {
    @Environment(\.accessibilityReduceMotion) private var reduce
    var body: some View {
        ZStack {
            Circle().fill(.tint.opacity(0.07)).frame(width: 106, height: 106)
            Image(systemName: "folder.fill").font(.system(size: 49)).foregroundStyle(Color.accentColor.gradient)
            if !reduce {
                TimelineView(.animation(minimumInterval: 1.0 / 30)) { time in
                    let y = 3 + 16 * sin(time.date.timeIntervalSinceReferenceDate * .pi / 0.88)
                    Capsule().fill(.white).frame(width: 58, height: 2)
                        .shadow(color: .cyan, radius: 5)
                        .offset(y: y)
                }.frame(width: 64, height: 48).clipped()
            }
        }.frame(width: 106, height: 106).accessibilityLabel("正在扫描")
    }
}
