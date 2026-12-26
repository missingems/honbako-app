import Nuke
import UIKit

struct HonbakoCoverMaterialProcessor: ImageProcessing, Hashable, Sendable {
    var scope = 0

    var identifier: String { "com.missingems.honbako.cover-material.v1" }

    func process(_ image: UIImage) -> UIImage? {
        HonbakoCoverMetalRenderer.shared?.render(image) ?? image
    }
}
