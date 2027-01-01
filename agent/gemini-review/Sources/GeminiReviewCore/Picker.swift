import Foundation

/// Identifiers that the live driver needs to read a picker economically.
public enum PickerID {
    public static let window = "open-panel"
    public static let list = "ListView"
}

/// Gemini's folder picker in list view, exactly as seen live in zh-Hant.
struct Picker {
    /// Every folder to connect is below this one.
    static let base = "/private/tmp"

    let window: Node
    let list: Node
    let select: Node
    let cancel: Node
    /// The name field of each row, which also reports the row's path.
    private let items: [(row: Node, field: Node)]
    private let hasUnreadableRow: Bool

    init?(_ window: Node) {
        func only(_ matches: (Node) -> Bool) -> Node? {
            let found = window.all(matches)
            return found.count == 1 ? found[0] : nil
        }
        guard window.role == "AXWindow", window.subrole == "AXStandardWindow",
              window.identifier == PickerID.window,
              only({
                  $0.role == "AXStaticText"
                      && $0.value == Vocabulary.pickerMarker
              }) != nil,
              let select = only({ $0.identifier == "OKButton" }),
              select.role == "AXButton",
              select.title == Vocabulary.pickerSelect,
              let cancel = only({ $0.identifier == "CancelButton" }),
              cancel.role == "AXButton",
              cancel.title == Vocabulary.pickerCancel,
              let list = only({ $0.identifier == PickerID.list }),
              list.role == "AXOutline"
        else { return nil }
        self.window = window
        self.select = select
        self.cancel = cancel
        self.list = list

        let rows = list.children.filter { $0.role == "AXRow" }
        items = rows.compactMap { row in
            let fields = row.all {
                $0.role == "AXTextField" && !$0.path.isEmpty
            }
            return fields.count == 1 ? (row, fields[0]) : nil
        }
        hasUnreadableRow = items.count != rows.count
    }

    /// The folder whose direct contents make up the whole list. Nil if the
    /// list is empty or any row does not fit.
    var directory: String? {
        let parents = Set(items.map { Self.parent(Self.path($0.field)) })
        return hasUnreadableRow || parents.count != 1 ? nil : parents.first
    }

    func item(_ path: String) -> (row: Node, field: Node)? {
        let found = items.filter { Self.path($0.field) == path }
        return found.count == 1 ? found[0] : nil
    }

    /// True only if the list shows the parent of `target` and the row with
    /// exactly that path is the only selected one.
    func hasSelected(_ target: String) -> Bool {
        let selected = list.children.filter(\.selected)
        return directory == Self.parent(target) && selected.count == 1
            && selected[0].id == item(target)?.row.id
    }

    var locationPopup: Node? {
        let found = window.all {
            $0.role == "AXPopUpButton" && $0.identifier == "where popup"
        }
        return found.count == 1 ? found[0] : nil
    }

    var locationMenu: Node? {
        let found = locationPopup?.children.filter { $0.role == "AXMenu" } ?? []
        return found.count == 1 ? found[0] : nil
    }

    /// The command for `base` among the parents of the shown folder. They
    /// end at the first separator; recent folders follow it.
    var baseCommand: Node? {
        guard let all = locationMenu?.children,
              let end = all.firstIndex(where: {
                  $0.role != "AXMenuItem" || $0.names.isEmpty
              })
        else { return nil }
        let found = all[..<end].filter {
            $0.title == (Self.base as NSString).lastPathComponent
                && $0.identifier == "retargetFromMenuItem:" && $0.enabled
        }
        return found.count == 1 ? found[0] : nil
    }

    /// The folders to open on the way, from `base` to the target's parent.
    static func steps(to target: String) -> [String] {
        var steps: [String] = []
        var next = parent(target)
        while next.hasPrefix(base + "/") {
            steps.insert(next, at: 0)
            next = parent(next)
        }
        return [base] + steps
    }

    /// Plain visible names below `base`, which the list shows unchanged.
    static func isSimple(_ path: String) -> Bool {
        let names = path.dropFirst(base.count + 1)
            .split(separator: "/", omittingEmptySubsequences: false)
        return path.hasPrefix(base + "/") && (2...8).contains(names.count)
            && names.allSatisfy { name in
                !name.isEmpty && !name.hasPrefix(".") && name.allSatisfy {
                    $0.isASCII
                        && ($0.isLetter || $0.isNumber || "._-".contains($0))
                }
            }
    }

    static func parent(_ path: String) -> String {
        (path as NSString).deletingLastPathComponent
    }

    /// /tmp is the system's own link to /private/tmp.
    private static func path(_ field: Node) -> String {
        field.path.hasPrefix("/tmp/") ? "/private" + field.path : field.path
    }
}
