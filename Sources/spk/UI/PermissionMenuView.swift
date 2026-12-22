import AppKit

/// A compact, monospaced permission summary rendered like a Markdown code block
/// inside the status menu.
final class PermissionMenuView: NSView {
    struct Row {
        let title: String
        let isGranted: Bool
        let purpose: String
    }

    private let header: String
    private let rows: [Row]
    private let grantedText: String
    private let notGrantedText: String

    private let horizontalPadding: CGFloat = 12
    private let verticalPadding: CGFloat = 10
    private let cornerRadius: CGFloat = 8
    private let columnGap: CGFloat = 14
    private let rowSpacing: CGFloat = 3
    private let headerSpacing: CGFloat = 5
    private let dividerSpacing: CGFloat = 6
    private let minimumWidth: CGFloat = 230

    private let headerFont = NSFont.monospacedSystemFont(ofSize: 11, weight: .semibold)
    private let textFont = NSFont.monospacedSystemFont(ofSize: 12, weight: .regular)
    private let purposeFont = NSFont.monospacedSystemFont(ofSize: 11, weight: .regular)

    init(header: String, rows: [Row], grantedText: String, notGrantedText: String) {
        self.header = header
        self.rows = rows
        self.grantedText = grantedText
        self.notGrantedText = notGrantedText
        super.init(frame: .zero)
        frame = NSRect(origin: .zero, size: preferredSize())
        setAccessibilityElement(true)
        setAccessibilityRole(.group)
        setAccessibilityLabel(accessibilitySummary())
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override var isFlipped: Bool { true }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)

        let block = NSBezierPath(
            roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), xRadius: cornerRadius,
            yRadius: cornerRadius)
        NSColor.labelColor.withAlphaComponent(0.055).setFill()
        block.fill()
        NSColor.labelColor.withAlphaComponent(0.14).setStroke()
        block.lineWidth = 1
        block.stroke()

        var y = verticalPadding
        drawText(header, font: headerFont, color: .secondaryLabelColor, x: horizontalPadding, y: y)
        y += lineHeight(for: headerFont) + headerSpacing

        let divider = NSBezierPath()
        divider.move(to: NSPoint(x: horizontalPadding, y: y + 0.5))
        divider.line(to: NSPoint(x: bounds.maxX - horizontalPadding, y: y + 0.5))
        NSColor.labelColor.withAlphaComponent(0.14).setStroke()
        divider.lineWidth = 1
        divider.stroke()
        y += 1 + dividerSpacing

        let labelColumnWidth =
            rows.map { textWidth($0.title, font: textFont) }.max() ?? 0
        for (index, row) in rows.enumerated() {
            drawText(row.title, font: textFont, color: .labelColor, x: horizontalPadding, y: y)
            drawText(
                row.isGranted ? grantedText : notGrantedText, font: textFont,
                color: row.isGranted ? .systemGreen : .systemOrange,
                x: horizontalPadding + labelColumnWidth + columnGap, y: y)
            y += lineHeight(for: textFont)

            if !row.isGranted {
                drawText(
                    row.purpose, font: purposeFont, color: .secondaryLabelColor,
                    x: horizontalPadding, y: y)
                y += lineHeight(for: purposeFont)
            }
            if index < rows.count - 1 { y += rowSpacing }
        }
    }

    private func preferredSize() -> NSSize {
        let labelWidth = rows.map { textWidth($0.title, font: textFont) }.max() ?? 0
        let statusWidth =
            rows.map {
                textWidth($0.isGranted ? grantedText : notGrantedText, font: textFont)
            }.max() ?? 0
        let purposeWidth =
            rows.filter { !$0.isGranted }.map {
                textWidth($0.purpose, font: purposeFont)
            }.max() ?? 0
        let contentWidth = max(
            textWidth(header, font: headerFont), labelWidth + columnGap + statusWidth,
            purposeWidth)
        let width = max(minimumWidth, ceil(contentWidth + horizontalPadding * 2))

        var height = verticalPadding
        height += lineHeight(for: headerFont) + headerSpacing + 1 + dividerSpacing
        for (index, row) in rows.enumerated() {
            height += lineHeight(for: textFont)
            if !row.isGranted { height += lineHeight(for: purposeFont) }
            if index < rows.count - 1 { height += rowSpacing }
        }
        height += verticalPadding
        return NSSize(width: width, height: ceil(height))
    }

    private func drawText(
        _ text: String, font: NSFont, color: NSColor, x: CGFloat, y: CGFloat
    ) {
        (text as NSString).draw(
            at: NSPoint(x: x, y: y),
            withAttributes: [.font: font, .foregroundColor: color])
    }

    private func textWidth(_ text: String, font: NSFont) -> CGFloat {
        ceil((text as NSString).size(withAttributes: [.font: font]).width)
    }

    private func lineHeight(for font: NSFont) -> CGFloat {
        ceil(font.ascender - font.descender + font.leading)
    }

    private func accessibilitySummary() -> String {
        var lines = [header]
        for row in rows {
            lines.append("\(row.title) \(row.isGranted ? grantedText : notGrantedText)")
            if !row.isGranted { lines.append(row.purpose) }
        }
        return lines.joined(separator: "\n")
    }
}
