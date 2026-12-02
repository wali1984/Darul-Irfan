import SwiftUI

// Hide this person: a member hides every live stage chat message by one
// author, on this phone only, at once and from then on. Kept in the phone's
// settings for the signed-in member (never sent to the server), with the
// name as last seen, and listed under Account as Hidden people with
// Show again (pw/REPORT_BLOCK_CONTRACT.md).

/// Someone whose stage messages this member hid.
struct HiddenStagePerson: Codable, Equatable, Identifiable, Sendable {
    /// The stage messages' `authorID`.
    var id: String
    /// The name as last seen on the stage.
    var name: String
}

/// The hidden people of each signed-in member, in UserDefaults.
enum HiddenStagePeople {
    static func key(memberID: String) -> String { "halqah.stage.hiddenPeople." + memberID }

    static func load(memberID: String?, defaults: UserDefaults = .standard) -> [HiddenStagePerson] {
        guard let memberID, !memberID.isEmpty,
              let data = defaults.data(forKey: key(memberID: memberID)),
              let people = try? JSONDecoder().decode([HiddenStagePerson].self, from: data) else { return [] }
        return people
    }

    static func authorIDs(memberID: String?, defaults: UserDefaults = .standard) -> Set<String> {
        Set(load(memberID: memberID, defaults: defaults).map(\.id))
    }

    /// Hides `authorID` for `memberID`; a member never hides themself.
    static func hide(_ authorID: String, name: String, memberID: String, defaults: UserDefaults = .standard) {
        guard !memberID.isEmpty, !authorID.isEmpty, authorID != memberID else { return }
        var people = load(memberID: memberID, defaults: defaults)
        people.removeAll { $0.id == authorID }
        people.append(HiddenStagePerson(id: authorID, name: name))
        save(people, memberID: memberID, defaults: defaults)
    }

    static func showAgain(_ authorID: String, memberID: String, defaults: UserDefaults = .standard) {
        var people = load(memberID: memberID, defaults: defaults)
        people.removeAll { $0.id == authorID }
        save(people, memberID: memberID, defaults: defaults)
    }

    /// Keeps the name as last seen, when a hidden person's message arrives
    /// under a new one.
    static func rename(_ authorID: String, to name: String, memberID: String, defaults: UserDefaults = .standard) {
        guard !name.isEmpty else { return }
        var people = load(memberID: memberID, defaults: defaults)
        guard let index = people.firstIndex(where: { $0.id == authorID }), people[index].name != name else { return }
        people[index].name = name
        save(people, memberID: memberID, defaults: defaults)
    }

    private static func save(_ people: [HiddenStagePerson], memberID: String, defaults: UserDefaults) {
        guard !memberID.isEmpty else { return }
        if people.isEmpty {
            defaults.removeObject(forKey: key(memberID: memberID))
            return
        }
        guard let data = try? JSONEncoder().encode(people) else { return }
        defaults.set(data, forKey: key(memberID: memberID))
    }
}

/// Hidden people, under Account: each with Show again.
@MainActor
struct HiddenStagePeopleView: View {
    let service: MemberGroupService

    @State private var people: [HiddenStagePerson] = []

    var body: some View {
        List {
            Section {
                if people.isEmpty {
                    Text("No one is hidden.")
                        .foregroundStyle(DIColor.textMuted)
                }
                ForEach(people) { person in
                    HiddenStagePersonRow(person: person) { showAgain(person) }
                }
            } footer: {
                Text("Their messages on the live stage are hidden on this phone.")
            }
            .listRowBackground(DIColor.surface)
        }
        .scrollContentBackground(.hidden)
        .diScreenBackground()
        .tint(DIColor.actionForeground)
        .navigationTitle("Hidden people")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { reload() }
    }

    private func reload() {
        people = HiddenStagePeople.load(memberID: service.memberID)
    }

    private func showAgain(_ person: HiddenStagePerson) {
        guard let memberID = service.memberID else { return }
        HiddenStagePeople.showAgain(person.id, memberID: memberID)
        reload()
    }
}

private struct HiddenStagePersonRow: View {
    let person: HiddenStagePerson
    let showAgain: () -> Void

    private var name: String {
        person.name.isEmpty ? String(localized: "Someone") : person.name
    }

    var body: some View {
        HStack(spacing: DISpacing.sm) {
            Image(systemName: "eye.slash")
                .foregroundStyle(DIColor.textMuted)
                .accessibilityHidden(true)
            Text(verbatim: name)
                .diInterfaceFont(.subheadline, weight: .semibold)
                .foregroundStyle(DIColor.textPrimary)
            Spacer(minLength: DISpacing.sm)
            Button("Show again", action: showAgain)
                .buttonStyle(DICompactButtonStyle())
        }
    }
}
