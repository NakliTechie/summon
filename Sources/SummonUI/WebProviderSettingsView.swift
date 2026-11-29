import AppKit
import SummonCore

/// Settings › Search: which web search provider answers. "On this Mac" (the user's own
/// SearXNG, or the keyless Wikipedia floor) is the default, because privacy is Summon's
/// offer. Exa is an explicit opt-out of that: queries go to Exa, which says it trains its
/// models on them. An optional Exa API key raises Exa's free rate limit; it is kept only in
/// Keychain.
final class WebProviderSettingsView: NSStackView {
    private let core: SummonCore
    private let keychain: KeychainSecret
    private let popup = NSPopUpButton(frame: .zero, pullsDown: false)
    private let keyField = NSSecureTextField(string: "")
    private let keyButton = NSButton(title: "Save key", target: nil, action: nil)
    private let status = NSTextField(labelWithString: "")
    private let onError: (String) -> Void

    static let localTitle = "On this Mac (private)"
    static let exaTitle = "Exa (sends your queries to Exa)"

    init(core: SummonCore, keychain: KeychainSecret = .exaAPIKey, onError: @escaping (String) -> Void) {
        self.core = core
        self.keychain = keychain
        self.onError = onError
        super.init(frame: .zero)
        orientation = .vertical
        alignment = .leading
        spacing = 8

        popup.addItems(withTitles: [Self.localTitle, Self.exaTitle])
        popup.target = self
        popup.action = #selector(changeProvider)
        let providerRow = NSStackView(views: [NSTextField(labelWithString: "Web search provider"), popup])
        providerRow.orientation = .horizontal
        providerRow.spacing = 12

        let details = NSTextField(wrappingLabelWithString:
            "On this Mac keeps your queries private: they go to your own SearXNG, or to Wikipedia "
                + "when none is set up. Exa searches the whole web and returns page text, so answers "
                + "have more to work from, but your queries go to Exa. "
                + (WebSearchProviderChoice.disclosure(forHost: WebSearchProviderChoice.exaKeylessHost) ?? "")
                + " Exa asks its own permission the first time.")
        details.font = .systemFont(ofSize: 11)
        details.textColor = .secondaryLabelColor
        details.preferredMaxLayoutWidth = 460

        keyField.placeholderString = "Exa API key (optional)"
        keyField.widthAnchor.constraint(greaterThanOrEqualToConstant: 260).isActive = true
        keyButton.target = self
        keyButton.action = #selector(saveKey)
        let keyRow = NSStackView(views: [keyField, keyButton])
        keyRow.orientation = .horizontal
        keyRow.spacing = 8
        status.font = .systemFont(ofSize: 11)
        status.textColor = .secondaryLabelColor

        for view in [providerRow, details, keyRow, status] { addArrangedSubview(view) }
        refresh()
    }

    required init?(coder: NSCoder) { nil }

    var choice: WebSearchProviderChoice {
        let setting = ((try? core.settings.get(WebSearchProviderChoice.settingsKey)) ?? nil)?.stringValue
        return WebSearchProviderChoice(setting: setting)
    }

    func refresh() {
        let exa = choice == .exa
        popup.selectItem(withTitle: exa ? Self.exaTitle : Self.localTitle)
        keyField.isEnabled = exa
        keyButton.isEnabled = exa
        keyField.stringValue = ""
        guard exa else { status.stringValue = ""; return }
        do {
            status.stringValue = try keychain.read() != nil
                ? "Exa API key saved in Keychain. Save an empty field to remove it."
                : "No key: Exa's free rate limit applies."
        } catch {
            status.stringValue = "Summon could not read the Exa key from Keychain: \(error.localizedDescription)"
        }
    }

    @objc private func changeProvider() {
        let picked: WebSearchProviderChoice = popup.titleOfSelectedItem == Self.exaTitle ? .exa : .local
        do {
            _ = try core.dispatch(
                action: .settingsSet(key: WebSearchProviderChoice.settingsKey, value: .string(picked.rawValue)),
                actor: .user
            )
        } catch {
            onError(error.localizedDescription)
        }
        refresh()
    }

    @objc private func saveKey() {
        do {
            try keychain.save(keyField.stringValue)
        } catch {
            onError(error.localizedDescription)
        }
        refresh()
    }
}
