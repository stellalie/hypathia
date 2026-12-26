import XCTest
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
@testable import HypathiaCore

final class CoreTests: XCTestCase {
    let t0 = Date(timeIntervalSince1970: 0)
    func body(_ r: URLRequest) throws -> [String: Any] {
        try XCTUnwrap(JSONSerialization.jsonObject(with: XCTUnwrap(r.httpBody)) as? [String: Any])
    }
    func reply(_ text: String, stop: String = "end_turn") throws -> Data {
        try JSONSerialization.data(withJSONObject: ["stop_reason": stop, "content": [["type": "thinking", "thinking": ""], ["type": "text", "text": text]]])
    }

    func testDueAfterEnoughWordsButNotTooOften() {
        var t = Transcript()
        XCTAssertFalse(t.isDue(at: t0))
        t.add(String(repeating: "word ", count: 40), who: "Call", at: t0)
        XCTAssertTrue(t.isDue(at: t0))
        t.commit(t.take(at: t0))
        t.add(String(repeating: "word ", count: 90), who: "Call", at: t0 + 5)
        XCTAssertFalse(t.isDue(at: t0 + 29))
        XCTAssertTrue(t.isDue(at: t0 + 30))
    }
    func testShortRemarkIsNotForgotten() {
        var t = Transcript()
        t.add("Friday then", who: "Call", at: t0)
        XCTAssertFalse(t.isDue(at: t0 + 59)); XCTAssertTrue(t.isDue(at: t0 + 60))
    }
    func testFailedUpdateKeepsWordsInOrder() {
        var t = Transcript()
        t.add("At 10:30 we ship", who: "Call", at: t0); t.add("okay", who: "Me", at: t0)
        let p = t.take(at: t0)
        t.add("next topic", who: "Call", at: t0 + 1)
        t.restore(p, at: t0 + 2)
        XCTAssertEqual(t.pending, "Call: At 10:30 we ship\nMe: okay\nCall: next topic")
        XCTAssertTrue(t.sent.isEmpty)
    }
    func testUpdateRequest() throws {
        let r = try ClaudeAPI.updateRequest(route: .anthropic(key: "k"), notes: "a\n\n b ", sent: ["Call: one", "Call: two"], new: "Call: \"three\"", screen: nil)
        XCTAssertEqual(r.value(forHTTPHeaderField: "x-api-key"), "k")
        let b = try body(r)
        XCTAssertEqual(b["model"] as? String, "claude-opus-5-6")
        let sys = try XCTUnwrap((b["system"] as? [[String: Any]])?.first?["text"] as? String)
        XCTAssertTrue(sys.contains("1. a\n2. b"))
        let c = try XCTUnwrap(((b["messages"] as? [[String: Any]])?.first)?["content"] as? [[String: Any]])
        XCTAssertEqual(c.count, 4)
        XCTAssertNotNil(c[2]["cache_control"]); XCTAssertNil(c[1]["cache_control"]); XCTAssertNil(c[3]["cache_control"])
        XCTAssertTrue((c[3]["text"] as? String ?? "").contains("\"three\""))
    }
    func testBedrockRequest() throws {
        let r = try ClaudeAPI.updateRequest(route: .bedrock(key: "k", region: "ap-southeast-2"), notes: "", sent: ["Call: one"], new: "Call: two", screen: nil)
        XCTAssertEqual(r.url?.absoluteString, "https://bedrock-runtime.ap-southeast-2.amazonaws.com/model/au.anthropic.claude-opus-5-5/invoke")
        XCTAssertEqual(r.value(forHTTPHeaderField: "Authorization"), "Bearer k")
        XCTAssertNil(r.value(forHTTPHeaderField: "x-api-key"))
        let b = try body(r)
        XCTAssertEqual(b["anthropic_version"] as? String, "bedrock-2023-05-31")
        XCTAssertNil(b["model"]); XCTAssertNil(b["fallbacks"])
        XCTAssertNotNil((b["output_config"] as? [String: Any])?["format"])
        XCTAssertThrowsError(try ClaudeAPI.updateRequest(route: .bedrock(key: "k", region: "evil.com/"), notes: "", sent: [], new: "x", screen: nil))
        XCTAssertThrowsError(try ClaudeAPI.text(status: 403, data: Data(#"{"message":"expired token"}"#.utf8))) {
            XCTAssertTrue(($0 as? HelperError)?.message.contains("expired token") == true)
        }
    }
    func testScreenIsCleaned() throws {
        let s = #"{"now":"Hi","decided":[],"me":[],"nodes":[{"id":"a","label":"A","status":"now","note":""},{"id":"a","label":"A2","status":"now","note":""}],"edges":[{"from":"a","to":"zz"}],"questions":[{"q":"Why?","why":"x","note":7}]}"#
        let out = try ClaudeAPI.screen(status: 200, data: reply(s), noteCount: 2)
        XCTAssertEqual(out.nodes.count, 1); XCTAssertTrue(out.edges.isEmpty); XCTAssertEqual(out.questions[0].note, 0)
    }
    func testBadRepliesAreErrors() throws {
        XCTAssertThrowsError(try ClaudeAPI.text(status: 200, data: reply("{", stop: "schema_enforcement_failed")))
        XCTAssertThrowsError(try ClaudeAPI.text(status: 200, data: reply("x", stop: "refusal")))
        XCTAssertThrowsError(try ClaudeAPI.text(status: 401, data: Data())) { XCTAssertTrue(($0 as? HelperError)?.fatal == true) }
        XCTAssertThrowsError(try ClaudeAPI.text(status: 529, data: Data())) { XCTAssertTrue(($0 as? HelperError)?.fatal == false) }
    }
    func testPictureGoesAfterTheCachedPart() throws {
        let r = try ClaudeAPI.updateRequest(route: .anthropic(key: "k"), notes: "", sent: ["Call: one"], new: "", screen: nil, picture: Data([1, 2]))
        let c = try XCTUnwrap(((body(r)["messages"] as? [[String: Any]])?.first)?["content"] as? [[String: Any]])
        XCTAssertEqual(c.map { $0["type"] as? String }, ["text", "text", "image", "text"])
        XCTAssertNotNil(c[1]["cache_control"])
        XCTAssertEqual((c[2]["source"] as? [String: Any])?["data"] as? String, "AQI=")
        XCTAssertTrue((c[3]["text"] as? String ?? "").contains("(nobody spoke)"))
    }
    func testPictureAloneIsDueButNotTooOften() {
        var t = Transcript()
        XCTAssertTrue(t.isDue(at: t0, newPicture: true))
        t.commit(t.take(at: t0))
        XCTAssertTrue(t.sent.isEmpty)
        XCTAssertFalse(t.isDue(at: t0 + 29, newPicture: true)); XCTAssertTrue(t.isDue(at: t0 + 30, newPicture: true))
    }

    /// A slide on the left, and a camera strip of `camera` columns on the right that never sits still.
    func window(slide: Int, tick: Int, camera: Int = 12) -> [UInt8] {
        (0..<ScreenWatch.width * ScreenWatch.height).map { i in
            let x = i % ScreenWatch.width, y = i / ScreenWatch.width
            if x >= ScreenWatch.width - camera { return UInt8((x * 31 + y * 17 + tick * 97) % 256) }
            return (x / 4 + y / 3 + slide) % (slide + 2) == 0 ? 20 : 240
        }
    }
    func testCameraIsIgnoredAndSlideChangeIsSeenOnce() {
        var w = ScreenWatch(), seen: [Int] = []
        for tick in 0..<30 where w.isNew(window(slide: tick < 15 ? 1 : 2, tick: tick)) { w.accept(); seen.append(tick) }
        XCTAssertEqual(seen.count, 2, "\(seen)")
        XCTAssertTrue(seen[0] < 15 && (15...20).contains(seen.last ?? 0), "\(seen)")
    }
    func testWaitsUntilScreenSettles() {
        var w = ScreenWatch()
        for tick in 0..<3 where w.isNew(window(slide: 1, tick: tick, camera: 0)) { w.accept() }
        XCTAssertFalse(w.isNew(window(slide: 2, tick: 3, camera: 0)))
        XCTAssertTrue(w.isNew(window(slide: 2, tick: 4, camera: 0)))
    }
    func testNotTakenPictureStaysNew() {
        var w = ScreenWatch()
        _ = w.isNew(window(slide: 1, tick: 0, camera: 0))
        XCTAssertTrue(w.isNew(window(slide: 1, tick: 1, camera: 0))); XCTAssertTrue(w.isNew(window(slide: 1, tick: 2, camera: 0)))
    }
    func testScribe() throws {
        XCTAssertEqual(Scribe.event(#"{"message_type":"committed_transcript","text":"hello"}"#), .phrase("hello"))
        XCTAssertEqual(Scribe.event(#"{"message_type":"partial_transcript","text":"hel"}"#), .other)
        guard case .failed(let e) = Scribe.event(#"{"message_type":"auth_error","error":"x"}"#) else { return XCTFail() }
        XCTAssertTrue(e.fatal)
        let j = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(Scribe.chunk(Data([1, 2])).utf8)) as? [String: Any])
        XCTAssertEqual(j["audio_base_64"] as? String, "AQI=")
    }
    func testChunker() {
        var c = Chunker()
        XCTAssertTrue(c.add(Data(count: 7000)).isEmpty)
        XCTAssertEqual(c.add(Data(count: 10_000)).map(\.count), [8000, 8000])
        XCTAssertEqual(c.add(Data(count: 7000)).count, 1)
    }
}
