@testable import Honbako
import SwiftUI
import UIKit
import Vision
import XCTest

@MainActor
final class HonbakoWidgetDesignTests: XCTestCase {
    func testWidgetDesignsInLightDarkAndLargeText() throws {
        for dark in [false, true] {
            let snapshot = HonbakoWidgetSnapshot.preview
            var long = snapshot
            long.updates = (1...6).map { .init(sourceID: "preview", mangaID: "\($0)", title: "Book \($0) of a Long Shelf of Books to Read", chapter: "Chapter \($0)", updateCount: $0) }
            long.readingDays[6].seconds = 5100
            var locked = snapshot
            locked.proExpiresAt = nil
            let view = VStack(alignment: .leading, spacing: 16) {
                HStack(spacing: 16) {
                    HonbakoResumeWidgetView(snapshot: snapshot).widgetShape(170, 170)
                    HonbakoReadingTimeWidgetView(snapshot: snapshot, date: snapshot.generatedAt).widgetShape(170, 170)
                }
                HonbakoResumeWidgetView(snapshot: snapshot, expanded: true).widgetShape(356, 170)
                HonbakoReadingTimeWidgetView(snapshot: long, date: snapshot.generatedAt, expanded: true).widgetShape(356, 170)
                HonbakoUpdatesWidgetView(snapshot: snapshot, date: snapshot.generatedAt).widgetShape(356, 170)
                HonbakoUpdatesWidgetView(snapshot: long, date: snapshot.generatedAt, large: true).widgetShape(356, 372)
                HStack(spacing: 16) {
                    HonbakoReadingTimeWidgetView(snapshot: locked, date: snapshot.generatedAt).widgetShape(170, 170)
                    HonbakoResumeWidgetView(snapshot: .empty).widgetShape(170, 170)
                }
                HStack(spacing: 16) {
                    HonbakoResumeWidgetView(snapshot: snapshot).widgetShape(141, 141)
                    HonbakoReadingTimeWidgetView(snapshot: long, date: snapshot.generatedAt).widgetShape(141, 141)
                }
                HonbakoUpdatesWidgetView(snapshot: long, date: snapshot.generatedAt).widgetShape(292, 141)
            }
            .padding(24)
            .background(Color(uiColor: .systemGroupedBackground))
            .environment(\.colorScheme, dark ? .dark : .light)
            let renderer = ImageRenderer(content: view)
            renderer.scale = 2
            let image = try XCTUnwrap(renderer.uiImage)
            let attachment = XCTAttachment(image: image)
            attachment.name = dark ? "widgets-dark" : "widgets-light"
            attachment.lifetime = .keepAlways
            add(attachment)
            let request = VNRecognizeTextRequest()
            try VNImageRequestHandler(cgImage: try XCTUnwrap(image.cgImage)).perform([request])
            let text = (request.results ?? []).compactMap { $0.topCandidates(1).first?.string }.joined(separator: " ").lowercased()
            XCTAssertTrue(text.contains("continue reading") && text.contains("reading time") && text.contains("new chapters"), text)
            XCTAssertTrue(text.contains("24 min") && text.contains("1h 25m"), text)
            XCTAssertTrue(text.contains("paper moon"), text)
        }
        var long = HonbakoWidgetSnapshot.preview
        long.resume?.title = "The Remarkably Long Chronicle of a Paper Moon Rising"
        for size in [DynamicTypeSize.large, .xxxLarge, .accessibility1] {
            let renderer = ImageRenderer(content: HonbakoResumeWidgetView(snapshot: long, expanded: true)
                .padding(16).frame(width: 356, height: 170)
                .background(Color(uiColor: .secondarySystemGroupedBackground))
                .environment(\.dynamicTypeSize, size).environment(\.colorScheme, .dark))
            renderer.scale = 2
            let image = try XCTUnwrap(renderer.uiImage)
            let attachment = XCTAttachment(image: image)
            attachment.name = "resume-medium-dark-\(size)"
            attachment.lifetime = .keepAlways
            add(attachment)
            let request = VNRecognizeTextRequest()
            try VNImageRequestHandler(cgImage: try XCTUnwrap(image.cgImage)).perform([request])
            let text = (request.results ?? []).compactMap { $0.topCandidates(1).first?.string }.joined(separator: " ").lowercased()
            XCTAssertTrue(text.contains("remarkably"), "\(size): \(text)")
        }
        let empty = HonbakoWidgetSnapshot.empty
        let renderer = ImageRenderer(content: HStack {
            HonbakoResumeWidgetView(snapshot: empty).padding(16).frame(width: 170, height: 170)
            HonbakoReadingTimeWidgetView(snapshot: empty, date: .now).padding(16).frame(width: 170, height: 170)
        }.environment(\.dynamicTypeSize, .accessibility1))
        XCTAssertNotNil(renderer.uiImage)
    }
}

extension HonbakoWidgetDesignTests {
    func testShelfInLightAndDark() throws {
        let snapshot = HonbakoWidgetSnapshot.preview
        var few = snapshot
        few.shelf = Array((snapshot.shelf ?? []).prefix(3))
        for dark in [false, true] {
            let view = VStack(spacing: 16) {
                HonbakoShelfWidgetView(snapshot: snapshot).widgetShape(356, 170)
                HonbakoShelfWidgetView(snapshot: snapshot, large: true).widgetShape(356, 372)
                HonbakoShelfWidgetView(snapshot: few).widgetShape(292, 141)
                HonbakoShelfWidgetView(snapshot: .empty).widgetShape(356, 170)
            }
            .padding(24)
            .background(Color(uiColor: .systemGroupedBackground))
            .environment(\.colorScheme, dark ? .dark : .light)
            let renderer = ImageRenderer(content: view)
            renderer.scale = 3
            let image = try XCTUnwrap(renderer.uiImage)
            let attachment = XCTAttachment(image: image)
            attachment.name = dark ? "shelf-dark" : "shelf-light"
            attachment.lifetime = .keepAlways
            add(attachment)
            let request = VNRecognizeTextRequest()
            try VNImageRequestHandler(cgImage: try XCTUnwrap(image.cgImage)).perform([request])
            let text = (request.results ?? []).compactMap { $0.topCandidates(1).first?.string }.joined(separator: " ").lowercased()
            XCTAssertTrue(text.contains("library") && text.contains("no books yet"), text)
        }
    }

    func testTheBackdropBlursTheCoversWithoutBands() throws {
        let covers = try [UIColor.red, .blue].map { color in
            try XCTUnwrap(UIGraphicsImageRenderer(size: CGSize(width: 32, height: 48)).image { context in
                color.setFill()
                context.fill(CGRect(x: 0, y: 0, width: 32, height: 48))
            }.cgImage)
        }
        let blur = try XCTUnwrap(HonbakoShelfBackdrop.blur(of: covers))
        let data = try XCTUnwrap(blur.dataProvider?.data as Data?)
        let row = blur.bytesPerRow * (blur.height / 2)
        let reds = (0..<blur.width).map { Int(data[row + $0 * 4 + 1]) }, blues = (0..<blur.width).map { Int(data[row + $0 * 4 + 3]) }
        for channel in [reds, blues] { XCTAssertLessThan(zip(channel, channel.dropFirst()).map { abs($0 - $1) }.max() ?? 0, 12) }
        XCTAssertGreaterThan(reds[0], blues[0])
        XCTAssertGreaterThan(blues[blur.width - 1], reds[blur.width - 1])
        XCTAssertNil(HonbakoShelfBackdrop.blur(of: []))
    }

    func testAHardbacksPrintStandsBesideItsClothOnTheSameLine() {
        let tile = HonbakoWidgetSnapshot.Binding.tile
        let paperback = HonbakoWidgetSnapshot.Binding().print
        XCTAssertEqual(paperback, CGRect(origin: .zero, size: tile))
        for onRight in [false, true] {
            let print = HonbakoWidgetSnapshot.Binding(isHardback: true, spineOnRight: onRight).print
            XCTAssertEqual(print.maxY, tile.height, accuracy: 0.001)
            XCTAssertEqual(onRight ? print.minX : print.maxX, onRight ? 0 : tile.width, accuracy: 0.001)
            XCTAssertEqual(print.width / print.height, tile.width / tile.height, accuracy: 0.001)
        }
    }
}

private extension View {
    func widgetShape(_ width: CGFloat, _ height: CGFloat) -> some View {
        padding(16).frame(width: width, height: height)
            .background(Color(uiColor: .secondarySystemGroupedBackground), in: .rect(cornerRadius: 24))
    }
}
