import Foundation
import GRDB

/// Reconstructible cache, not the authoritative market feed. GRDB owns
/// connection serialization, migrations, SQL bindings and transactions.
final class MarketSnapshotStore: @unchecked Sendable {
    private let database: DatabaseQueue
    private let limit: Int

    init(path: String, limit: Int = 256) throws {
        self.limit = max(1, limit)
        database = try DatabaseQueue(path: path)
        var migrator = DatabaseMigrator()
        migrator.registerMigration("marketSnapshotV1") { db in
            try db.execute(sql: """
                CREATE TABLE market_snapshots (
                    symbol TEXT NOT NULL,
                    period INTEGER NOT NULL,
                    tail INTEGER NOT NULL,
                    updated REAL NOT NULL,
                    payload BLOB NOT NULL,
                    PRIMARY KEY (symbol, period)
                )
                """)
        }
        try migrator.migrate(database)
    }

    func read(symbol: String, period: Int) throws -> [MarketBar]? {
        let data = try database.read { db in
            try Data.fetchOne(db, sql: """
                SELECT payload FROM market_snapshots WHERE symbol = ? AND period = ?
                """, arguments: [symbol, period])
        }
        guard let data else { return nil }
        return try JSONDecoder().decode([MarketBar].self, from: data)
    }

    func save(_ bars: [MarketBar], symbol: String, period: Int) throws {
        guard !bars.isEmpty, !symbol.isEmpty, period > 0 else { return }
        let times = bars.map(\.time)
        guard zip(times, times.dropFirst()).allSatisfy({ $0.0 < $0.1 }),
              let tail = times.last else { return }
        let data = try JSONEncoder().encode(bars)
        let updated = Date().timeIntervalSince1970
        try database.write { db in
            try db.execute(sql: """
                INSERT INTO market_snapshots(symbol, period, tail, updated, payload)
                VALUES (?, ?, ?, ?, ?)
                ON CONFLICT(symbol, period) DO UPDATE SET
                    tail = excluded.tail, updated = excluded.updated,
                    payload = excluded.payload
                WHERE excluded.tail >= market_snapshots.tail
                """, arguments: [symbol, period, tail, updated, data])
            try db.execute(sql: """
                DELETE FROM market_snapshots WHERE rowid IN (
                    SELECT rowid FROM market_snapshots ORDER BY updated DESC, rowid DESC
                    LIMIT -1 OFFSET ?
                )
                """, arguments: [limit])
        }
    }
}
