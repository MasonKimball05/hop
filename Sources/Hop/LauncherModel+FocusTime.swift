import AppKit
import HopCore

// Breaks, and Focus Time: what your finished focus sessions add up to.
extension LauncherModel {
    func breakRunningRow() -> Row? {
        guard let resting = breakStatus() else { return nil }
        return Row(id: "break-running", title: "Break: \(Focus.clock(resting.remaining)) left",
                   subtitle: resting.next.map { "Return goes back to it: \($0.title.lowercased())" } ?? "Return ends it now",
                   icon: .symbol("cup.and.saucer.fill", .systemOrange), actionName: resting.next == nil ? "End" : "Back to Focus",
                   action: { [unowned self] in if let next = resting.next { next.run() } else { cancelFocus() }; hide() },
                   actions: resting.next == nil ? [] : [RowAction(title: "End Break", symbol: "xmark.circle") { [unowned self] in
                       cancelFocus()
                       hide()
                   }])
    }

    func breakStartRow(for text: String) -> Row? {
        guard let minutes = Focus.breakMinutes(text) else { return nil }
        let focusing = focusStatus() != nil
        return Row(id: "break-start", title: "Take a Break for \(Focus.length(minutes))",
                   subtitle: focusing ? "Ends the focus session and logs it, then counts down in the menu bar" : "Counts down in the menu bar, then offers to focus again",
                   icon: .symbol("cup.and.saucer.fill", .systemOrange), actionName: "Start") { [unowned self] in
            startBreak(minutes)
            hide()
        }
    }

    /// Today, this week and last week, each label with its time; ⌘⌫ takes one out.
    func focusTimeRows() -> [Row] {
        let filter = query.trimmingCharacters(in: .whitespaces).lowercased()
        let log = focusLog.load()
        let rows = FocusLog.Period.allCases.flatMap { period in
            let totals = log.totals(period).filter { filter.isEmpty || Focus.logTitle($0.label).lowercased().contains(filter) }
            let sum = Focus.length(totals.reduce(0) { $0 + $1.minutes })
            return totals.enumerated().map { index, total in
                Row(id: "focus-time:\(period):\(total.label?.lowercased() ?? "")", title: Focus.logTitle(total.label),
                    subtitle: "\(total.sessions) session\(total.sessions == 1 ? "" : "s")", icon: .symbol("timer", .systemOrange),
                    accessory: Focus.length(total.minutes), actionName: "Focus Again",
                    action: { [unowned self] in
                        enter(.search)
                        query = "focus " + (total.label ?? "")
                    },
                    delete: { [unowned self] in
                        var gone: [FocusLog.Entry] = []
                        focusLog.change { gone = $0.remove(total.label, in: period) }
                        return { [unowned self] in focusLog.change { $0.putBack(gone) } }
                    },
                    copyText: "\(Focus.logTitle(total.label)): \(Focus.length(total.minutes))",
                    section: index == 0 ? "\(period.title) \u{00B7} \(sum)" : nil)
            }
        }
        if !rows.isEmpty { return rows }
        return [Row(id: "focus-time-none", title: filter.isEmpty ? "No focus time yet" : "Nothing matches \u{201C}\(filter)\u{201D}",
                    subtitle: filter.isEmpty ? "Sessions of 5 minutes or more show up here: type \u{201C}focus 25m calc\u{201D} in the launcher" : nil,
                    icon: .symbol("timer"))]
    }
}
