import Foundation

enum Airports {
    static let origins = ["DFW", "AUS"]

    /// The routes scanned on sampled dates instead of tomorrow.
    static let international = ["CUN", "PUJ", "MBJ", "SJU"]

    private static let cities = [
        "DFW": "Dallas", "AUS": "Austin",
        "DEN": "Denver", "LAS": "Las Vegas", "MCO": "Orlando", "LGA": "New York",
        "ATL": "Atlanta", "PHX": "Phoenix", "SAN": "San Diego", "MIA": "Miami",
        "ORD": "Chicago", "SLC": "Salt Lake City", "LAX": "Los Angeles", "BNA": "Nashville",
        "MSY": "New Orleans", "TPA": "Tampa", "RSW": "Fort Myers", "FLL": "Fort Lauderdale",
        "SEA": "Seattle",
        "CUN": "Cancún", "PUJ": "Punta Cana", "MBJ": "Montego Bay", "SJU": "San Juan",
    ]

    static func city(_ code: String) -> String { cities[code] ?? code }

    static func isInternational(_ dest: String) -> Bool { international.contains(dest) }
}
