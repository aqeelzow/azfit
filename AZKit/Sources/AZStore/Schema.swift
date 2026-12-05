import GRDB

/// The tables. One `v1` migration until the first TestFlight, then additive migrations only (D-005).
enum Schema {
    /// Every synced table: each has a text `id` primary key.
    static let tables = [
        "profile", "nutrition_target", "planned_session", "planned_exercise", "workout", "logged_set", "meal", "food_day",
        "weigh_in", "body_measurement", "div_change", "memory", "week_review", "water_log", "custom_exercise",
        "supplement", "supplement_log",
    ]

    /// Tables included in a complete account snapshot. Custom foods are included for logout backup, but remain
    /// phone-local when normal incremental sync runs.
    static let snapshotTables = tables + ["custom_food"]

    static var migrator: DatabaseMigrator {
        var migrator = DatabaseMigrator()
        migrator.registerMigration("v1") { db in
            try db.execute(
                sql: """
                    CREATE TABLE profile (
                        id TEXT PRIMARY KEY NOT NULL,
                        name TEXT,
                        sex TEXT,
                        birth_year INTEGER,
                        height_cm REAL,
                        goal TEXT NOT NULL,
                        training_days INTEGER NOT NULL,
                        units TEXT NOT NULL,
                        kidney_disease INTEGER NOT NULL,
                        tracks_cycle INTEGER NOT NULL,
                        target_rate_pct_per_week REAL NOT NULL,
                        autonomy TEXT NOT NULL,
                        created_at TEXT NOT NULL
                    );
                    CREATE TABLE nutrition_target (
                        id TEXT PRIMARY KEY NOT NULL,
                        start_day TEXT NOT NULL,
                        kcal INTEGER NOT NULL,
                        protein_g_per_kg REAL NOT NULL,
                        source TEXT NOT NULL,
                        div_change_id TEXT
                    );
                    CREATE TABLE planned_session (
                        id TEXT PRIMARY KEY NOT NULL,
                        name TEXT NOT NULL,
                        weekday INTEGER NOT NULL,
                        position INTEGER NOT NULL,
                        moved_to_weekday INTEGER,
                        moved_until_day TEXT
                    );
                    CREATE TABLE planned_exercise (
                        id TEXT PRIMARY KEY NOT NULL,
                        session_id TEXT NOT NULL,
                        exercise_id TEXT NOT NULL,
                        position INTEGER NOT NULL,
                        sets INTEGER NOT NULL,
                        rep_min INTEGER NOT NULL,
                        rep_max INTEGER NOT NULL,
                        load_kg REAL,
                        hit_top_of_range_sessions INTEGER NOT NULL,
                        swapped_from_id TEXT,
                        swap_ends_day TEXT
                    );
                    CREATE INDEX planned_exercise_session ON planned_exercise(session_id);
                    CREATE TABLE workout (
                        id TEXT PRIMARY KEY NOT NULL,
                        planned_session_id TEXT,
                        name TEXT NOT NULL,
                        day TEXT NOT NULL,
                        started_at TEXT NOT NULL,
                        ended_at TEXT,
                        skipped INTEGER NOT NULL
                    );
                    CREATE INDEX workout_day ON workout(day);
                    CREATE TABLE logged_set (
                        id TEXT PRIMARY KEY NOT NULL,
                        workout_id TEXT NOT NULL,
                        exercise_id TEXT NOT NULL,
                        position INTEGER NOT NULL,
                        load_kg REAL NOT NULL,
                        reps INTEGER NOT NULL,
                        rir REAL,
                        at TEXT NOT NULL
                    );
                    CREATE INDEX logged_set_workout ON logged_set(workout_id);
                    CREATE INDEX logged_set_exercise ON logged_set(exercise_id);
                    CREATE TABLE meal (
                        id TEXT PRIMARY KEY NOT NULL,
                        day TEXT NOT NULL,
                        at TEXT NOT NULL,
                        name TEXT NOT NULL,
                        kcal REAL NOT NULL,
                        kcal_low REAL,
                        kcal_high REAL,
                        protein_g REAL NOT NULL,
                        carbs_g REAL NOT NULL,
                        fat_g REAL NOT NULL,
                        source TEXT NOT NULL,
                        barcode TEXT,
                        is_favorite INTEGER NOT NULL,
                        removed INTEGER NOT NULL
                    );
                    CREATE INDEX meal_day ON meal(day);
                    CREATE TABLE food_day (
                        id TEXT PRIMARY KEY NOT NULL,
                        complete INTEGER
                    );
                    CREATE TABLE weigh_in (
                        id TEXT PRIMARY KEY NOT NULL,
                        day TEXT NOT NULL,
                        at TEXT NOT NULL,
                        kg REAL NOT NULL,
                        source TEXT NOT NULL
                    );
                    CREATE INDEX weigh_in_day ON weigh_in(day);
                    CREATE TABLE body_measurement (
                        id TEXT PRIMARY KEY NOT NULL,
                        day TEXT NOT NULL,
                        site TEXT NOT NULL,
                        cm REAL NOT NULL,
                        source TEXT NOT NULL
                    );
                    CREATE TABLE div_change (
                        id TEXT PRIMARY KEY NOT NULL,
                        created_at TEXT NOT NULL,
                        job TEXT NOT NULL,
                        proposal TEXT NOT NULL,
                        status TEXT NOT NULL,
                        notes TEXT NOT NULL,
                        resolved_at TEXT,
                        undo TEXT
                    );
                    CREATE TABLE memory (
                        id TEXT PRIMARY KEY NOT NULL,
                        text TEXT NOT NULL,
                        source TEXT NOT NULL,
                        created_at TEXT NOT NULL
                    );

                    -- Sync (D-006): every local write is logged with a rising sequence. Rows that arrive from the other
                    -- side are written with sync_state.applying = 1, so they aren't logged and sent back.
                    CREATE TABLE sync_log (
                        seq INTEGER PRIMARY KEY AUTOINCREMENT,
                        table_name TEXT NOT NULL,
                        row_id TEXT NOT NULL,
                        deleted INTEGER NOT NULL
                    );
                    CREATE TABLE sync_state (
                        id INTEGER PRIMARY KEY CHECK (id = 1),
                        applying INTEGER NOT NULL
                    );
                    INSERT INTO sync_state (id, applying) VALUES (1, 0);
                    -- For each peer (a bridge or a phone): the last of its sequences we received, and the last of ours
                    -- it confirmed.
                    CREATE TABLE sync_peer (
                        peer_id TEXT PRIMARY KEY NOT NULL,
                        received_seq INTEGER NOT NULL,
                        acknowledged_seq INTEGER NOT NULL
                    );
                    """)
            for table in tables where !["week_review", "water_log", "custom_exercise", "supplement", "supplement_log"].contains(table) {
                try logChanges(to: table, db)
            }
        }
        // Additive from here on: databases already made with v1 exist on phones and bridges.
        migrator.registerMigration("v2 workout note") { db in
            try db.execute(sql: "ALTER TABLE workout ADD COLUMN div_note TEXT")
        }
        migrator.registerMigration("v3 week review") { db in
            try db.execute(
                sql: """
                    CREATE TABLE week_review (
                        id TEXT PRIMARY KEY NOT NULL,
                        week_ending TEXT NOT NULL,
                        summary TEXT NOT NULL,
                        calorie_reasoning TEXT NOT NULL,
                        questions TEXT NOT NULL,
                        created_at TEXT NOT NULL
                    );
                    CREATE INDEX week_review_week ON week_review(week_ending);
                    """)
            try logChanges(to: "week_review", db)
        }
        // The meal a food was logged to, and foods the person made (phone only, so not synced).
        migrator.registerMigration("v4 meal slots and custom foods") { db in
            try db.execute(
                sql: """
                    ALTER TABLE meal ADD COLUMN slot TEXT;
                    CREATE TABLE custom_food (
                        id TEXT PRIMARY KEY NOT NULL,
                        name TEXT NOT NULL,
                        brand TEXT,
                        serving_label TEXT NOT NULL,
                        kcal REAL NOT NULL,
                        protein_g REAL NOT NULL,
                        carbs_g REAL NOT NULL,
                        fat_g REAL NOT NULL,
                        barcode TEXT,
                        created_at TEXT NOT NULL
                    );
                    CREATE INDEX custom_food_barcode ON custom_food(barcode);
                    """)
        }
        // Micronutrients on meals, and water.
        migrator.registerMigration("v5 micronutrients and water") { db in
            try db.execute(
                sql: """
                    ALTER TABLE meal ADD COLUMN micros TEXT;
                    CREATE TABLE water_log (
                        id TEXT PRIMARY KEY NOT NULL,
                        day TEXT NOT NULL,
                        at TEXT NOT NULL,
                        ml REAL NOT NULL,
                        removed INTEGER NOT NULL
                    );
                    CREATE INDEX water_log_day ON water_log(day);
                    """)
            try logChanges(to: "water_log", db)
        }
        // Fat and water targets the person set themselves.
        migrator.registerMigration("v6 own fat and water targets") { db in
            try db.execute(
                sql: """
                    ALTER TABLE nutrition_target ADD COLUMN fat_g INTEGER;
                    ALTER TABLE nutrition_target ADD COLUMN water_ml INTEGER;
                    """)
        }
        // Carbs, macros as percents, and micronutrient goals the person changed.
        migrator.registerMigration("v7 macro and micronutrient goals") { db in
            try db.execute(
                sql: """
                    ALTER TABLE nutrition_target ADD COLUMN carbs_g INTEGER;
                    ALTER TABLE nutrition_target ADD COLUMN macro_percent TEXT;
                    ALTER TABLE nutrition_target ADD COLUMN micro_goals TEXT;
                    """)
        }
        // Custom foods stay phone-local during normal sync. They travel in full account snapshots only (logout
        // backup and restore), so no table changes here. Kept as a step so databases already at v8 still migrate.
        migrator.registerMigration("v8 custom food snapshots") { _ in }
        // Custom foods sync incrementally to a peer that can take them (`BridgeStatus.customFoods`). Their writes are
        // logged like the other tables, and the foods that already exist are queued here, once. This is a forward
        // migration, so databases that already ran v8 get the queue too. `custom_foods_pending` marks a peer that was
        // skipped over them: they're sent to it once it can take them, whatever its sequence says.
        migrator.registerMigration("v9 custom food sync") { db in
            try db.execute(sql: "ALTER TABLE sync_peer ADD COLUMN custom_foods_pending INTEGER NOT NULL DEFAULT 0")
            try logChanges(to: "custom_food", db)
            try db.execute(sql: "INSERT INTO sync_log (table_name, row_id, deleted) SELECT 'custom_food', id, 0 FROM custom_food")
        }
        // Exercises Div added that the library doesn't have. Synced like the plan, so the phone and the Mac both know them.
        migrator.registerMigration("v10 custom exercises") { db in
            try db.execute(
                sql: """
                    CREATE TABLE custom_exercise (
                        id TEXT PRIMARY KEY NOT NULL,
                        name TEXT NOT NULL,
                        primary_muscles TEXT NOT NULL,
                        equipment TEXT NOT NULL,
                        created_at TEXT NOT NULL
                    );
                    """)
            try logChanges(to: "custom_exercise", db)
        }
        // A reps-in-reserve target per planned exercise. Nil means the default, 2. The sync triggers fire on any column.
        migrator.registerMigration("v11 target rir") { db in
            try db.execute(sql: "ALTER TABLE planned_exercise ADD COLUMN target_rir REAL")
        }
        // A set the person deleted: kept, never removed, and left out of every stat. Undo clears it. The sync triggers
        // fire on any column, so discarding and restoring both sync.
        migrator.registerMigration("v12 discarded sets") { db in
            try db.execute(sql: "ALTER TABLE logged_set ADD COLUMN discarded INTEGER NOT NULL DEFAULT 0")
            // Time spent paused, kept with the workout so its length can be shown on any device.
            try db.execute(sql: "ALTER TABLE workout ADD COLUMN paused_seconds REAL")
        }
        // Whether a food has a logged time (D-052). 1 for every food so far. `at` stays for ordering and sync. The sync
        // triggers fire on any column.
        migrator.registerMigration("v13 meal has time") { db in
            try db.execute(sql: "ALTER TABLE meal ADD COLUMN has_time INTEGER NOT NULL DEFAULT 1")
        }
        // Micronutrients per serving on a custom food, as JSON. Nil when none. The sync triggers fire on any column.
        migrator.registerMigration("v14 custom food micros") { db in
            try db.execute(sql: "ALTER TABLE custom_food ADD COLUMN micros TEXT")
        }
        // A supplement checklist (D-054). Synced like the other tables. Removing a supplement sets `removed`, and
        // unticking one sets `taken` to 0: nothing is deleted.
        migrator.registerMigration("v15 supplements") { db in
            try db.execute(
                sql: """
                    CREATE TABLE supplement (
                        id TEXT PRIMARY KEY NOT NULL,
                        name TEXT NOT NULL,
                        amount REAL NOT NULL,
                        unit TEXT NOT NULL,
                        weekdays TEXT NOT NULL,
                        created_at TEXT NOT NULL,
                        removed INTEGER NOT NULL,
                        micronutrient TEXT
                    );
                    CREATE TABLE supplement_log (
                        id TEXT PRIMARY KEY NOT NULL,
                        supplement_id TEXT NOT NULL,
                        day TEXT NOT NULL,
                        taken INTEGER NOT NULL,
                        at TEXT NOT NULL
                    );
                    CREATE UNIQUE INDEX supplement_log_day ON supplement_log(supplement_id, day);
                    """)
            try logChanges(to: "supplement", db)
            try logChanges(to: "supplement_log", db)
        }
        // The brand of a logged food, shown next to its time. Nil for older foods and for photo, quick-add and described
        // ones. The sync triggers fire on any column.
        migrator.registerMigration("v16 meal brand") { db in
            try db.execute(sql: "ALTER TABLE meal ADD COLUMN brand TEXT")
        }
        // When to remind the person to take a supplement, in minutes after midnight. Nil: no reminder (D-058). The sync
        // triggers fire on any column.
        migrator.registerMigration("v17 supplement reminder") { db in
            try db.execute(sql: "ALTER TABLE supplement ADD COLUMN remind_minute INTEGER")
        }
        return migrator
    }

    /// Triggers that put every write to `table` in `sync_log`, except while applying the other side's rows.
    static func logChanges(to table: String, _ db: Database) throws {
        let notApplying = "WHEN (SELECT applying FROM sync_state) = 0"
        try db.execute(
            sql: """
                CREATE TRIGGER \(table)_sync_insert AFTER INSERT ON \(table) \(notApplying)
                BEGIN INSERT INTO sync_log (table_name, row_id, deleted) VALUES ('\(table)', NEW.id, 0); END;
                CREATE TRIGGER \(table)_sync_update AFTER UPDATE ON \(table) \(notApplying)
                BEGIN INSERT INTO sync_log (table_name, row_id, deleted) VALUES ('\(table)', NEW.id, 0); END;
                CREATE TRIGGER \(table)_sync_delete AFTER DELETE ON \(table) \(notApplying)
                BEGIN INSERT INTO sync_log (table_name, row_id, deleted) VALUES ('\(table)', OLD.id, 1); END;
                """)
    }
}
