import Combine

@MainActor
final class HonbakoLibraryVisibility: ObservableObject {
    @Published var isObscured = false
}
