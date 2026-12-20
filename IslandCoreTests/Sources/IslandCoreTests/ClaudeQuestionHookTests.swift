import Foundation
import XCTest
@testable import IslandCore

final class ClaudeQuestionHookTests: XCTestCase {
    /// Handed back to Claude, a question or a plan is Claude's to ask. Its
    /// own permission prompt for the same tool must not come back as a card.
    func testAHandedBackQuestionOrPlanDoesNotReturnAsAPermission() throws {
        for (tool, isOffered) in [("AskUserQuestion", false), ("ExitPlanMode", false), ("Bash", true)] {
            let data = try JSONSerialization.data(withJSONObject: [
                "hook_event_name": "PermissionRequest", "session_id": "s",
                "tool_name": tool, "tool_input": ["command": "ls"],
            ])
            XCTAssertEqual(LocalAgentDescriptor.claudeCode.decodeActionRequest?(data) != nil, isOffered, tool)
        }
    }

    func testDecodesDocumentedAskUserQuestionPayload() throws {
        let request = try XCTUnwrap(ClaudeQuestionHook.decodeRequest(samplePayload()))

        XCTAssertEqual(request.source, "claude-code")
        XCTAssertEqual(request.sessionId, "session-question")
        XCTAssertEqual(request.kind, .question)
        XCTAssertEqual(request.questions.count, 2)
        XCTAssertEqual(request.questions[0].header, "Framework")
        XCTAssertEqual(request.questions[0].options.map(\.label), ["SwiftUI", "AppKit"])
        XCTAssertFalse(request.questions[0].allowsMultipleSelection)
        XCTAssertEqual(request.questions[1].header, "Checks")
        XCTAssertTrue(request.questions[1].allowsMultipleSelection)
    }

    func testEncodesAllowWithOriginalQuestionsAndAnswers() throws {
        let request = try XCTUnwrap(ClaudeQuestionHook.decodeRequest(samplePayload()))
        let response = AgentActionResponse.question(AgentQuestionSubmission(
            questions: request.questions,
            answers: [
                AgentQuestionAnswer(
                    question: "Which UI framework?",
                    selectedLabels: ["SwiftUI"]
                ),
                AgentQuestionAnswer(
                    question: "Which checks should run?",
                    selectedLabels: ["Launch smoke", "Unit tests"]
                ),
            ]
        ))

        let encoded = ClaudeQuestionHook.response(for: response)
        let root = try XCTUnwrap(try JSONSerialization.jsonObject(
            with: Data(encoded.utf8)
        ) as? [String: Any])
        let output = try XCTUnwrap(root["hookSpecificOutput"] as? [String: Any])
        XCTAssertEqual(output["hookEventName"] as? String, "PreToolUse")
        XCTAssertEqual(output["permissionDecision"] as? String, "allow")

        let updatedInput = try XCTUnwrap(output["updatedInput"] as? [String: Any])
        let questions = try XCTUnwrap(updatedInput["questions"] as? [[String: Any]])
        let answers = try XCTUnwrap(updatedInput["answers"] as? [String: String])
        XCTAssertEqual(questions.count, 2)
        XCTAssertEqual(questions[0]["question"] as? String, "Which UI framework?")
        XCTAssertEqual(questions[1]["multiSelect"] as? Bool, true)
        XCTAssertEqual(answers["Which UI framework?"], "SwiftUI")
        XCTAssertEqual(answers["Which checks should run?"], "Unit tests, Launch smoke")
    }

    func testFreeTextForSingleAndMultipleChoicePreservesExactWireValue() throws {
        let request = try XCTUnwrap(ClaudeQuestionHook.decodeRequest(samplePayload()))
        let text = ["  使用自定义框架，保持 \"原样\"。\n第二行  ", "Unit tests, plus 手动检查\n\t保留逗号"]
        let submitted = request.questions.indices.map { index in
            AgentQuestionAnswer(question: request.questions[index].question, freeText: text[index])
        }
        let encoded = ClaudeQuestionHook.response(for: .question(.init(
            questions: request.questions, answers: submitted
        )))
        let root = try XCTUnwrap(try JSONSerialization.jsonObject(with: Data(encoded.utf8)) as? [String: Any])
        let output = try XCTUnwrap(root["hookSpecificOutput"] as? [String: Any])
        let input = try XCTUnwrap(output["updatedInput"] as? [String: Any])
        let answers = try XCTUnwrap(input["answers"] as? [String: String])
        let questions = try XCTUnwrap(input["questions"] as? [[String: Any]])

        XCTAssertEqual(output["permissionDecision"] as? String, "allow")
        XCTAssertNil(input["response"], "Per-question free text must remain an answer to that exact question")
        XCTAssertEqual(questions.map { $0["question"] as? String }, request.questions.map { Optional($0.question) })
        for index in request.questions.indices {
            XCTAssertTrue(submitted[index].selectedLabels.isEmpty)
            XCTAssertEqual(submitted[index].freeText, text[index])
            XCTAssertEqual(submitted[index].canonicalized(for: request.questions[index]), submitted[index])
            XCTAssertEqual(answers[request.questions[index].question], text[index])
            let options = try XCTUnwrap(questions[index]["options"] as? [[String: Any]])
            XCTAssertEqual(options.compactMap { $0["label"] as? String }, request.questions[index].options.map(\.label))
        }
    }

    func testAnswerCanonicalizationKeepsFreeTextSeparateFromUnknownSelections() throws {
        let request = try XCTUnwrap(ClaudeQuestionHook.decodeRequest(samplePayload()))
        let single = request.questions[0]
        let multiple = request.questions[1]
        let selection = AgentQuestionAnswer(question: multiple.question, selectedLabels: ["Launch smoke", "Unit tests"])
        XCTAssertNil(selection.freeText)
        XCTAssertEqual(selection.canonicalized(for: multiple)?.selectedLabels, ["Unit tests", "Launch smoke"])

        for labels in [[], ["Other"], ["SwiftUI", "SwiftUI"], ["SwiftUI", "AppKit"]] {
            XCTAssertNil(AgentQuestionAnswer(question: single.question, selectedLabels: labels).canonicalized(for: single))
        }
        XCTAssertNotNil(AgentQuestionAnswer(question: single.question, freeText: "Other").canonicalized(for: single),
                        "The user's literal text is valid; an unknown selected label is not")
        XCTAssertNil(AgentQuestionAnswer(question: "Different question", freeText: "Answer").canonicalized(for: single))
    }

    func testFreeTextBoundsRejectWithoutTruncationAtBothValidationBoundaries() throws {
        let question = try XCTUnwrap(ClaudeQuestionHook.decodeRequest(samplePayload())?.questions.first)
        let valid = String(repeating: "🙂", count: AgentQuestionAnswer.maximumFreeTextCharacters)
        XCTAssertEqual(valid.utf8.count, AgentQuestionAnswer.maximumFreeTextBytes)
        let validAnswer = AgentQuestionAnswer(question: question.question, freeText: valid)
        XCTAssertEqual(validAnswer.canonicalized(for: question)?.freeText, valid)
        XCTAssertNotEqual(ClaudeQuestionHook.response(for: .question(.init(questions: [question], answers: [validAnswer]))), "{}")

        let byteOverflow = "a" + String(repeating: "\u{0301}", count: AgentQuestionAnswer.maximumFreeTextBytes / 2)
        XCTAssertEqual(byteOverflow.count, 1)
        let invalid = ["", " \n\t\u{3000}",
                       String(repeating: "a", count: AgentQuestionAnswer.maximumFreeTextCharacters + 1), byteOverflow]
        for text in invalid {
            let answer = AgentQuestionAnswer(question: question.question, freeText: text)
            XCTAssertEqual(answer.freeText, text, "The model never silently truncates a user's answer")
            XCTAssertNil(answer.canonicalized(for: question))
            XCTAssertEqual(ClaudeQuestionHook.response(for: .question(.init(questions: [question], answers: [answer]))), "{}")
        }
    }

    func testFreeTextCannotBypassQuestionIdentityOrCompleteness() throws {
        let questions = try XCTUnwrap(ClaudeQuestionHook.decodeRequest(samplePayload())).questions
        let first = AgentQuestionAnswer(question: questions[0].question, freeText: "Custom answer")
        for answers in [[first], [first, first], [first, .init(question: "Unknown question", freeText: "Custom answer")]] {
            XCTAssertEqual(ClaudeQuestionHook.response(for: .question(.init(questions: questions, answers: answers))), "{}")
        }
        XCTAssertEqual(ClaudeQuestionHook.response(for: .question(.init(
            questions: [questions[0], questions[0]],
            answers: [first, .init(question: questions[1].question, freeText: "Custom answer")]
        ))), "{}", "Repeated question keys must not produce duplicate canonical dictionary entries")
    }

    func testRejectsWrongEventToolAnsweredAndAmbiguousPayloads() {
        let invalidPayloads = [
            #"{"session_id":"s","hook_event_name":"PermissionRequest","tool_name":"AskUserQuestion","tool_input":{"questions":[]}}"#,
            #"{"session_id":"s","hook_event_name":"PreToolUse","tool_name":"Bash","tool_input":{"questions":[]}}"#,
            #"{"session_id":"s","hook_event_name":"PreToolUse","tool_name":"AskUserQuestion","tool_input":{"questions":[{"question":"Q?","header":"H","options":[{"label":"A"}]}],"answers":{"Q?":"A"}}}"#,
            #"{"session_id":"s","hook_event_name":"PreToolUse","tool_name":"AskUserQuestion","tool_input":{"questions":[{"question":"Q?","header":"H","options":[{"label":"A"}]},{"question":"Q?","header":"H2","options":[{"label":"B"}]}]}}"#,
            #"{"session_id":"s","hook_event_name":"PreToolUse","tool_name":"AskUserQuestion","tool_input":{"questions":[{"question":"Q?","header":"H","options":[{"label":"A"},{"label":"A"}]}]}}"#,
        ]

        for json in invalidPayloads {
            XCTAssertNil(ClaudeQuestionHook.decodeRequest(Data(json.utf8)), json)
        }
    }

    func testBoundsQuestionHeaderOptionAndDescriptionByUTF8Bytes() throws {
        let pathologicalCluster = "a" + String(repeating: "\u{0301}", count: 8_192)
        let root: [String: Any] = [
            "session_id": "session-unicode",
            "hook_event_name": "PreToolUse",
            "tool_name": "AskUserQuestion",
            "tool_input": [
                "questions": [[
                    "question": "Question " + pathologicalCluster,
                    "header": "Header " + pathologicalCluster,
                    "options": [[
                        "label": "Label " + pathologicalCluster,
                        "description": "Description " + pathologicalCluster,
                    ]],
                ]],
            ],
        ]
        let data = try JSONSerialization.data(withJSONObject: root)

        let request = try XCTUnwrap(ClaudeQuestionHook.decodeRequest(data))
        let question = try XCTUnwrap(request.questions.first)
        let option = try XCTUnwrap(question.options.first)
        let description = try XCTUnwrap(option.description)

        XCTAssertLessThanOrEqual(
            question.question.utf8.count,
            AgentQuestion.maximumQuestionBytes
        )
        XCTAssertLessThanOrEqual(
            question.header.utf8.count,
            AgentQuestion.maximumHeaderBytes
        )
        XCTAssertLessThanOrEqual(
            option.label.utf8.count,
            AgentQuestionOption.maximumLabelBytes
        )
        XCTAssertLessThanOrEqual(
            description.utf8.count,
            AgentQuestionOption.maximumDescriptionBytes
        )
        XCTAssertLessThan(question.question.utf8.count, ("Question " + pathologicalCluster).utf8.count)
        XCTAssertLessThan(question.header.utf8.count, ("Header " + pathologicalCluster).utf8.count)
        XCTAssertLessThan(option.label.utf8.count, ("Label " + pathologicalCluster).utf8.count)
        XCTAssertLessThan(description.utf8.count, ("Description " + pathologicalCluster).utf8.count)
    }

    func testInvalidOrMismatchedResponsesFailNeutral() throws {
        let request = try XCTUnwrap(ClaudeQuestionHook.decodeRequest(samplePayload()))
        XCTAssertEqual(ClaudeQuestionHook.response(for: nil), "{}")
        XCTAssertEqual(
            ClaudeQuestionHook.response(for: .permission(.allow)),
            "{}"
        )
        XCTAssertEqual(
            ClaudeQuestionHook.response(for: .question(AgentQuestionSubmission(
                questions: request.questions,
                answers: [AgentQuestionAnswer(
                    question: request.questions[0].question,
                    selectedLabels: ["Not an option"]
                )]
            ))),
            "{}"
        )
    }

    private func samplePayload() -> Data {
        Data(#"""
        {
          "session_id": "session-question",
          "cwd": "/Users/dev/Project",
          "hook_event_name": "PreToolUse",
          "tool_name": "AskUserQuestion",
          "tool_input": {
            "questions": [
              {
                "question": "Which UI framework?",
                "header": "Framework",
                "options": [
                  {"label": "SwiftUI", "description": "Use native declarative UI"},
                  {"label": "AppKit", "description": "Use imperative views"}
                ],
                "multiSelect": false
              },
              {
                "question": "Which checks should run?",
                "header": "Checks",
                "options": [
                  {"label": "Unit tests"},
                  {"label": "Launch smoke"}
                ],
                "multiSelect": true
              }
            ]
          },
          "tool_use_id": "toolu_question"
        }
        """#.utf8)
    }
}
