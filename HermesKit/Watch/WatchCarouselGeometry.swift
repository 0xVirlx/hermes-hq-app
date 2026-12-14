import Foundation

// [watch] #1149 perf: the carousel's rows have one fixed height (`pitch`), so which row is in the middle follows from how
// far the content has scrolled: one number per frame instead of every row reporting its own place and the list being
// searched N times.

extension WatchCarousel {
    /// The row nearest the middle when the content has scrolled `scrolled` points (0: the first row is in the middle,
    /// `pitch`: the second one is). On a tie the earlier row, as `centeredID` picks. Nil with no rows.
    static func centeredIndex(scrolled: Double, pitch: Double, rows: Int) -> Int? {
        guard pitch > 0, rows > 0 else { return nil }
        let index = Int(((scrolled / pitch) - 0.5).rounded(.up))
        return min(max(0, index), rows - 1)
    }

    /// How far row `index`'s middle is below the viewport's middle (negative: above it).
    static func rowOffset(_ index: Int, scrolled: Double, pitch: Double) -> Double {
        Double(index) * pitch - scrolled
    }
}

/// Where the carousel stands, as one value: the row ids in order (Settings last) and how far the content has scrolled.
/// Changes every frame while scrolling, so not observed.
final class CarouselTracker {
    /// The row ids, set once when the list changes.
    private(set) var order: [String] = []
    private var index: [String: Int] = [:]
    var pitch: Double = 0
    var scrolled: Double = 0

    func setOrder(_ ids: [String]) {
        guard ids != order else { return }
        order = ids
        index = Dictionary(ids.enumerated().map { ($1, $0) }, uniquingKeysWith: { first, _ in first })
    }

    func centeredID() -> String? {
        WatchCarousel.centeredIndex(scrolled: scrolled, pitch: pitch, rows: order.count).map { order[$0] }
    }

    /// How far this row's middle is from the viewport's middle; nil for an id that is not a row.
    func offset(of id: String) -> Double? {
        index[id].map { WatchCarousel.rowOffset($0, scrolled: scrolled, pitch: pitch) }
    }
}
