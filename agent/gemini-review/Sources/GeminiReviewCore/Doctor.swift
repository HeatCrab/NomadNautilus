import Foundation

/// Read-only view of what the tool can recognize.
public enum Doctor {
    public static func report(_ snapshot: Snapshot) -> [String: Any] {
        let windows = snapshot.windows.map { window -> [String: Any] in
            var out: [String: Any] = [
                "main": window.id == snapshot.mainWindowID,
                "dialog": Screen.isDialog(window),
                "permissionRequest": Screen.asksPermission(window),
            ]
            do {
                let screen = try Screen(window: window, in: snapshot)
                out["mode"] = screen.mode.rawValue
                out["model"] = screen.model ?? "not found"
                do {
                    out["thinking"] = try screen.thinkingLevel()
                        ?? "not visible; may be inside the model menu"
                } catch { out["thinking"] = "\(error)" }
                out["draftEmpty"] = screen.draft.isEmpty
                out["looksFresh"] = screen.looksFresh
                out["busy"] = screen.busy
                out["sendButton"] = screen.button(Vocabulary.send) != nil
                out["splitView"] = screen.pane.id != window.id
                out["switchToTaskMenu"] =
                    screen.menuItem(Vocabulary.switchToTask) != nil
                out["nextModelMenu"] =
                    screen.menuItem(Vocabulary.nextModel) != nil
            } catch { out["problem"] = "\(error)" }
            return out
        }
        var report: [String: Any] = [
            "bundleID": snapshot.app.bundleID,
            "version": snapshot.app.version,
            "knownVersion": snapshot.app.version == Flow.knownVersion,
            "signedByGoogle": snapshot.app.signedByGoogle,
            "treeComplete": snapshot.complete,
            "windows": windows,
        ]
        if let window = snapshot.windows.first(where: {
            $0.identifier == PickerID.window
        }) {
            // Counts only: a folder picker lists the user's files.
            let rows = window.all { $0.identifier == PickerID.list }
                .flatMap(\.children).filter { $0.role == "AXRow" }
            let picker = Picker(window)
            report["picker"] = [
                "recognized": picker != nil,
                "main": window.id == snapshot.mainWindowID,
                "rows": rows.count,
                "rowsWithPath": rows.filter {
                    !$0.all { !$0.path.isEmpty }.isEmpty
                }.count,
                "selectedRows": rows.filter(\.selected).count,
                "locationPopup": picker?.locationPopup != nil,
            ]
        }
        return report
    }

    /// Text is hidden by default because it can hold chat titles and chats.
    /// `labels` also shows short names of controls outside chat lists.
    public static func tree(_ snapshot: Snapshot, labels: Bool) -> String {
        var lines: [String] = []
        for root in snapshot.windows + [snapshot.menuBar].compactMap({ $0 }) {
            let inPicker = root.identifier == PickerID.window
            var items = 0
            root.walk { node, path in
                // Rows in a picker are files: show no text, not even its
                // length, and only enough of them to see the structure.
                if inPicker, path.contains(where: {
                    $0.role == "AXOutline"
                }) {
                    items += 1
                    guard items <= 20 || node.selected else { return }
                    lines.append(String(repeating: "  ", count: path.count)
                        + node.role + (node.path.isEmpty ? "" : " has-path")
                        + (node.selected ? " selected" : ""))
                    return
                }
                let listed = path.contains {
                    ["AXOutline", "AXList", "AXTable"].contains($0.role)
                }
                let quiet = node.role == "AXStaticText"
                    || node.role == "AXWindow" || listed
                    // Other controls in a picker can show folder names.
                    || (inPicker && node.role != "AXButton")
                func show(_ text: String, _ open: Bool) -> String {
                    let clean = Store.sanitize(text)
                        .replacingOccurrences(of: "\n", with: " ")
                    if Vocabulary.has(Vocabulary.all, clean) || (
                        open && labels && !quiet && clean.count <= 60
                    ) { return "\"\(clean)\"" }
                    return "<\(text.count) chars>"
                }
                var line = String(repeating: "  ", count: path.count)
                    + node.role
                if !node.subrole.isEmpty { line += "/\(node.subrole)" }
                for (key, text, open) in [
                    ("title", node.title, true),
                    ("desc", node.detail, true),
                    ("value", node.value, false),
                ] where !text.isEmpty {
                    line += " \(key)=\(show(text, open))"
                }
                if inPicker, !node.identifier.isEmpty {
                    line += " id=\"\(Store.sanitize(node.identifier))\""
                }
                if node.selected { line += " selected" }
                if node.editable { line += " editable" }
                if !node.enabled { line += " disabled" }
                lines.append(line)
            }
        }
        return lines.joined(separator: "\n")
    }
}
