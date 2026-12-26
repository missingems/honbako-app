import HonbakoKit
import SwiftUI

struct ErrorView: View {
    let error: Error
    var retry: (() async -> Void)? = nil
    @State private var retrying = false

    var body: some View {
        VStack(spacing: 12) {
            Image(systemName: "exclamationmark.triangle")
                .font(.title2)
                .accessibilityHidden(true)
            Text(error.honbakoDescription())
                .multilineTextAlignment(.center)
            if let retry, let sourceError = error as? SourceError, sourceError != .unavailable {
                if retrying {
                    ProgressView()
                } else {
                    Button("general.tryAgain") {
                        guard !retrying else { return }
                        retrying = true
                        Task {
                            await retry()
                            retrying = false
                        }
                    }
                }
            }
        }
        .frame(maxWidth: .infinity)
        .padding()
    }
}
