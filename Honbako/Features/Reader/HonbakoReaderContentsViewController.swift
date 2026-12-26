import UIKit

final class HonbakoReaderContentsViewController: UITableViewController {
    private let entries: [ReaderTextLayout.ContentsEntry]
    private let current: Int?
    private let select: (Int) -> Void
    var onDismiss: (() -> Void)?
    private static let rowID = "Honbako.Reader.Contents.Row"

    init(entries: [ReaderTextLayout.ContentsEntry], current: Int?, select: @escaping (Int) -> Void) {
        self.entries = entries
        self.current = current
        self.select = select
        super.init(style: .insetGrouped)
        title = String(localized: "Contents")
    }

    required init?(coder: NSCoder) { preconditionFailure("Honbako builds its screens in code") }

    override func viewDidLoad() {
        super.viewDidLoad()
        tableView.accessibilityIdentifier = "Honbako.Reader.Contents"
        tableView.register(UITableViewCell.self, forCellReuseIdentifier: Self.rowID)
        tableView.backgroundColor = HonbakoPaperStock.color(.page)
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        if let current, entries.indices.contains(current) {
            tableView.scrollToRow(at: IndexPath(row: current, section: 0), at: .middle, animated: false)
        }
    }

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        if isBeingDismissed || navigationController?.isBeingDismissed == true { onDismiss?() }
    }

    override func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int { entries.count }

    override func tableView(_ list: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        let cell = list.dequeueReusableCell(withIdentifier: Self.rowID, for: indexPath)
        var content = cell.defaultContentConfiguration()
        content.text = entries[indexPath.row].title.isEmpty ? String(localized: "Untitled") : entries[indexPath.row].title
        content.secondaryText = String(localized: "p. \(entries[indexPath.row].page + 1)")
        content.prefersSideBySideTextAndSecondaryText = true
        content.secondaryTextProperties.color = HonbakoPaperInk.secondaryUIColor
        cell.contentConfiguration = content
        cell.accessoryType = indexPath.row == current ? .checkmark : .none
        cell.backgroundColor = HonbakoPaperStock.color(.card)
        return cell
    }

    override func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        tableView.deselectRow(at: indexPath, animated: true)
        select(indexPath.row)
    }
}
