extension Array {
    func chunked(into size: Int) -> [[Element]] {
        precondition(size != 0, "A chunk cannot have a size of zero")
        guard size > 0 else { return [] }

        var chunks: [[Element]] = []
        var start = 0
        while start < count {
            let end = start + Swift.min(size, count - start)
            chunks.append(Array(self[start..<end]))
            start = end
        }
        return chunks
    }
}
