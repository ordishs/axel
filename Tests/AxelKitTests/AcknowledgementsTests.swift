import AxelKit
import XCTest

final class AcknowledgementsTests: XCTestCase {
    private var repoRoot: URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
    }

    func testPartsSplitTheTextAtEachHeading() {
        let text = "# Acknowledgements\n\nIntro.\n\n## First\n\nhttps://example.com/first\n\n```\nMIT License\n```\n\n## Second\n\nBody of the second part.\n"

        let parts = Acknowledgements.parts(of: text)

        XCTAssertEqual(parts, [
            AcknowledgementPart(title: "First", body: "https://example.com/first\n\nMIT License"),
            AcknowledgementPart(title: "Second", body: "Body of the second part."),
        ])
    }

    func testAHeadingInsideALicenceTextStartsNoNewPart() {
        let text = "## Only\n\n```\nLine one\n## Not a heading\nLine three\n```\n"

        let parts = Acknowledgements.parts(of: text)

        XCTAssertEqual(parts, [AcknowledgementPart(title: "Only", body: "Line one\n## Not a heading\nLine three")])
    }

    func testTextWithNoHeadingHasNoParts() {
        XCTAssertEqual(Acknowledgements.parts(of: ""), [])
        XCTAssertEqual(Acknowledgements.parts(of: "Only an introduction.\n"), [])
    }

    func testTextComesFromTheFileInTheFolder() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)

        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }

        XCTAssertNil(Acknowledgements.text(in: folder))
        XCTAssertNil(Acknowledgements.text(in: nil))

        try "## Part\n\nBody.\n".write(to: folder.appendingPathComponent(Acknowledgements.fileName), atomically: true, encoding: .utf8)

        XCTAssertEqual(Acknowledgements.text(in: folder), "## Part\n\nBody.\n")
    }

    func testTheFileOfTheRepoNamesEachResolvedDependency() throws {
        let text = try XCTUnwrap(Acknowledgements.text(in: repoRoot))
        let resolved = try JSONSerialization.jsonObject(with: Data(contentsOf: repoRoot.appendingPathComponent("Package.resolved"))) as? [String: Any]
        let pins = try XCTUnwrap(resolved?["pins"] as? [[String: Any]])

        XCTAssertFalse(pins.isEmpty)

        for pin in pins {
            var location = try XCTUnwrap(pin["location"] as? String)

            if location.hasSuffix(".git") {
                location.removeLast(4)
            }

            XCTAssertTrue(text.contains(location + "\n"), "No acknowledgement for \(location)")
        }
    }

    func testEachPartOfTheRepoFileHasALicenceOrACopyright() throws {
        let text = try XCTUnwrap(Acknowledgements.text(in: repoRoot))
        let parts = Acknowledgements.parts(of: text)

        XCTAssertEqual(Set(parts.map(\.title)).count, parts.count)
        XCTAssertEqual(parts.filter { $0.title == "Apache License, Version 2.0" }.count, 1)

        for part in parts {
            let named = part.body.contains("Copyright") || part.body.contains("Apache License")

            XCTAssertTrue(named, "\(part.title) has no licence and no copyright")
        }

        for part in parts where part.body.contains("The full text is at the end of this file.") {
            XCTAssertTrue(part.body.contains("Licence: Apache License, Version 2.0."), part.title)
        }
    }
}
