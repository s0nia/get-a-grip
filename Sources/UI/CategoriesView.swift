// SPDX-License-Identifier: MPL-2.0
// Original contributions Copyright 2026 s0nia.

import SwiftData
import SwiftUI

/// Settings › Categories: every category in one place. A category is a name carried by
/// its routines (`SessionTemplate.categoryName`), so this page lists the names in use, in
/// Today's order, and opens one to rename it or choose its routines. A swipe removes one;
/// its routines stay, with no category.
struct CategoriesView: View {
    @Query(sort: [SortDescriptor(\SessionTemplate.sortIndex),
                  SortDescriptor(\SessionTemplate.createdAt)])
    private var routines: [SessionTemplate]
    @Environment(TemplateStore.self) private var templates

    @State private var namingNew = false
    @State private var newName = ""
    @State private var opened: CategoryRoute?

    private var categories: [TodaySections.Section<SessionTemplate>] {
        TodaySections.sections(routines, category: { $0.categoryName }, rank: { $0.sortIndex })
            .filter { $0.name != nil }
    }

    var body: some View {
        List {
            if categories.isEmpty {
                Text("No categories yet. Make one here, or from a routine's menu on Today.")
                    .font(.system(.footnote))
                    .foregroundStyle(Ink.secondary)
                    .houseListRow(top: 10, bottom: 6)
            }
            ForEach(categories) { category in
                if let name = category.name {
                    Button { opened = CategoryRoute(name: name) } label: {
                        MaterialCard(surface: .flat) { row(name, routines: category.items) }
                    }
                    .buttonStyle(PressFeedbackButtonStyle())
                    .houseListRow()
                    .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                        Button { templates.removeCategory(name) } label: {
                            Label("Remove category", systemImage: "folder.badge.minus")
                        }
                        .tint(Accent.graphite)
                    }
                }
            }
            // Drag a category to move it, as on Today: its routines move as one block.
            .onMove(perform: moveCategories)
            Button {
                newName = ""
                namingNew = true
            } label: {
                Label("New category", systemImage: "plus")
                    .font(.system(.subheadline, weight: .semibold))
                    .foregroundStyle(Accent.graphite)
                    .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                    .contentShape(.rect)
            }
            .buttonStyle(PressFeedbackButtonStyle())
            .houseListRow(top: 10, bottom: 6)
            .accessibilityIdentifier("categories.new")
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .background { AppBackground() }
        .scrollEdgeEffectStyle(.soft, for: .bottom)
        .navigationTitle("Categories")
        .navigationBarTitleDisplayMode(.inline)
        .navigationDestination(item: $opened) { route in
            CategoryDetailView(name: route.name)
        }
        .alert("New category", isPresented: $namingNew) {
            TextField("Category name", text: $newName)
            Button("Cancel", role: .cancel) {}
            Button("Save") {
                let cleaned = TemplateStore.cleanedCategoryName(newName)
                if !cleaned.isEmpty { opened = CategoryRoute(name: cleaned) }
            }
        }
    }

    /// Moves the named categories; the routines with none keep their place among them.
    private func moveCategories(from offsets: IndexSet, to destination: Int) {
        let all = TodaySections.sections(routines, category: { $0.categoryName },
                                         rank: { $0.sortIndex }).map(\.id)
        var named = categories.map(\.id)
        named.move(fromOffsets: offsets, toOffset: destination)
        var order = named
        if let other = all.firstIndex(where: { !named.contains($0) }) {
            order.insert(all[other], at: min(other, order.count))
        }
        templates.arrangeCategories(order)
    }

    private func row(_ name: String, routines: [SessionTemplate]) -> some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                Text(verbatim: name)
                    .font(.system(.headline, weight: .semibold))
                    .foregroundStyle(Ink.primary)
                Text(routines.map(\.name).formatted(.list(type: .and)))
                    .font(.system(.footnote))
                    .foregroundStyle(Ink.secondary)
                    .lineLimit(2)
            }
            Spacer(minLength: 8)
            Image(systemName: "chevron.right")
                .font(.system(.footnote, weight: .semibold))
                .foregroundStyle(Ink.tertiary)
                .accessibilityHidden(true)
        }
        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
        .contentShape(.rect)
    }
}

private struct CategoryRoute: Hashable, Identifiable {
    let name: String
    var id: String { name }
}

/// One category: its name, editable, and every routine with a tick for those in it. A
/// new category starts here with no routines and exists once one is ticked.
private struct CategoryDetailView: View {
    @Query(sort: [SortDescriptor(\SessionTemplate.sortIndex),
                  SortDescriptor(\SessionTemplate.createdAt)])
    private var routines: [SessionTemplate]
    @Environment(TemplateStore.self) private var templates
    @Environment(\.dismiss) private var dismiss

    /// What the field shows, and the name the routines carry. They differ while typing.
    @State private var name: String
    @State private var current: String

    init(name: String) {
        _name = State(initialValue: name)
        _current = State(initialValue: name)
    }

    var body: some View {
        List {
            MaterialCard(verticalPadding: 6, surface: .flat) {
                TextField("Category name", text: $name)
                    .font(.system(.headline, weight: .semibold))
                    .submitLabel(.done)
                    .onSubmit(commitName)
                    .frame(minHeight: 44)
            }
            .houseListRow(top: 10, bottom: 6)
                .accessibilityIdentifier("category.name")

            CapsLabel(String(localized: "Routines"))
                .houseListRow(top: 10, bottom: 2)

            ForEach(routines) { routine in
                let isIn = TemplateStore.isSameCategory(routine.categoryName, current)
                Button { toggle(routine, isIn: isIn) } label: {
                    MaterialCard(verticalPadding: 6, surface: .flat) {
                        HStack(spacing: 12) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(verbatim: routine.name)
                                    .font(.system(.body))
                                    .foregroundStyle(Ink.primary)
                                // Ticking moves it, so its other category is named here.
                                if !isIn, !routine.categoryName.isEmpty {
                                    Text("In \(routine.categoryName)")
                                        .font(.system(.footnote))
                                        .foregroundStyle(Ink.secondary)
                                }
                            }
                            Spacer(minLength: 8)
                            Image(systemName: isIn ? "checkmark.circle.fill" : "circle")
                                .font(.system(.title3))
                                .foregroundStyle(isIn ? Accent.graphite : Ink.tertiary)
                                .accessibilityHidden(true)
                        }
                        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                        .contentShape(.rect)
                    }
                }
                .buttonStyle(PressFeedbackButtonStyle())
                .accessibilityAddTraits(isIn ? .isSelected : [])
                .houseListRow(top: 2, bottom: 2)
            }

            Text("A category stays while it has a routine in it.")
                .font(.system(.footnote))
                .foregroundStyle(Ink.secondary)
                .houseListRow(top: 6, bottom: 6)

            Button {
                templates.removeCategory(current)
                dismiss()
            } label: {
                Label("Remove category", systemImage: "folder.badge.minus")
                    .font(.system(.subheadline, weight: .semibold))
                    .foregroundStyle(Accent.graphite)
                    .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                    .contentShape(.rect)
            }
            .buttonStyle(PressFeedbackButtonStyle())
            .houseListRow(top: 6, bottom: 10)
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .background { AppBackground() }
        .scrollEdgeEffectStyle(.soft, for: .bottom)
        .navigationTitle(current)
        .navigationBarTitleDisplayMode(.inline)
        .onDisappear(perform: commitName)
    }

    /// Applies a typed name. Blank puts the old name back.
    private func commitName() {
        let cleaned = TemplateStore.cleanedCategoryName(name)
        guard !cleaned.isEmpty else {
            name = current
            return
        }
        guard cleaned != current else { return }
        templates.renameCategory(current, to: cleaned)
        current = cleaned
        name = cleaned
    }

    private func toggle(_ routine: SessionTemplate, isIn: Bool) {
        commitName()
        templates.setCategory(isIn ? "" : current, for: routine)
    }
}
