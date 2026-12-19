-- Scalable all-India directory for verified rural villages and tolas.
-- Do NOT insert fake/synthetic lat/lng values; populate only verified coordinates.
CREATE TABLE IF NOT EXISTS village_directory (
    id VARCHAR(36) PRIMARY KEY,
    name VARCHAR(120) NOT NULL,
    aliases TEXT,
    block VARCHAR(100),
    district VARCHAR(100),
    state VARCHAR(100),
    pincode VARCHAR(10),
    lat DOUBLE PRECISION,
    lng DOUBLE PRECISION,
    source VARCHAR(40) NOT NULL DEFAULT 'verified_manual',
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE INDEX IF NOT EXISTS ix_village_directory_name ON village_directory (LOWER(name));
CREATE INDEX IF NOT EXISTS ix_village_directory_pincode ON village_directory (pincode);
CREATE INDEX IF NOT EXISTS ix_village_directory_district ON village_directory (LOWER(district));
CREATE INDEX IF NOT EXISTS ix_village_directory_state ON village_directory (LOWER(state));
