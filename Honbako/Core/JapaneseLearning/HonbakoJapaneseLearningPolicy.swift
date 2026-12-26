struct HonbakoJapaneseLearningPolicy {
    let requested: Bool
    let languageEligible: Bool
    let hasPro: Bool

    var enabled: Bool { requested && languageEligible && hasPro }
}
