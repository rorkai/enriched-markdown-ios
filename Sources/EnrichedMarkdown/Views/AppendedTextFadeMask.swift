import UIKit

/// Hides one view's part of the text that ``AppendedTextFade`` fades in.
@MainActor
final class AppendedTextFadeMask {
    weak var view: UIView?
    let layer = CALayer()
    private let shownLayer = CAShapeLayer()
    private var fadeLayers: [Int: CAShapeLayer] = [:]

    init(view: UIView, time: CFTimeInterval?) {
        self.view = view
        layer.addSublayer(shownLayer)
        setTime(time)
        view.layer.mask = layer
    }

    func setTime(_ time: CFTimeInterval?) {
        layer.speed = time == nil ? 1 : 0
        layer.timeOffset = time ?? 0
    }

    func show(_ shown: CGPath, fades: [(id: Int, beginTime: CFTimeInterval)], paths: [Int: CGPath]) {
        shownLayer.path = shown
        for (id, fadeLayer) in fadeLayers where !fades.contains(where: { $0.id == id }) {
            fadeLayer.removeFromSuperlayer()
            fadeLayers[id] = nil
        }
        for fade in fades {
            let fadeLayer = fadeLayers[fade.id] ?? makeFadeLayer(id: fade.id, beginTime: fade.beginTime)
            fadeLayer.path = paths[fade.id]
        }
    }

    func detach() {
        if view?.layer.mask === layer {
            view?.layer.mask = nil
        }
    }

    private func makeFadeLayer(id: Int, beginTime: CFTimeInterval) -> CAShapeLayer {
        let fadeLayer = CAShapeLayer()
        let animation = CABasicAnimation(keyPath: "opacity")
        animation.fromValue = 0
        animation.toValue = 1
        animation.beginTime = beginTime
        animation.duration = AppendedTextFade.duration
        animation.timingFunction = CAMediaTimingFunction(controlPoints: 1 / 3, 2 / 3, 2 / 3, 1)
        animation.fillMode = .backwards
        fadeLayer.add(animation, forKey: "opacity")
        layer.addSublayer(fadeLayer)
        fadeLayers[id] = fadeLayer
        return fadeLayer
    }
}
