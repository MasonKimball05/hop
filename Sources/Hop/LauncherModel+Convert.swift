import AppKit
import HopCore

// Convert File: which file, what it should become, and how conversions are going.
extension LauncherModel {
    nonisolated static let convertPage = CommandPage(name: "Convert File", word: "convert ", prompt: "Search for a video, sound or picture by name",
                                         symbol: "arrow.triangle.2.circlepath")

    var isOnConvertPage: Bool { mode == .command(Self.convertPage) }

    private var showsConversions: Bool {
        if case .convert = mode { return true }
        return isOnConvertPage || mode == .search && query.isEmpty
    }

    func conversionsChanged() {
        guard showsConversions else { return }
        if actionsShown { downloadsWaiting = true } else { refreshKeepingSelection() }
    }

    /// "convert holiday" in the main search; "convert 5 km to mi" is the calculator's.
    func convertRow(for text: String) -> Row? {
        guard text.lowercased().hasPrefix(Self.convertPage.word) else { return nil }
        let name = text.dropFirst(Self.convertPage.word.count).trimmingCharacters(in: .whitespaces)
        guard name.count >= 2, Calculator.evaluate(name) == nil else { return nil }
        return Row(id: "convert", title: "Convert a File Named \u{201C}\(name)\u{201D}", subtitle: "Videos, sound and pictures",
                   icon: .symbol(Self.convertPage.symbol, .systemIndigo), actionName: "Find It") { [unowned self] in
            enter(.command(Self.convertPage))
            query = name
        }
    }

    /// With nothing typed, while anything's converting.
    func convertingRow() -> Row? {
        guard let job = conversions.active.last else { return nil }
        let count = conversions.active.count
        return Row(id: "converting", title: "Converting \u{201C}\(job.file.lastPathComponent)\u{201D}" + (count > 1 ? " and \(count - 1) more" : ""),
                   subtitle: "To \(job.choice.title)", icon: .symbol(Self.convertPage.symbol, .systemIndigo), accessory: Self.percent(job),
                   actionName: "Show Conversions") { [unowned self] in enter(.command(Self.convertPage)) }
    }

    // MARK: The page

    func convertPageRows() -> [Row] {
        if let text = fileQuery {
            let hits = fileHits
            if hits.isEmpty {
                return [Row(id: "files-status", title: fileSearching ? "Searching for \u{201C}\(text)\u{201D}\u{2026}" : "No videos, sounds or pictures named like \u{201C}\(text)\u{201D}",
                            icon: .symbol("doc.text.magnifyingglass"))]
            }
            let home = NSHomeDirectory()
            return hits.map { hit in
                let file = URL(filePath: hit.path)
                return Row(id: "file:" + hit.path, title: hit.name, subtitle: file.deletingLastPathComponent().path.replacingOccurrences(of: home, with: "~"),
                           icon: .app(file), accessory: hit.lastUsed.map(Self.relative), actionName: "Convert",
                           action: { [unowned self] in enter(.convert(file)) }, copyText: hit.path, fileURL: file)
            }
        }
        guard query.trimmingCharacters(in: .whitespaces).isEmpty else { return [] }
        var out: [Row] = []
        if let copied = copiedFile(), FileConversion.kind(of: copied) != nil {
            out.append(Row(id: "convert-copied", title: "Use the File You Copied", subtitle: copied.lastPathComponent, icon: .app(copied),
                           actionName: "Convert") { [unowned self] in enter(.convert(copied)) })
        }
        out.append(Row(id: "convert-choose", title: "Choose a File\u{2026}", subtitle: "Or type part of its name; \u{2318}K on a file from Search Files works too",
                       icon: .symbol("folder"), actionName: "Choose") { [unowned self] in chooseFileToConvert() })
        return out + conversionRows
    }

    private func chooseFileToConvert() {
        hide()
        let panel = NSOpenPanel()
        panel.canChooseDirectories = false
        panel.message = "Choose a video, sound or picture to convert"
        NSApp.activate()
        guard panel.runModal() == .OK, let file = panel.url else { return }
        guard FileConversion.kind(of: file) != nil else {
            return Toast.show("Hop can\u{2019}t convert \u{201C}\(file.lastPathComponent)\u{201D}", symbol: "exclamationmark.triangle")
        }
        showAgain(.convert(file))
    }

    /// What this file can become.
    func convertChoiceRows(_ file: URL) -> [Row] {
        let ready = conversions.hasFFmpeg
        var rows = FileConversion.choices(for: file).filter { ready || !$0.needsFFmpeg }.map { choice in
            Row(id: "convert-to:\(choice.rawValue)", title: choice.title, subtitle: choice.detail,
                icon: .symbol(Self.symbol(choice), .systemIndigo), actionName: "Convert") { [unowned self] in
                conversions.convert(file, as: choice)
                enter(.command(Self.convertPage))
                message = "It\u{2019}ll be next to the original, which stays \u{00B7} this carries on with Hop\u{2019}s window closed"
            }
        }
        if !ready, FileConversion.kind(of: file) != .picture {
            rows.append(Row(id: "convert-tools", title: "Converting video and sound needs ffmpeg", subtitle: "Return copies \u{201C}\(Self.ffmpegCommand)\u{201D}, to run in Terminal",
                            icon: .symbol("shippingbox"), actionName: "Copy Command", action: { [unowned self] in copyAndClose(Self.ffmpegCommand) },
                            copyText: Self.ffmpegCommand))
        }
        let filter = query.trimmingCharacters(in: .whitespaces)
        rows = filter.isEmpty ? rows : rows.filter { ($0.title + " " + ($0.subtitle ?? "")).localizedCaseInsensitiveContains(filter) }
        if !rows.isEmpty { rows[0].section = file.lastPathComponent }
        return rows
    }

    private static let ffmpegCommand = "brew install ffmpeg"

    private static func symbol(_ choice: FileConversion.Choice) -> String {
        switch choice {
        case .mp4, .smallerVideo: "film"
        case .gif: "photo.stack"
        case .m4a, .mp3, .wav: "music.note"
        case .jpeg, .png, .heic, .smallerPicture: "photo"
        }
    }

    /// ⌘K ▸ Convert… on a file.
    func convertActions(_ file: URL) -> [RowAction] {
        guard FileConversion.kind(of: file) != nil else { return [] }
        return [RowAction(title: "Convert\u{2026}", symbol: Self.convertPage.symbol) { [unowned self] in enter(.convert(file)) }]
    }

    // MARK: Conversions

    private var conversionRows: [Row] {
        var rows = conversions.jobs.prefix(40).map { conversionRow($0) }
        if !rows.isEmpty { rows[0].section = "Conversions" }
        return rows
    }

    private func conversionRow(_ job: FileConverter.Job) -> Row {
        let id = "conversion:" + job.id.uuidString, title = job.file.lastPathComponent
        let clear = conversions.jobs.contains { !$0.isActive }
            ? [RowAction(title: "Clear Finished from List", symbol: "line.3.horizontal.decrease") { [unowned self] in conversions.clearEnded() }] : []
        switch job.state {
        case .waiting, .running:
            let cancel = RowAction(title: "Cancel", symbol: "xmark.circle") { [unowned self] in conversions.remove(job.id) }
            return Row(id: id, title: title, subtitle: (job.state == .waiting ? "Waiting its turn" : "To \(job.choice.title)") + " \u{00B7} \u{2318}K to cancel",
                       icon: .symbol(Self.convertPage.symbol, .systemIndigo), accessory: Self.percent(job), actions: [cancel] + clear)
        case .finished(let file):
            let sizes = [job.file, file].map { (try? $0.resourceValues(forKeys: [.fileSizeKey]).fileSize).map { Sweep.size(Int64($0)) } }
            let change = if let before = sizes[0], let after = sizes[1] { " \u{00B7} \(before) \u{2192} \(after)" } else { "" }
            return Row(id: id, title: file.lastPathComponent, subtitle: "In \(file.deletingLastPathComponent().lastPathComponent)\(change)",
                       icon: .symbol("checkmark", .systemGreen), actionName: "Open", action: { [unowned self] in open(file) },
                       actions: fileActions(file) + clear, copyText: file.path, fileURL: file)
        case .failed(let problem):
            return Row(id: id, title: title, subtitle: problem, icon: .symbol("exclamationmark.triangle", .systemRed), actionName: "Try Again",
                       action: { [unowned self] in conversions.retry(job.id) }, actions: clear, copyText: problem)
        }
    }

    private static func percent(_ job: FileConverter.Job) -> String? {
        if case .running(let percent?) = job.state { "\(percent)%" } else { nil }
    }
}
