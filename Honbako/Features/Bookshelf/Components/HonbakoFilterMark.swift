import SwiftUI

struct HonbakoFilterMark: View {
    let isOn: Bool

    var body: some View {
        Label("Filter", systemImage: isOn ? "line.3.horizontal.decrease.circle.fill" : "line.3.horizontal.decrease")
    }
}
