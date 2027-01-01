import SwiftUI
import UIKit

/// 下拉按住手势的进度状态（isHolding 为 true 时 remaining 为距离 3 秒触发的剩余秒数）
struct PullHoldProgress: Equatable {
    let isHolding: Bool
    let remaining: Double
}

/// 把探针 UIView 放进 ScrollView 内容层级内（通常用 `.background(...)` 挂在卡片上），
/// 自动找到外层 UIScrollView 并挂一个与滚动同时识别的 UIPanGestureRecognizer：
/// - 下拉超过 70pt 后开始计时，手指不松开持续按住满 3 秒即触发 onTrigger（不依赖松手）；
/// - 中途松手或往回滚到阈值以内即取消本次按住计时；
/// - 一次下拉最多触发一次，松手后重新下拉才可再次触发。
struct PullHoldRefreshProbe: UIViewRepresentable {
    let onProgress: (PullHoldProgress) -> Void
    let onTrigger: () -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(onProgress: onProgress, onTrigger: onTrigger)
    }

    func makeUIView(context: Context) -> UIView {
        let v = UIView(frame: .zero)
        v.isUserInteractionEnabled = false
        v.backgroundColor = .clear
        DispatchQueue.main.async {
            context.coordinator.attachIfNeeded(toAncestorOf: v)
        }
        return v
    }

    func updateUIView(_ uiView: UIView, context: Context) {
        context.coordinator.onProgress = onProgress
        context.coordinator.onTrigger = onTrigger
        DispatchQueue.main.async {
            context.coordinator.attachIfNeeded(toAncestorOf: uiView)
        }
    }

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        var onProgress: (PullHoldProgress) -> Void
        var onTrigger: () -> Void

        private weak var scrollView: UIScrollView?
        private var pan: UIPanGestureRecognizer?
        private var timer: Timer?
        private var holdStart: Date?
        private var firedForThisPull = false
        private var lastSentRemain: Double = -1

        private let armDistance: CGFloat = 70
        private let keepDistance: CGFloat = 50
        private let holdRequired: TimeInterval = 3.0

        init(onProgress: @escaping (PullHoldProgress) -> Void, onTrigger: @escaping () -> Void) {
            self.onProgress = onProgress
            self.onTrigger = onTrigger
        }

        deinit {
            timer?.invalidate()
        }

        func attachIfNeeded(toAncestorOf view: UIView) {
            var cur = view.superview
            var found: UIScrollView?
            while let s = cur {
                if let sv = s as? UIScrollView {
                    found = sv
                    break
                }
                cur = s.superview
            }
            guard let sv = found, scrollView !== sv else { return }
            scrollView = sv
            let g = UIPanGestureRecognizer(target: self, action: #selector(handlePan(_:)))
            g.cancelsTouchesInView = false
            g.delaysTouchesBegan = false
            g.delegate = self
            sv.addGestureRecognizer(g)
            pan = g
        }

        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                               shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer) -> Bool {
            true
        }

        private func pullDistance() -> CGFloat {
            guard let sv = scrollView else { return 0 }
            return -(sv.contentOffset.y + sv.adjustedContentInset.top)
        }

        @objc private func handlePan(_ g: UIPanGestureRecognizer) {
            switch g.state {
            case .began:
                firedForThisPull = false
                lastSentRemain = -1
                evaluateHold()
            case .changed:
                evaluateHold()
            case .ended, .cancelled, .failed:
                stopHold(clearPrompt: true)
            default:
                break
            }
        }

        private func evaluateHold() {
            guard let sv = scrollView, pan?.state == .began || pan?.state == .changed else { return }
            if firedForThisPull { return }
            let pull = pullDistance()
            if pull >= armDistance && sv.isTracking {
                if holdStart == nil {
                    holdStart = Date()
                    sendProgress(isHolding: true, remaining: holdRequired)
                    startTimer()
                }
            } else if holdStart != nil && (pull < keepDistance || !sv.isTracking) {
                stopHold(clearPrompt: true)
            }
        }

        private func startTimer() {
            timer?.invalidate()
            let t = Timer(timeInterval: 0.05, target: self, selector: #selector(tick), userInfo: nil, repeats: true)
            RunLoop.main.add(t, forMode: .common)
            timer = t
        }

        private func stopTimer() {
            timer?.invalidate()
            timer = nil
        }

        @objc private func tick() {
            guard let sv = scrollView, let start = holdStart else {
                stopHold(clearPrompt: true)
                return
            }
            // 手指已松开（可能 .ended 回调稍后到）或下拉幅度回落，立即取消按住计时
            if !sv.isTracking || pullDistance() < keepDistance {
                stopHold(clearPrompt: true)
                return
            }
            let elapsed = Date().timeIntervalSince(start)
            let remain = max(0, holdRequired - elapsed)
            sendProgress(isHolding: true, remaining: remain)

            if remain <= 0.001 {
                firedForThisPull = true
                holdStart = nil
                stopTimer()
                onProgress(PullHoldProgress(isHolding: false, remaining: 0))
                UIImpactFeedbackGenerator(style: .heavy).impactOccurred()
                onTrigger()
            }
        }

        private func sendProgress(isHolding: Bool, remaining: Double) {
            if isHolding, lastSentRemain >= 0, abs(lastSentRemain - remaining) < 0.045 { return }
            lastSentRemain = remaining
            onProgress(PullHoldProgress(isHolding: isHolding, remaining: remaining))
        }

        private func stopHold(clearPrompt: Bool) {
            let hadHold = holdStart != nil
            holdStart = nil
            stopTimer()
            if clearPrompt && hadHold {
                onProgress(PullHoldProgress(isHolding: false, remaining: holdRequired))
            }
        }
    }
}
