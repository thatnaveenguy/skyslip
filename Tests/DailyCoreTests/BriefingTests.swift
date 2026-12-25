import Foundation
import XCTest
@testable import DailyCore

final class BriefingTests: XCTestCase {
    private func day() throws -> Feed.Day {
        let url = try XCTUnwrap(Bundle.module.url(forResource: "latest", withExtension: "json", subdirectory: "Fixtures"))
        return try Feed.decode(Data(contentsOf: url)).latest
    }

    func testReadsEveryItemInPageOrder() throws {
        let day = try day()
        let briefing = Briefing(day: day)
        XCTAssertEqual(briefing.date, "2026-11-29")
        XCTAssertEqual(briefing.stories.map(\.card), day.cards.map(\.id))
        XCTAssertEqual(briefing.stories.map(\.section), day.cards.map(\.section.heading))
        XCTAssertEqual(briefing.story(forCard: 3), 3)
    }

    func testOpensWithTheDateAndCounts() throws {
        let briefing = Briefing(day: try day())
        let prompts = briefing.stories.filter(\.isPrompt).count
        XCTAssertGreaterThan(prompts, 0)
        XCTAssertEqual(briefing.opening, "Daily AI news for Sunday, 29 November. \(briefing.stories.count - prompts) stories and \(prompts) prompts.")
        XCTAssertEqual(briefing.closing, "That's the Daily for Sunday.")
    }

    func testFromTheTopSaysTheOpeningThenEachSectionOnceThenTheClosing() throws {
        let briefing = Briefing(day: try day())
        let lines = briefing.lines(from: nil)
        XCTAssertEqual(lines.first?.text, briefing.opening)
        XCTAssertNil(lines.first?.story)
        XCTAssertEqual(lines.first?.pauseAfter, Briefing.Pause.afterOpening)
        XCTAssertEqual(lines.last?.text, briefing.closing)
        XCTAssertEqual(lines[1].text, "Top story.")
        XCTAssertEqual(lines[1].story, 0)
        // Each section's name once, in order.
        let sections = lines.filter { line in briefing.stories.contains { "\($0.section)." == line.text } }.map(\.text)
        XCTAssertEqual(sections, ["Top story.", "Builders.", "Model launches.", "Product launches.", "Business.", "Prompts of the day."])
        // Every story is said, in order.
        XCTAssertEqual(Array(Set(lines.compactMap(\.story))).sorted(), Array(briefing.stories.indices))
        XCTAssertEqual(lines.compactMap(\.story), lines.compactMap(\.story).sorted())
    }

    func testAStoryIsItsHeadlineThenItsGistWithAPauseBetweenStories() throws {
        let day = try day()
        let briefing = Briefing(day: day)
        let item = day.cards[0].item
        let lines = briefing.lines(from: nil).filter { $0.story == 0 }
        XCTAssertEqual(lines.map(\.text), ["Top story.", Briefing.spoken(item.title), Briefing.spoken(try XCTUnwrap(item.gist))])
        XCTAssertEqual(lines.map(\.pauseAfter), [Briefing.Pause.afterSection, Briefing.Pause.afterHeadline, Briefing.Pause.betweenStories])
    }

    func testAPromptIsOnlyItsGist() throws {
        let day = try day()
        let briefing = Briefing(day: day)
        let index = try XCTUnwrap(briefing.stories.firstIndex(where: \.isPrompt))
        let item = day.cards[index].item
        let said = briefing.lines(from: nil).filter { $0.story == index }.map(\.text)
        XCTAssertEqual(said, ["Prompts of the day.", Briefing.spoken(try XCTUnwrap(item.gist))])
        XCTAssertFalse(said.joined().contains(item.title))
    }

    func testJumpingIntoASectionSaysItsName() throws {
        let briefing = Briefing(day: try day())
        let builders = briefing.stories.indices.filter { briefing.stories[$0].section == "Builders" }
        let second = builders[1]
        let lines = briefing.lines(from: second)
        XCTAssertEqual(lines.first?.text, "Builders.")
        XCTAssertEqual(lines.first?.story, second)
        XCTAssertFalse(lines.contains { $0.text == briefing.opening })
        XCTAssertEqual(lines.filter { $0.text == "Builders." }.count, 1, "not again for the rest of the section")
    }

    func testNextAndPrevious() throws {
        let briefing = Briefing(day: try day())
        let last = briefing.stories.count - 1
        XCTAssertEqual(briefing.next(after: nil), 0, "from the opening line to the first story")
        XCTAssertEqual(briefing.next(after: 0), 1)
        XCTAssertNil(briefing.next(after: last), "nothing after the last")

        XCTAssertEqual(briefing.previous(from: 4, elapsed: 1), 3, "just started: the one before")
        XCTAssertEqual(briefing.previous(from: 4, elapsed: 10), 4, "well into it: back to its start")
        XCTAssertNil(briefing.previous(from: 0, elapsed: 1), "first story, just started: back to the top")
        XCTAssertEqual(briefing.previous(from: 0, elapsed: 10), 0)
        XCTAssertNil(briefing.previous(from: nil, elapsed: 10), "during the opening: back to the top")
    }

    func testSpokenText() {
        XCTAssertEqual(Briefing.spoken("Use `git push`\nnow"), "Use git push now.")
        XCTAssertEqual(Briefing.spoken("merged 7x more and 2.5x faster"), "merged 7 times more and 2.5 times faster.")
        XCTAssertEqual(Briefing.spoken("Is it out?"), "Is it out?")
        XCTAssertEqual(Briefing.spoken("x86 and 4x4 stay"), "x86 and 4x4 stay.")
    }

    // MARK: Voices

    private let stock: [VoicePicker.Voice] = [
        .init(identifier: "com.apple.voice.super-compact.en-US.Samantha", name: "Samantha", language: "en-US", quality: 1),
        .init(identifier: "com.apple.voice.super-compact.en-GB.Daniel", name: "Daniel", language: "en-GB", quality: 1),
        .init(identifier: "com.apple.voice.super-compact.en-IN.Rishi", name: "Rishi", language: "en-IN", quality: 1),
        .init(identifier: "com.apple.eloquence.en-US.Eddy", name: "Eddy", language: "en-US", quality: 1),
        .init(identifier: "com.apple.speech.synthesis.voice.Fred", name: "Fred", language: "en-US", quality: 1),
        .init(identifier: "com.apple.speech.synthesis.voice.Bubbles", name: "Bubbles", language: "en-US", quality: 1, isNovelty: true),
        .init(identifier: "com.apple.voice.compact.fr-FR.Thomas", name: "Thomas", language: "fr-FR", quality: 1),
    ]
    private let defaults: Set = ["com.apple.voice.super-compact.en-US.Samantha", "com.apple.voice.super-compact.en-GB.Daniel",
                                 "com.apple.voice.super-compact.en-IN.Rishi"]

    func testAStockMacGetsItsOwnEnglishsDefaultVoice() {
        XCTAssertEqual(VoicePicker.best(of: stock, preferredLanguage: "en-US", systemDefaults: defaults)?.name, "Samantha")
        XCTAssertEqual(VoicePicker.best(of: stock, preferredLanguage: "en-GB", systemDefaults: defaults)?.name, "Daniel")
        XCTAssertEqual(VoicePicker.best(of: stock, preferredLanguage: "en_IN", systemDefaults: defaults)?.name, "Rishi")
        XCTAssertEqual(VoicePicker.best(of: stock, preferredLanguage: "fr-FR", systemDefaults: defaults)?.name, "Samantha",
                       "the Daily is in English, so not a French voice")
    }

    func testPrefersPremiumThenEnhancedOverTheRegion() {
        let enhanced = VoicePicker.Voice(identifier: "com.apple.voice.enhanced.en-GB.Serena", name: "Serena", language: "en-GB", quality: 2)
        let premium = VoicePicker.Voice(identifier: "com.apple.voice.premium.en-US.Zoe", name: "Zoe", language: "en-US", quality: 3)
        XCTAssertEqual(VoicePicker.best(of: stock + [enhanced], preferredLanguage: "en-US", systemDefaults: defaults)?.name, "Serena")
        XCTAssertEqual(VoicePicker.best(of: stock + [enhanced, premium], preferredLanguage: "en-GB", systemDefaults: defaults)?.name, "Zoe")
        let ownPremium = VoicePicker.Voice(identifier: "com.apple.voice.premium.en-GB.Jamie", name: "Jamie", language: "en-GB", quality: 3)
        XCTAssertEqual(VoicePicker.best(of: stock + [premium, ownPremium], preferredLanguage: "en-GB", systemDefaults: defaults)?.name, "Jamie",
                       "equal quality: their own English")
    }

    func testNeverPicksNoveltyOrPersonalVoices() {
        let voices: [VoicePicker.Voice] = [
            .init(identifier: "a", name: "Bubbles", language: "en-US", quality: 3, isNovelty: true),
            .init(identifier: "b", name: "Me", language: "en-US", quality: 3, isPersonal: true),
            .init(identifier: "c", name: "Plain", language: "en-US", quality: 1),
        ]
        XCTAssertEqual(VoicePicker.best(of: voices, preferredLanguage: "en-US", systemDefaults: [])?.name, "Plain")
        XCTAssertNil(VoicePicker.best(of: [], preferredLanguage: "en-US", systemDefaults: []))
    }
}
