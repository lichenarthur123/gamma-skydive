import Foundation
import GammaSkydiveCore

func sseChecks() {
    var single = SSEParser()
    check.expectEqual(single.feed("event: act\ndata: click 1 2\n\n"),
                      [SSEEvent(name: "act", data: "click 1 2")], "single event")

    var chunked = SSEParser()
    check.expect(chunked.feed("event: ac").isEmpty, "partial name")
    check.expect(chunked.feed("t\ndata: x").isEmpty, "partial data")
    check.expectEqual(chunked.feed("\n\n"), [SSEEvent(name: "act", data: "x")], "completed event")

    var crlf = SSEParser()
    check.expectEqual(crlf.feed("event: note\r\ndata: hi\r\n\r\n"),
                      [SSEEvent(name: "note", data: "hi")], "crlf")

    var multi = SSEParser()
    check.expectEqual(multi.feed("data: a\ndata: b\n\n"),
                      [SSEEvent(name: "message", data: "a\nb")], "multi data")

    var comment = SSEParser()
    check.expect(comment.feed(": keepalive\n\n").isEmpty, "comment")
    check.expectEqual(comment.feed("event: act\ndata: x\n\n"), [SSEEvent(name: "act", data: "x")], "after comment")

    var two = SSEParser()
    check.expectEqual(two.feed("event: act\ndata: a\n\nevent: act\ndata: b\n\n").map(\.data), ["a", "b"],
                      "two in one chunk")

    var tail = SSEParser()
    check.expect(tail.feed("event: note\ndata: tail").isEmpty, "no blank line")
    tail.discard()
    check.expectEqual(tail.feed("event: note\ndata: next\n\n"),
                      [SSEEvent(name: "note", data: "next")],
                      "discard drops the unclosed tail")

    check.expectEqual(StreamChunkMapper.events(from: "[DONE]"), [.done], "done marker")
    check.expectEqual(StreamChunkMapper.events(from: " [DONE] \n"), [.done], "done marker trimmed")

    let contentChunk = #"{"model":"qwen4","choices":[{"index":0,"delta":{"role":"assistant","content":"click"},"finish_reason":null}]}"#
    check.expectEqual(StreamChunkMapper.events(from: contentChunk),
                      [.model("qwen4"), .content("click")], "content chunk")

    let finishChunk = #"{"choices":[{"index":0,"delta":{},"finish_reason":"stop"}]}"#
    check.expectEqual(StreamChunkMapper.events(from: finishChunk), [.finish("stop")], "finish chunk")

    let usageChunk = #"{"choices":[],"usage":{"prompt_tokens":1024,"completion_tokens":4,"total_tokens":1028}}"#
    check.expectEqual(StreamChunkMapper.events(from: usageChunk),
                      [.usage(ChatUsage(promptTokens: 1024, completionTokens: 4, totalTokens: 1028))],
                      "usage chunk with empty choices")

    let roleOnly = #"{"choices":[{"index":0,"delta":{"role":"assistant"},"finish_reason":null}]}"#
    check.expect(StreamChunkMapper.events(from: roleOnly).isEmpty, "role-only chunk ignored")

    let errorChunk = #"{"error":{"message":"upstream request timed out","type":"timeout_error","code":"upstream_timeout"}}"#
    check.expectEqual(StreamChunkMapper.events(from: errorChunk),
                      [.error(InferenceErrorPayload(message: "upstream request timed out",
                                                    type: "timeout_error",
                                                    code: "upstream_timeout"))],
                      "stream error chunk")

    if case .error(let payload) = StreamChunkMapper.events(from: "not json").first {
        check.expectEqual(payload.code, "bad_chunk", "malformed chunk code")
    } else {
        check.expect(false, "malformed chunk accepted")
    }

    let httpError = InferenceError.http(status: 400,
                                        body: #"{"error":{"message":"unknown field","type":"invalid_request_error","code":"invalid_request"}}"#)
    check.expectEqual(httpError.code, "invalid_request", "http error code")
    check.expect(!httpError.retryable, "400 is not retryable")
    check.expect(InferenceError.http(status: 429, body: "").retryable, "429 retryable")
    check.expect(InferenceError.http(status: 504, body: "").retryable, "504 retryable")
}
