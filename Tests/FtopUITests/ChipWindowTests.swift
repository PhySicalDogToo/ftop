import AppKit
import Testing

@testable import FtopUI

/// Native cells, not bare string metrics, decide whether the final glyph fits.
/// No test orders a window front or drives the owner's application.
@MainActor
@Suite struct ChipWindowTests {
    init() { _ = NSApplication.shared }

    private static let labels = [
        "进程排序：CPU", "进程排序：内存", "进程排序：下载", "进程排序：上传", "进程排序：GPU",
        "Rank processes by CPU", "Rank processes by Memory", "Rank processes by Download",
        "Rank processes by Upload", "Rank processes by GPU",
    ]

    private static func expectCompleteCell(_ chip: ChipWindow) throws {
        let label = chip.label
        let cell = try #require(label.cell)
        let needed = cell.cellSize(
            forBounds: NSRect(x: 0, y: 0, width: label.bounds.width, height: .greatestFiniteMagnitude))
        #expect(ceil(needed.height) <= label.bounds.height)
        #expect(NSRect(origin: .zero, size: chip.frame.size).contains(label.frame))
        #expect(!chip.isVisible)
        #expect(!chip.isKeyWindow)
    }

    @Test func rankingLabelsRetainEveryGlyphOnOneLine() throws {
        let chip = ChipWindow()
        let screen = NSRect(x: 0, y: 24, width: 1440, height: 850)
        for text in Self.labels {
            let presentation = ChipWindow.presentation(text, above: NSPoint(x: 700, y: 400), visibleFrame: screen)
            #expect(presentation.text == text)
            #expect(presentation.omittedLines == 0)
            #expect(presentation.frame.height == PanelStyle.chipMinHeight)
            chip.prepare(presentation)
            #expect(chip.label.stringValue == text)
            // Before the fix, the cell wrapped the last character to a second
            // line while the window was still just one line tall.
            #expect((chip.label.cell?.cellSize.width ?? 0) <= chip.label.bounds.width)
            try Self.expectCompleteCell(chip)
        }
    }

    @Test func adjacentLabelsAndLongDetailsRelayoutAfterTheWindowSizeChanges() throws {
        let chip = ChipWindow()
        let screen = NSRect(x: -1280, y: -100, width: 1280, height: 720)
        let texts = [
            "Rank processes by Download",
            "进程排序：CPU",
            "DNS\n来源：系统默认\n2001:4860:4860:0000:0000:0000:0000:8888\n114.114.114.114",
            "Rank processes by Memory",
            "进程排序：GPU",
        ]
        for _ in 0..<3 {
            for (index, text) in texts.enumerated() {
                let presentation = ChipWindow.presentation(
                    text, above: NSPoint(x: -1200 + index * 20, y: 500), visibleFrame: screen)
                chip.prepare(presentation)
                // AppKit aligns borderless window origins to backing pixels;
                // the label's full dimensions must survive that harmless shift.
                let pixel = 1 / chip.backingScaleFactor
                #expect(chip.frame.size == presentation.frame.size)
                #expect(abs(chip.frame.minX - presentation.frame.minX) <= pixel)
                #expect(abs(chip.frame.minY - presentation.frame.minY) <= pixel)
                #expect(chip.label.frame == presentation.textFrame)
                #expect(chip.label.stringValue == text)
                try Self.expectCompleteCell(chip)
            }
        }
    }

    @Test func wrappedCellsFitAtEveryScreenEdge() throws {
        let chip = ChipWindow()
        let text = "进程排序：下载\nRank processes by Download"
        for screen in [
            NSRect(x: 0, y: 24, width: 180, height: 300),
            NSRect(x: -1920, y: -200, width: 1920, height: 1080),
        ] {
            let usable = screen.insetBy(dx: PanelStyle.chipScreenInset, dy: PanelStyle.chipScreenInset)
            for x in [screen.minX, screen.midX, screen.maxX] {
                for y in [screen.minY, screen.midY, screen.maxY] {
                    let presentation = ChipWindow.presentation(text, above: NSPoint(x: x, y: y), visibleFrame: screen)
                    #expect(presentation.text == text)
                    #expect(presentation.omittedLines == 0)
                    #expect(usable.contains(presentation.frame))
                    chip.prepare(presentation)
                    try Self.expectCompleteCell(chip)
                }
            }
        }
    }

    @Test func aHiddenParentCannotLeaveAnOrphanTooltip() {
        let parent = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 300, height: 400), styleMask: [.borderless], backing: .buffered, defer: false)
        let chip = ChipWindow()
        #expect(!parent.isVisible)
        chip.show("进程排序：CPU", above: NSPoint(x: 150, y: 300), parent: parent)
        #expect(!chip.isVisible)
        #expect(parent.childWindows?.contains(chip) != true)
    }
}
