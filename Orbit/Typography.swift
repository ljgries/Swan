import SwiftUI

extension Font {
    static let reading = Font.system(.largeTitle, design: .rounded, weight: .semibold)
    static let readingUnit = Font.system(.title2, design: .rounded, weight: .medium)
    static let rowValue = Font.system(.body, design: .rounded, weight: .semibold)
    static let chartLabel = Font.subheadline.weight(.medium)
    static let sectionTitle = Font.title3.bold()
    static let annotation = Font.footnote.weight(.medium)
}
