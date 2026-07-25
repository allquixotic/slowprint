import Foundation
import SlowprintCUPS
import Testing

@Suite("V24 destination imageable area")
struct TestV24_DestinationImageableArea {
    @Test
    func generatedDescriptorMirrorsDestinationGeometryExactly() throws {
        let letter = PrinterMediaGeometry(
            ppdName: "Letter",
            displayName: "US Letter",
            widthPoints: 612,
            heightPoints: 792,
            leftMarginPoints: 11.9906,
            bottomMarginPoints: 11.9906,
            rightMarginPoints: 11.9906,
            topMarginPoints: 11.9906
        )
        let a4 = PrinterMediaGeometry(
            ppdName: "A4",
            displayName: "A4",
            widthPoints: 595.2756,
            heightPoints: 841.8898,
            leftMarginPoints: 20,
            bottomMarginPoints: 24,
            rightMarginPoints: 22,
            topMarginPoints: 26
        )

        let descriptor = try SlowprintQueueDescriptor.make(
            media: [letter, a4],
            defaultMediaName: "Letter"
        )
        let text = try #require(String(data: descriptor, encoding: .isoLatin1))

        #expect(
            text.contains(
                "*ImageableArea Letter: \"11.9906 11.9906 600.0094 780.0094\""
            )
        )
        #expect(
            text.contains(
                "*ImageableArea A4: \"20.0000 24.0000 573.2756 815.8898\""
            )
        )
        #expect(!text.contains("*ImageableArea Letter: \"18 36 594 756\""))

        // The reported binder reprint pages are 603×783 points. Preview rounds
        // this 97.52% fit to the same 98% shown by direct HP printing.
        let binderFitPercent = min(
            (
                letter.widthPoints
                    - letter.leftMarginPoints
                    - letter.rightMarginPoints
            ) / 603,
            (
                letter.heightPoints
                    - letter.bottomMarginPoints
                    - letter.topMarginPoints
            ) / 783
        ) * 100
        #expect(binderFitPercent.rounded() == 98)
    }

    @Test
    func invalidDestinationGeometryCannotCreateUnsafeDescriptor() {
        let invalid = PrinterMediaGeometry(
            ppdName: "Letter",
            displayName: "US Letter",
            widthPoints: 612,
            heightPoints: 792,
            leftMarginPoints: 400,
            bottomMarginPoints: 12,
            rightMarginPoints: 300,
            topMarginPoints: 12
        )

        #expect(throws: QueueDescriptorError.invalidGeometry("Letter")) {
            try SlowprintQueueDescriptor.make(
                media: [invalid],
                defaultMediaName: "Letter"
            )
        }
    }
}
