extension Collection {
    subscript(ifPresent place: Index) -> Element? {
        guard indices.contains(place) else { return nil }
        return self[place]
    }
}
