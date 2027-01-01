import Foundation

/// Every UI string the tool relies on. Recalibrate a new app version here.
///
/// The commissioning engineer supplied nextModel, chooseModel, thinking, the
/// zh-Hant menu items, "Send", "停止" and "允許". The rest are guesses.
/// Nobody has yet compared any of them with the live accessibility tree.
enum Vocabulary {
    static let nextModel = ["Next Model", "下一個模型"]
    static let chooseModel = ["Choose model", "選取模型"]
    static let thinking = ["Thinking level", "思考程度"]
    static let switchToTask = ["Switch to Task", "切換至任務"]

    static let switchToChat = ["Switch to Chat", "切換至對話"]
    static let task = ["Task", "任務"]
    static let chat = ["Chat", "對話"]
    /// Message field of a Task conversation that already has messages.
    static let ongoingTask = ["What’s next?", "What's next?", "接下來要做什麼？"]
    static let send = [
        "Send", "Send message", "Submit", "傳送", "傳送訊息", "提交",
    ]
    static let stop = [
        "Stop", "Stop response", "Stop generating", "停止", "停止回應",
        "停止回覆", "停止生成",
    ]

    // For connect. Seen live; only zh-Hant is supported.
    static let folder = "資料夾"
    /// Shown next to a connected folder.
    static let remove = "移除"
    static let removeLabels = ["Remove", remove]
    static let attach = ["Attach", "附加"]
    /// Other buttons seen live next to the message field, with exact names.
    static let shareScreen = ["分享螢幕畫面"]
    static let microphone = ["使用麥克風 (⌘D)", "使用麥克風"]
    static let addFolder = "新增資料夾…"
    static let pickerMarker = "選擇 Gemini 要存取的資料夾"
    static let pickerSelect = "選取資料夾"
    static let pickerCancel = "取消"

    static let permission = [
        "Allow", "Allow once", "Always allow", "Approve", "Deny",
        "Don't allow", "Don’t allow", "允許", "允許一次", "一律允許",
        "核准", "拒絕", "不允許",
    ]
    static let replyActions = [
        "Good response", "Bad response", "Regenerate", "Redo", "Copy",
        "Copy response", "回覆得很好", "回覆得不好", "重新生成",
        "重新產生", "複製", "複製回覆",
    ]
    static let levels = [
        ["High", "高"], ["Medium", "中"], ["Low", "低"],
    ]

    static let all = nextModel + chooseModel + thinking + switchToTask
        + switchToChat + task + chat + ongoingTask + send + stop + permission
        + [folder, remove, addFolder, pickerMarker, pickerSelect]
        + [pickerCancel] + removeLabels + attach
        + shareScreen + microphone
        + replyActions + levels.flatMap { $0 }

    static func has(_ list: [String], _ text: String) -> Bool {
        let wanted = text.trimmed.lowercased()
        return list.contains { $0.lowercased() == wanted }
    }

    static func sameLevel(_ one: String, _ two: String) -> Bool {
        if one.trimmed.lowercased() == two.trimmed.lowercased() {
            return true
        }
        return levels.contains { has($0, one) && has($0, two) }
    }

    static func isLevel(_ text: String) -> Bool {
        levels.contains { has($0, text) }
    }

    /// Splits "Neon High". An unknown last word stays in the model name,
    /// so that it causes a mismatch instead of being ignored.
    static func split(_ text: String) -> (model: String, level: String?) {
        let text = text.trimmed
        if let space = text.lastIndex(where: \.isWhitespace) {
            let level = String(text[space...]).trimmed
            if isLevel(level) { return (String(text[..<space]).trimmed, level) }
        }
        return (text, nil)
    }

    /// For "Neon, Choose model" returns "Neon"; for the bare label "".
    /// Returns nil if the label is absent or only part of a longer word.
    static func remainder(_ text: String, around labels: [String]) -> String? {
        let text = text.trimmed
        let marks = CharacterSet(charactersIn: ",，、:：")
            .union(.whitespacesAndNewlines)
        for label in labels {
            for side: String.CompareOptions in [[], .backwards] {
                let options = side.union([.anchored, .caseInsensitive])
                guard let range = text.range(of: label, options: options)
                else { continue }
                let rest = side.isEmpty
                    ? text[range.upperBound...] : text[..<range.lowerBound]
                let name = rest.trimmingCharacters(in: marks)
                if rest.isEmpty || name.count < rest.count { return name }
            }
        }
        return nil
    }
}

extension String {
    var trimmed: String { trimmingCharacters(in: .whitespacesAndNewlines) }
}
