import SwiftUI

struct HonbakoSourceSetupRecoveryRow: View {
    let item: HonbakoSourceSetupRecovery

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(item.name)
            Group {
                if item.isExtension {
                    Text("Books in your library came with it. Add its repository and install it again to go on reading them.")
                } else {
                    Text("This library source isn’t configured on this device. Reconnect the matching personal server. Files from another device need to be imported again.")
                }
            }
                .font(.subheadline).foregroundStyle(.secondary)
        }
        .accessibilityElement(children: .contain)
    }
}
