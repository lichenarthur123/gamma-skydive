import Foundation

/// Rejects `done` summaries whose own conclusion states that the task goal was
/// not achieved (failed test, unpassed level, timeout, score below target…).
/// Pure and deterministic so it can be unit-checked.
public enum DoneGuard {
    private struct Rule {
        let needle: String
        let english: Bool
        let guarded: Bool
    }

    private static let chineseRules: [Rule] = [
        Rule(needle: "不满足任务要求", english: false, guarded: false),
        Rule(needle: "不满足要求", english: false, guarded: false),
        Rule(needle: "不满足预期", english: false, guarded: false),
        Rule(needle: "不符合要求", english: false, guarded: false),
        Rule(needle: "目标未达成", english: false, guarded: false),
        Rule(needle: "目标未达到", english: false, guarded: false),
        Rule(needle: "未达到目标", english: false, guarded: false),
        Rule(needle: "未达成目标", english: false, guarded: false),
        Rule(needle: "未能通过", english: false, guarded: false),
        Rule(needle: "没有过关", english: false, guarded: false),
        Rule(needle: "没有通过", english: false, guarded: false),
        Rule(needle: "没有成功", english: false, guarded: false),
        Rule(needle: "没有完成", english: false, guarded: false),
        Rule(needle: "没过关", english: false, guarded: false),
        Rule(needle: "没通过", english: false, guarded: false),
        Rule(needle: "没成功", english: false, guarded: false),
        Rule(needle: "没完成", english: false, guarded: false),
        Rule(needle: "未过关", english: false, guarded: false),
        Rule(needle: "未通过", english: false, guarded: false),
        Rule(needle: "未通关", english: false, guarded: false),
        Rule(needle: "未达标", english: false, guarded: false),
        Rule(needle: "未达成", english: false, guarded: false),
        Rule(needle: "未成功", english: false, guarded: false),
        Rule(needle: "未完成", english: false, guarded: false),
        Rule(needle: "未能成功", english: false, guarded: false),
        Rule(needle: "未能完成", english: false, guarded: false),
        Rule(needle: "通关失败", english: false, guarded: false),
        Rule(needle: "任务失败", english: false, guarded: false),
        Rule(needle: "落水过多", english: false, guarded: false),
        Rule(needle: "失败", english: false, guarded: true),
        Rule(needle: "超时", english: false, guarded: true),
        Rule(needle: "未得分", english: false, guarded: false),
        Rule(needle: "得分为 0", english: false, guarded: false),
        Rule(needle: "得分为0", english: false, guarded: false),
        Rule(needle: "0 分", english: false, guarded: false),
        Rule(needle: "0分", english: false, guarded: false),
        Rule(needle: "零分", english: false, guarded: false),
    ]

    private static let englishRules: [Rule] = [
        Rule(needle: "did not pass", english: true, guarded: false),
        Rule(needle: "didn't pass", english: true, guarded: false),
        Rule(needle: "has not passed", english: true, guarded: false),
        Rule(needle: "have not passed", english: true, guarded: false),
        Rule(needle: "not passed", english: true, guarded: false),
        Rule(needle: "not pass", english: true, guarded: false),
        Rule(needle: "failed to pass", english: true, guarded: false),
        Rule(needle: "fail to pass", english: true, guarded: false),
        Rule(needle: "not completed", english: true, guarded: false),
        Rule(needle: "not finished", english: true, guarded: false),
        Rule(needle: "did not succeed", english: true, guarded: false),
        Rule(needle: "not succeeded", english: true, guarded: false),
        Rule(needle: "not succeed", english: true, guarded: false),
        Rule(needle: "not successful", english: true, guarded: false),
        Rule(needle: "did not achieve", english: true, guarded: false),
        Rule(needle: "not achieved", english: true, guarded: false),
        Rule(needle: "target not met", english: true, guarded: false),
        Rule(needle: "goal not met", english: true, guarded: false),
        Rule(needle: "requirements not met", english: true, guarded: false),
        Rule(needle: "not met", english: true, guarded: false),
        Rule(needle: "unsucceeded", english: true, guarded: false),
        Rule(needle: "unsuccessful", english: true, guarded: false),
        Rule(needle: "game over without", english: true, guarded: false),
        Rule(needle: "time limit exceeded", english: true, guarded: false),
        Rule(needle: "incomplete", english: true, guarded: false),
        Rule(needle: "unfinished", english: true, guarded: false),
        Rule(needle: "unmet", english: true, guarded: false),
        Rule(needle: "failed", english: true, guarded: true),
        Rule(needle: "failure", english: true, guarded: true),
        Rule(needle: "timeout", english: true, guarded: true),
        Rule(needle: "timed out", english: true, guarded: true),
        Rule(needle: "0 points", english: true, guarded: false),
        Rule(needle: "zero points", english: true, guarded: false),
        Rule(needle: "scored 0", english: true, guarded: false),
        Rule(needle: "score 0", english: true, guarded: false),
    ]

    private static let benignChinesePrefixes = [
        "没有", "没有任何", "没有出现", "没发生", "无任何", "无", "未出现", "未发生",
        "未发现", "不含", "不存在", "零", "避免", "已避免", "防止", "已防止",
    ]

    private static let benignEnglishPrefixes = [
        "not", "never", "no", "without", "did not", "didn't", "zero", "0",
        "avoid", "avoided", "prevent", "prevented",
    ]

    private static let chineseSuccessMarkers = [
        "通关成功", "挑战成功", "过关成功", "成功过关", "已过关", "恭喜过关",
        "任务完成", "任务已完成", "成功完成",
    ]

    private static let englishSuccessMarkers = [
        "level passed", "level cleared", "you win", "victory", "success",
    ]

    /// Returns the matched phrase when `text` explicitly concludes the goal
    /// was not achieved, or `nil` when the summary is neutral / positive / empty.
    public static func negativeConclusion(in text: String?) -> String? {
        guard let text else { return nil }
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        let lower = trimmed.lowercased()
        for rule in chineseRules where matches(trimmed, rule: rule) {
            return rule.needle
        }
        for rule in englishRules where matches(lower, rule: rule) {
            return rule.needle
        }

        if trimmed.contains("游戏结束"),
           !chineseSuccessMarkers.contains(where: { trimmed.contains($0) }) {
            return "游戏结束"
        }
        if lower.contains("game over"),
           !englishSuccessMarkers.contains(where: { lower.contains($0) }) {
            return "game over"
        }
        return nil
    }

    private static func matches(_ text: String, rule: Rule) -> Bool {
        let options: String.CompareOptions = rule.english ? [.caseInsensitive] : []
        var searchStart = text.startIndex
        while searchStart < text.endIndex,
              let range = text.range(of: rule.needle, options: options,
                                     range: searchStart..<text.endIndex)
        {
            if !rule.guarded || !isBenignContext(text, before: range.lowerBound, rule: rule) {
                return true
            }
            searchStart = text.index(after: range.lowerBound)
        }
        return false
    }

    private static func isBenignContext(_ text: String, before index: String.Index, rule: Rule) -> Bool {
        let prefix = String(text[..<index])
        if rule.english {
            let normalized = prefix.lowercased()
                .split(whereSeparator: \.isWhitespace)
                .joined(separator: " ")
            return benignEnglishPrefixes.contains { token in
                normalized == token || normalized.hasSuffix(" " + token)
            }
        }
        let trimmed = prefix.trimmingCharacters(in: .whitespacesAndNewlines)
        return benignChinesePrefixes.contains { trimmed.hasSuffix($0) }
    }
}
