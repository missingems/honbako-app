import UIKit

extension ReaderViewController {
    var honbakoMayShareAssistantPage: Bool {
        !Choices.readsInPrivate.value
    }

    func honbakoFollowAssistantPageAccess() {
        guard honbakoCanFollowAssistantPageAccess else { return }
        HonbakoPageCoachingService.shared.follow(owner: self) { [weak self] in
            self?.honbakoPageCoachingCapture()
        }
    }
}
