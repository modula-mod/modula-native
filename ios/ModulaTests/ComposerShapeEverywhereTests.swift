import Foundation
import XCTest
@testable import Modula

// Composer Slice D — the shape-everywhere planner. Pure rules only; no
// network. Each destination is judged on the contract it really speaks
// (see the audit in ComposerShapeEverywhere.swift): a draft that would
// lose a poll, an attachment or its audience is refused with the reason,
// never stripped or widened quietly, and no plan sends anything.
final class ComposerShapeEverywhereTests: XCTestCase {
    private func draft(
        text: String = "Hello Modula",
        audience: AudienceSelection = .everyone
    ) -> CreationDraft {
        var value = CreationDraft.fresh(kind: .post, accountID: "account-1", audience: audience)
        value.text = text
        return value
    }

    private func media(_ kind: CreationMedia.Kind, id: String = UUID().uuidString) -> CreationMedia {
        CreationMedia(id: id, kind: kind, filename: "\(id).bin", altText: "",
                      pixelWidth: 100, pixelHeight: 100, byteCount: 10,
                      duration: nil, sensitive: false,
                      mimeType: kind == .video ? "video/mp4" : "image/jpeg")
    }

    private func poll(hours: Int = 24) -> PollDraft {
        PollDraft(question: "Which one?",
                  options: [.init(id: "a", text: "First"), .init(id: "b", text: "Second")],
                  durationHours: hours, allowsMultiple: false)
    }

    private func plan(
        _ destination: ComposerDestination,
        _ draft: CreationDraft,
        postProblem: String? = nil,
        storyCreate: Bool = true,
        channelsEnabled: Bool = true,
        inMailSend: Bool = true
    ) -> ComposerShapePlan {
        ComposerShapePlanner.plan(destination, draft: draft, postProblem: postProblem,
                                  storyCreate: storyCreate, channelsEnabled: channelsEnabled,
                                  inMailSend: inMailSend)
    }

    func testEveryDestinationGetsItsOwnPlan() {
        let plans = ComposerShapePlanner.plans(for: draft(), postProblem: nil,
                                               storyCreate: true, channelsEnabled: true, inMailSend: true)
        XCTAssertEqual(plans.map(\.destination), [.post, .story, .channel, .inMail])
    }

    func testPostCarriesTheComposersOwnValidationAndAudience() {
        let value = draft(audience: .followers)
        XCTAssertTrue(plan(.post, value).canSend)
        XCTAssertTrue(plan(.post, value).audienceLine.contains("Followers"))
        XCTAssertEqual(plan(.post, value, postProblem: "Add a poll question.").blockedReason,
                       "Add a poll question.")
    }

    func testStoryIsOnePhotoWithTheWordsAsCaption() {
        var value = draft()
        value.media = [media(.image)]
        let story = plan(.story, value)
        XCTAssertTrue(story.canSend)
        XCTAssertTrue(story.carriedLine.contains("caption"))
        XCTAssertEqual(ComposerShapePlanner.storyVisibility(for: .everyone), "public")
        XCTAssertEqual(ComposerShapePlanner.storyVisibility(for: .followers), "followers")
    }

    func testStoryNeverWidensAPrivateDraftOrDropsAnything() {
        var onlyMe = draft(audience: .onlyMe)
        onlyMe.media = [media(.image)]
        XCTAssertNil(ComposerShapePlanner.storyVisibility(for: .onlyMe))
        XCTAssertTrue(plan(.story, onlyMe).blockedReason?.contains("Only Me") == true)

        var two = draft()
        two.media = [media(.image), media(.image)]
        XCTAssertNotNil(plan(.story, two).blockedReason)

        var video = draft()
        video.media = [media(.video)]
        XCTAssertNotNil(plan(.story, video).blockedReason)

        var withPoll = draft()
        withPoll.media = [media(.image)]
        withPoll.poll = poll()
        XCTAssertTrue(plan(.story, withPoll).blockedReason?.contains("poll") == true)

        XCTAssertNotNil(plan(.story, draft()).blockedReason)
        var photo = draft()
        photo.media = [media(.image)]
        XCTAssertNotNil(plan(.story, photo, storyCreate: false).blockedReason)
    }

    func testChannelCarriesWordsMediaOrTheLivingPoll() {
        XCTAssertTrue(plan(.channel, draft()).canSend)

        var photo = draft()
        photo.media = [media(.image)]
        XCTAssertTrue(plan(.channel, photo).canSend)

        var withPoll = draft(text: "")
        withPoll.poll = poll()
        let channel = plan(.channel, withPoll)
        XCTAssertTrue(channel.canSend)
        XCTAssertTrue(channel.carriedLine.contains("vote"))

        var both = draft()
        both.media = [media(.image)]
        both.poll = poll()
        XCTAssertNotNil(plan(.channel, both).blockedReason)
        // The post can carry both, and the refusal says so.
        XCTAssertTrue(plan(.post, both).canSend)
    }

    func testChannelRefusesWhatItsContractCannotHold() {
        var many = draft()
        many.media = [media(.image), media(.video)]
        XCTAssertNotNil(plan(.channel, many).blockedReason)

        var file = draft()
        file.media = [media(.pdf)]
        XCTAssertNotNil(plan(.channel, file).blockedReason)

        let long = draft(text: String(repeating: "a", count: ComposerShapePlanner.channelTextLimit + 1))
        XCTAssertTrue(plan(.channel, long).blockedReason?.contains("will not be cut") == true)

        var unfinished = draft(text: "")
        unfinished.poll = PollDraft(question: "Which one?",
                                    options: [.init(id: "a", text: "First"), .init(id: "b", text: "")],
                                    durationHours: 24, allowsMultiple: false)
        XCTAssertNotNil(plan(.channel, unfinished).blockedReason)

        XCTAssertNotNil(plan(.channel, draft(text: "")).blockedReason)
        XCTAssertNotNil(plan(.channel, draft(), channelsEnabled: false).blockedReason)
    }

    func testChannelNamesItsPublicAudienceAgainstANarrowerPost() {
        let narrow = plan(.channel, draft(audience: .onlyMe))
        XCTAssertTrue(narrow.audienceLine.contains("Public"))
        XCTAssertTrue(narrow.warnings.contains { $0.contains("Wider") })
        XCTAssertTrue(plan(.channel, draft()).warnings.isEmpty)
    }

    func testChannelPollKeepsThePostPollLimits() throws {
        var value = draft(text: "")
        value.poll = poll(hours: 24 * 30)
        let now = Date()
        let channelPoll = try XCTUnwrap(ComposerShapePlanner.channelPoll(for: value, now: now))
        XCTAssertEqual(channelPoll.trimmedQuestion, "Which one?")
        XCTAssertEqual(channelPoll.trimmedOptions, ["First", "Second"])
        // Capped inside the server's seven days, exactly as the post poll.
        XCTAssertEqual(channelPoll.closesAt.timeIntervalSince(now), TimeInterval(167 * 3_600), accuracy: 1)
        XCTAssertTrue(channelPoll.isValid)
    }

    func testInMailIsWordsToOnePersonAndStripsNothing() {
        let mail = plan(.inMail, draft())
        XCTAssertTrue(mail.canSend)
        XCTAssertTrue(mail.audienceLine.contains("One person"))

        var photo = draft()
        photo.media = [media(.image)]
        XCTAssertTrue(plan(.inMail, photo).blockedReason?.contains("attachments") == true)

        var withPoll = draft()
        withPoll.poll = poll()
        XCTAssertNotNil(plan(.inMail, withPoll).blockedReason)
        XCTAssertNotNil(plan(.inMail, draft(text: "")).blockedReason)
        XCTAssertNotNil(plan(.inMail, draft(), inMailSend: false).blockedReason)
    }

    func testActingIdentityPostsOnlyAsAPost() {
        var value = draft()
        value.media = [media(.image)]
        value.actingActorId = "page-1"
        XCTAssertTrue(plan(.post, value).canSend)
        XCTAssertTrue(plan(.channel, value).blockedReason?.contains("paused") == true)
        XCTAssertTrue(plan(.story, value).blockedReason?.contains("primary identity") == true)
        var words = draft()
        words.actingActorId = "page-1"
        XCTAssertTrue(plan(.inMail, words).blockedReason?.contains("primary identity") == true)
    }

    func testStructuredLinkIsRefusedEverywhereRatherThanLeftBehind() {
        var value = draft()
        value.link = LinkDraft(urlString: "https://example.com", title: nil, description: nil,
                               domain: "example.com", imageURLString: nil, previewFromServer: false)
        for destination in ComposerDestination.allCases {
            XCTAssertTrue(plan(destination, value).blockedReason?.contains("structured link") == true,
                          "\(destination) must not quietly drop the link")
        }
    }

    func testScheduledPostSendsNowhereElseQuietly() {
        var value = draft()
        value.scheduledAt = Date().addingTimeInterval(3_600)
        XCTAssertTrue(plan(.post, value).audienceLine.contains("scheduled"))
        for destination in [ComposerDestination.channel, .inMail] {
            XCTAssertTrue(plan(destination, value).warnings.contains { $0.contains("sends now") })
        }
    }

    func testSuggestedSubjectIsTheFirstLineInsideTheLimit() {
        XCTAssertEqual(ComposerShapePlanner.suggestedSubject(for: draft(text: "News\nThe rest")), "News")
        let long = draft(text: String(repeating: "a", count: 300))
        XCTAssertEqual(ComposerShapePlanner.suggestedSubject(for: long).count, 180)
        XCTAssertNil(InMailValidation.subject(ComposerShapePlanner.suggestedSubject(for: long)))
    }
}
