struct HonbakoJapaneseLearningPolicy {
    let requested: Bool
    let hasPro: Bool

    var enabled: Bool { requested && hasPro }
}
