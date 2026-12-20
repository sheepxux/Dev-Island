import IslandCore
import SwiftUI

/// What a file edit would change, shown where the approval card used to
/// print the tool's raw input: the file, how many lines go and come, and
/// the lines themselves. The marks in the gutter carry the meaning; the
/// tints only reinforce it, so the preview reads without colour.
struct FileChangePreview: View {
    let change: AgentFileChange
    let increasedContrast: Bool

    @Environment(\.islandExpandedTextSize) private var textSize
    @Environment(\.devIslandLanguage) private var language

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            header

            VStack(alignment: .leading, spacing: 0) {
                ForEach(Array(change.lines.enumerated()), id: \.offset) { _, line in
                    row(line)
                }
                if change.hiddenLineCount > 0 {
                    Text(FileChangePresentation.hiddenLinesNote(change.hiddenLineCount, language: language))
                        .font(Typo.islandMeta(textSize))
                        .foregroundStyle(Palette.textSecondary)
                        .padding(.horizontal, 10)
                        .padding(.top, 5)
                }
            }
            .padding(.vertical, 6)
            .frame(maxWidth: .infinity, alignment: .leading)
            .modifier(IslandWell(increasedContrast: increasedContrast))
            .clipShape(RoundedRectangle(cornerRadius: NotchMetrics.panelWellRadius, style: .continuous))
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Image(systemName: change.kind == .write ? "doc.badge.plus" : "pencil.line")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(Palette.textSecondary)
                    .accessibilityHidden(true)

                Text(change.fileName)
                    .font(Typo.islandLabel(textSize))
                    .foregroundStyle(Palette.textPrimary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .layoutPriority(1)

                if let directory = change.directory {
                    Text(directory)
                        .font(Typo.islandMeta(textSize))
                        .foregroundStyle(Palette.textTertiary)
                        .lineLimit(1)
                        .truncationMode(.head)
                }

                Spacer(minLength: 6)

                if change.addedCount > 0 {
                    Text(verbatim: "+\(change.addedCount)")
                        .foregroundStyle(Palette.stateCompleted)
                }
                if change.removedCount > 0 {
                    Text(verbatim: "−\(change.removedCount)")
                        .foregroundStyle(Palette.stateFailed)
                }
            }
            .font(Typo.islandNumeric)

            if let note = FileChangePresentation.note(change, language: language) {
                // A whole-file write is plain from the rows. A replacement of
                // every occurrence is not: the rows show one, so it is marked.
                Text(note)
                    .font(Typo.islandMeta(textSize))
                    .foregroundStyle(change.kind == .write ? Palette.textSecondary : Palette.stateWaiting)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(FileChangePresentation.accessibilitySummary(change, language: language))
    }

    @ViewBuilder
    private func row(_ line: AgentFileChange.Line) -> some View {
        if line.change == .separator {
            Text(verbatim: "⋯")
                .font(Typo.islandMeta(textSize))
                .foregroundStyle(Palette.textTertiary)
                .frame(maxWidth: .infinity, alignment: .center)
                .padding(.vertical, 2)
                .accessibilityHidden(true)
        } else {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(verbatim: FileChangePresentation.gutter(line.change))
                    .foregroundStyle(gutterColor(line.change))
                    .frame(width: 9, alignment: .center)
                    .accessibilityHidden(true)
                // An empty line still needs a row of its own height.
                Text(verbatim: line.text.isEmpty ? " " : line.text)
                    .foregroundStyle(line.change == .context ? Palette.textSecondary : Palette.textPrimary)
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .font(Typo.islandCode(textSize))
            .padding(.horizontal, 8)
            .padding(.vertical, 1)
            .background(tint(line.change))
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(FileChangePresentation.accessibilityLabel(line, language: language))
        }
    }

    private func gutterColor(_ change: AgentFileChange.Line.Change) -> Color {
        switch change {
        case .added: return Palette.stateCompleted
        case .removed: return Palette.stateFailed
        case .context, .separator: return Palette.textTertiary
        }
    }

    /// A faint band behind a changed line. Stronger under Increase
    /// Contrast, where the mark alone may be too quiet.
    private func tint(_ change: AgentFileChange.Line.Change) -> Color {
        let strength = increasedContrast ? 0.30 : 0.16
        switch change {
        case .added: return Palette.stateCompleted.opacity(strength)
        case .removed: return Palette.stateFailed.opacity(strength)
        case .context, .separator: return .clear
        }
    }
}

/// The words around the preview, separate from the view so they are tested.
enum FileChangePresentation {
    static func gutter(_ change: AgentFileChange.Line.Change) -> String {
        switch change {
        case .added: return "+"
        case .removed: return "−"
        case .context, .separator: return " "
        }
    }

    static func hiddenLinesNote(_ count: Int, language: DevIslandLanguage = .current) -> String {
        L10n.format("%lld more changed lines not shown", language: language, Int64(count))
    }

    /// What the rows alone do not say: that the whole file is written, or
    /// that an edit applies to every occurrence of its old text.
    static func note(_ change: AgentFileChange, language: DevIslandLanguage = .current) -> String? {
        if change.kind == .write {
            return L10n.string("Writes the whole file", language: language)
        }
        guard change.editsReplacingEveryOccurrence > 0 else { return nil }
        if change.editsReplacingEveryOccurrence == change.editCount {
            return L10n.string("Replaces every occurrence in the file", language: language)
        }
        return L10n.format("%lld of these edits replace every occurrence", language: language,
                           Int64(change.editsReplacingEveryOccurrence))
    }

    /// "Metrics.swift: 2 lines added, 1 removed, in Sources", then the note.
    /// Where the file is and what kind of change it is are part of what is
    /// being approved, so VoiceOver hears them with the totals.
    static func accessibilitySummary(_ change: AgentFileChange, language: DevIslandLanguage = .current) -> String {
        var parts = [L10n.format("%@: %lld lines added, %lld removed", language: language,
                                 change.fileName, Int64(change.addedCount), Int64(change.removedCount))]
        if let directory = change.directory {
            parts.append(L10n.format("in %@", language: language, directory))
        }
        if let note = note(change, language: language) { parts.append(note) }
        return parts.joined(separator: L10n.string(", ", language: language))
    }

    static func accessibilityLabel(_ line: AgentFileChange.Line, language: DevIslandLanguage = .current) -> String {
        switch line.change {
        case .added: return L10n.format("Added: %@", language: language, line.text)
        case .removed: return L10n.format("Removed: %@", language: language, line.text)
        case .context, .separator: return line.text
        }
    }
}
