import Foundation

/// Lookup of chart buckets (bars) that span `[start, next start)`.
public enum StatsBuckets {
    /// The bucket `date` falls into: the last start `<= date` (`starts` ascending); `nil` before the first one.
    public static func bucket(containing date: Date, starts: [Date]) -> Date? {
        starts.last { $0 <= date }
    }
}
