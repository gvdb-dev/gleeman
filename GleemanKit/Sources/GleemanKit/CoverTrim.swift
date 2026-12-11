/// The part of a cover to keep, in steps of the small copy it was measured on.
public struct CoverTrim: Equatable, Sendable {
    public let columns: ClosedRange<Int>
    public let rows: ClosedRange<Int>
}

/// The part of a cover to keep once plain bars are removed, or nil to keep all of it.
///
/// `rows` and `columns` say which lines of a small copy of the cover hold a picture, and which are the plain colour of its corner.
/// Bars are removed only when they look like padding: on two opposite sides, about as wide as each other,
/// with the picture reaching both of the other edges. A plain margin on one side, or all round a title, is part of the cover.
public func coverTrim(rows: [Bool], columns: [Bool]) -> CoverTrim? {
    guard let top = rows.firstIndex(of: true), let bottom = rows.lastIndex(of: true),
          let left = columns.firstIndex(of: true), let right = columns.lastIndex(of: true) else { return nil }
    let below = rows.count - 1 - bottom, after = columns.count - 1 - right

    /// The lines to keep between a pair of bars, or nil if they are not worth removing.
    func between(_ first: Int, _ last: Int, bars: (Int, Int), of count: Int) -> ClosedRange<Int>? {
        guard bars.0 > 0, bars.1 > 0, abs(bars.0 - bars.1) <= count / 8, last - first >= 2 else { return nil }
        // One more step from each side, so no sliver of the bar is left along it.
        let kept = (first + 1)...(last - 1), share = Double(kept.count) / Double(count)
        return share < 0.9 && share > 0.3 ? kept : nil
    }

    if top == 0, below == 0, let kept = between(left, right, bars: (left, after), of: columns.count) {
        return CoverTrim(columns: kept, rows: 0...(rows.count - 1))
    }
    if left == 0, after == 0, let kept = between(top, bottom, bars: (top, below), of: rows.count) {
        return CoverTrim(columns: 0...(columns.count - 1), rows: kept)
    }
    return nil
}
