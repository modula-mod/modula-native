import SwiftUI

/// Native in-app rendering of a `LegalDocument` (Privacy Policy, Terms of Service).
///
/// Content lives in `Core/Settings/LegalDocuments.swift`; this view only presents it
/// with the Settings visual system. Text scales with Dynamic Type, is selectable, and
/// section titles are exposed as headers for VoiceOver rotor navigation.
struct LegalDocumentView: View {
    let document: LegalDocument
    @Environment(AppEnvironment.self) private var app
    @State private var savedSectionID: String?

    init(document: LegalDocument) {
        self.document = document
        _savedSectionID = State(initialValue: LegalReadingPlaceStore.load(document: document)?.id)
    }

    private var savedSection: LegalDocument.Section? {
        document.sections.first { $0.id == savedSectionID }
    }

    var body: some View {
        SettingsScrollCanvas {
            SettingsHeroBanner(title: document.title, subtitle: document.summary, symbol: document.symbol, showsTitle: false)
            if document.isDraft { draftNotice }
            metadata
            if let savedSection {
                // Find 548: the place is offered, never jumped to on open.
                SettingsGroup(title: "Your place") {
                    VStack(spacing: 0) {
                        ModulaListRow(title: "Continue reading", subtitle: savedSection.title, symbol: "bookmark.fill", action: {
                            app.navigation.settingsFocusAnchor = savedSection.id
                        }, style: .settingsTile)
                        SettingsDivider()
                        ModulaListRow(title: "Remove saved place", symbol: "bookmark.slash", action: {
                            LegalReadingPlaceStore.clear(document: document)
                            savedSectionID = nil
                        }, style: .settingsTile)
                    }
                }
                .accessibilityIdentifier("settings.legal.continueReading")
            }
            if document.sections.count > 2 {
                // A long document you can navigate, using the same anchor
                // scrolling Settings search uses — not a second mechanism.
                SettingsGroup(title: "On this page") {
                    VStack(spacing: 0) {
                        ForEach(Array(document.sections.enumerated()), id: \.element.id) { index, section in
                            ModulaListRow(title: section.title, symbol: section.symbol, action: {
                                app.navigation.settingsFocusAnchor = section.id
                            }, style: .settingsTile)
                            if index < document.sections.count - 1 { SettingsDivider() }
                        }
                    }
                }
            }
            ForEach(document.sections) { section in
                sectionView(section)
                    // Find 534, this surface only: the existing anchor
                    // landing scrolls, highlights and moves assistive
                    // focus to the section. No announcement is posted as
                    // well, so a jump has one accessibility outcome.
                    .settingsAnchor(section.id)
            }
            SettingsGroup(title: "Related") {
                VStack(spacing: 0) {
                    let other: LegalDocument.Kind = document.kind == .privacy ? .terms : .privacy
                    let otherDocument = LegalDocument.document(other)
                    ModulaListRow(title: otherDocument.title, subtitle: otherDocument.summary, symbol: otherDocument.symbol, action: {
                        app.navigation.open(.settings(.about(other == .privacy ? .privacy : .terms)))
                    }, style: .settingsTile)
                    SettingsDivider()
                    ModulaListRow(title: "Questions?", subtitle: "Open a case with the Modula team", symbol: "envelope", action: {
                        app.navigation.open(.settings(.help(.contact)))
                    }, style: .settingsTile)
                }
            }
            SettingsAPIFootnote(text: "This document is part of the app, so you can read it offline. A web copy will follow when Modula on the web launches.")
        }
        .navigationTitle(document.title)
        .navigationBarTitleDisplayMode(.inline)
        .accessibilityIdentifier("settings.about.\(document.kind.rawValue)")
    }

    private var draftNotice: some View {
        ModulaCard {
            HStack(alignment: .top, spacing: ModulaSpacing.sm) {
                Image(systemName: "pencil.and.outline")
                    .font(.title3)
                    .foregroundStyle(.primary)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: ModulaSpacing.xxs) {
                    Text("Draft")
                        .font(.headline)
                    Text("This is a working draft that describes how Modula works today. It hasn’t been finalised and may change before release.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("settings.legal.draft")
    }

    private var metadata: some View {
        ModulaCard {
            VStack(spacing: 0) {
                LabeledContent("Version", value: document.version)
                    .frame(minHeight: ModulaLayout.minimumTouch)
                Divider()
                LabeledContent("Last updated", value: formattedDate)
                    .frame(minHeight: ModulaLayout.minimumTouch)
            }
            .font(.subheadline)
        }
    }

    private var formattedDate: String {
        guard let date = document.lastUpdatedDate else { return document.lastUpdated }
        return date.formatted(Date.FormatStyle(date: .long, time: .omitted, timeZone: TimeZone(identifier: "UTC") ?? .current))
    }

    private func sectionView(_ section: LegalDocument.Section) -> some View {
        VStack(alignment: .leading, spacing: 11) {
            HStack(alignment: .center, spacing: 8) {
                Label(section.title, systemImage: section.symbol)
                    .font(.headline)
                    .accessibilityAddTraits(.isHeader)
                Spacer(minLength: 4)
                Button {
                    if savedSectionID == section.id {
                        LegalReadingPlaceStore.clear(document: document)
                        savedSectionID = nil
                    } else {
                        LegalReadingPlaceStore.save(sectionID: section.id, document: document)
                        savedSectionID = section.id
                    }
                } label: {
                    Image(systemName: savedSectionID == section.id ? "bookmark.fill" : "bookmark")
                        .font(.body.weight(.semibold))
                        .frame(width: ModulaLayout.minimumTouch, height: ModulaLayout.minimumTouch)
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(savedSectionID == section.id ? "Remove saved place at \(section.title)" : "Save my place at \(section.title)")
                .accessibilityIdentifier("settings.legal.savePlace.\(section.id)")
            }
            ModulaCard {
                VStack(alignment: .leading, spacing: ModulaSpacing.sm) {
                    ForEach(Array(section.paragraphs.enumerated()), id: \.offset) { _, paragraph in
                        Text(paragraph)
                            .font(.body)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    if !section.bullets.isEmpty {
                        VStack(alignment: .leading, spacing: ModulaSpacing.xs) {
                            ForEach(Array(section.bullets.enumerated()), id: \.offset) { _, bullet in
                                HStack(alignment: .firstTextBaseline, spacing: 10) {
                                    Circle()
                                        .fill(app.appearance.liveAccent)
                                        .frame(width: 6, height: 6)
                                        .accessibilityHidden(true)
                                    Text(bullet)
                                        .font(.subheadline)
                                        .foregroundStyle(.secondary)
                                        .fixedSize(horizontal: false, vertical: true)
                                }
                            }
                        }
                    }
                    if let related = section.related {
                        Button {
                            app.navigation.open(.settings(related.route))
                        } label: {
                            Label(related.title, systemImage: "arrow.right")
                                .font(.subheadline.weight(.semibold))
                                .labelStyle(.titleAndIcon)
                        }
                        .buttonStyle(.borderless)
                        .accessibilityHint(related.subtitle)
                    }
                }
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }
}
