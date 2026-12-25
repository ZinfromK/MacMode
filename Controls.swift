import AppKit

enum Controls {
    static let width: CGFloat = 460
    static func label(_ string: String, size: CGFloat = 12, weight: NSFont.Weight = .regular,
                      color: NSColor = .secondaryLabelColor) -> NSTextField {
        let text = NSTextField(labelWithString: string)
        text.font = .systemFont(ofSize: size, weight: weight)
        text.textColor = color
        text.lineBreakMode = .byTruncatingTail
        text.maximumNumberOfLines = 1
        text.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        return text
    }

    static func row(_ contents: [NSView], spacing: CGFloat = 8) -> NSStackView {
        let stack = NSStackView(views: contents)
        stack.orientation = .horizontal
        stack.alignment = .centerY
        stack.spacing = spacing
        stack.widthAnchor.constraint(equalToConstant: width).isActive = true
        return stack
    }

    static func gap() -> NSView {
        let space = NSView()
        space.setContentHuggingPriority(.init(1), for: .horizontal)
        space.setContentCompressionResistancePriority(.init(1), for: .horizontal)
        space.widthAnchor.constraint(greaterThanOrEqualToConstant: 0).isActive = true
        return space
    }

    static func group(_ contents: [NSView], spacing: CGFloat = 9) -> NSStackView {
        let stack = NSStackView(views: contents)
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = spacing
        for view in contents where view is NSTextField {
            view.widthAnchor.constraint(equalToConstant: width).isActive = true
        }
        return stack
    }

    static func header(_ sf: String, _ title: String, _ tint: NSColor, _ modes: NSSegmentedControl,
                       symbol: NSImageView = NSImageView()) -> NSStackView {
        symbol.image = NSImage(systemSymbolName: sf, accessibilityDescription: nil)
        symbol.symbolConfiguration = .init(pointSize: 17, weight: .medium)
        symbol.contentTintColor = tint
        symbol.widthAnchor.constraint(equalToConstant: 25).isActive = true
        let field = label(title, size: 16, weight: .semibold, color: .labelColor)
        modes.setWidth(112, forSegment: 0)
        modes.setWidth(112, forSegment: 1)
        modes.setAccessibilityLabel(title)
        modes.setContentCompressionResistancePriority(.required, for: .horizontal)
        modes.setContentHuggingPriority(.required, for: .horizontal)
        return row([symbol, field, gap(), modes])
    }

    static func separator() -> NSBox {
        let box = NSBox()
        box.boxType = .separator
        box.widthAnchor.constraint(equalToConstant: width).isActive = true
        return box
    }
}
