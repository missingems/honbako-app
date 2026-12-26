import HonbakoKit

struct ReaderChapterCrossing {
    enum Side { case previous, next }

    let side: Side
    var from: HonbakoKit.Chapter?
    var to: HonbakoKit.Chapter?

    var finished: HonbakoKit.Chapter? { side == .next ? from : to }
}
