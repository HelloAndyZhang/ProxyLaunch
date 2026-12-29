import Foundation

package struct Library: Codable, Equatable {
  package var profiles = [Profile]()
  package var selection = ""
  package var selected: Profile? { profiles.first { $0.id == selection } }

  package mutating func add(_ clients: [Client]) {
    var known = Set(profiles.map(\.path))
    for client in clients where known.insert(client.id).inserted {
      profiles.append(Profile(client))
    }
    if let first = clients.first { selection = first.id }
  }
  package mutating func remove(_ path: String) {
    profiles.removeAll { $0.id == path }
    if path == selection { selection = profiles.first?.id ?? "" }
  }
  package static func load(_ prefs: UserDefaults = .standard) -> Library {
    guard let data = prefs.data(forKey: "library") else { return Library() }
    return (try? JSONDecoder().decode(Self.self, from: data)) ?? Library()
  }
  package func save(_ prefs: UserDefaults = .standard) {
    if let data = try? JSONEncoder().encode(self) { prefs.set(data, forKey: "library") }
  }
}
