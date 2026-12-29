/// The crabs of "Crabe Express". Each joins once enough flowers have been picked up, all
/// games together.
enum GameSkin: String, CaseIterable, Identifiable {
    case red, fern, lagoon, orchid, sun, firefly

    var id: Self { self }

    var name: String {
        switch self {
        case .red: "Pince"
        case .fern: "Fougère"
        case .lagoon: "Lagon"
        case .orchid: "Orchidée"
        case .sun: "Soleil"
        case .firefly: "Luciole"
        }
    }

    /// Flowers to pick up, in all, before it joins.
    var price: Int {
        switch self {
        case .red: 0
        case .fern: 15
        case .lagoon: 40
        case .orchid: 80
        case .sun: 140
        case .firefly: 220
        }
    }
}
