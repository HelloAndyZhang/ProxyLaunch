import Foundation

package struct Library: Codable, Equatable {
  package var profiles = [Profile]()
  package var selection = ""
  package mutating func add(_ clients: [Client], select: Bool = true) {
    var known = Set(profiles.map(\.path))
    for client in clients where known.insert(client.id).inserted {
      profiles.append(Profile(client))
    }
    if select || selection.isEmpty, let first = clients.first { selection = first.id }
  }
  package mutating func remove(_ path: String) {
    profiles.removeAll { $0.id == path }
    if path == selection { selection = profiles.first?.id ?? "" }
  }
  package static func load(_ prefs: UserDefaults = .standard) -> Library {
    if let data = prefs.data(forKey: "library"),
      let value = try? JSONDecoder().decode(Self.self, from: data)
    {
      return value
    }
    var initial = Library()
    initial.add(AppDiscoveryService.discover())
    return initial
  }
  package func save(_ prefs: UserDefaults = .standard) {
    if let data = try? JSONEncoder().encode(self) { prefs.set(data, forKey: "library") }
  }
}
