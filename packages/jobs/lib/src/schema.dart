/// Versioned SQL migrations for job enrichment tables.
library;

const int jobsSchemaVersion = 2;

const Map<int, List<String>> jobsMigrations = {
  1: [
    '''
CREATE TABLE IF NOT EXISTS schema_migrations (
  version INTEGER PRIMARY KEY NOT NULL,
  applied_at TEXT NOT NULL
)
''',
    '''
CREATE TABLE IF NOT EXISTS shared_catalog_facts (
  gtin TEXT PRIMARY KEY NOT NULL,
  name TEXT NOT NULL,
  brand TEXT,
  category TEXT,
  net_content REAL,
  unit TEXT,
  source_id TEXT NOT NULL,
  confidence REAL NOT NULL,
  source_url TEXT,
  license TEXT,
  retrieved_at TEXT,
  updated_at TEXT NOT NULL,
  CHECK (length(trim(source_id)) > 0),
  CHECK (confidence >= 0 AND confidence <= 1),
  CHECK (length(trim(name)) > 0),
  CHECK (net_content IS NULL OR net_content > 0)
)
''',
    '''
CREATE TABLE IF NOT EXISTS discount_facts (
  id INTEGER PRIMARY KEY AUTOINCREMENT,
  gtin TEXT NOT NULL,
  store_id TEXT NOT NULL,
  offer_label TEXT,
  price_ore INTEGER,
  valid_from TEXT,
  valid_to TEXT,
  source_id TEXT NOT NULL,
  confidence REAL NOT NULL,
  source_url TEXT,
  license TEXT,
  retrieved_at TEXT,
  updated_at TEXT NOT NULL,
  CHECK (length(trim(source_id)) > 0),
  CHECK (confidence >= 0 AND confidence <= 1),
  CHECK (length(trim(store_id)) > 0),
  CHECK (price_ore IS NULL OR price_ore >= 0)
)
''',
    '''
CREATE INDEX IF NOT EXISTS idx_discount_facts_gtin
  ON discount_facts (gtin)
''',
    '''
CREATE TABLE IF NOT EXISTS job_runs (
  id INTEGER PRIMARY KEY AUTOINCREMENT,
  job_id TEXT NOT NULL,
  domain TEXT NOT NULL,
  trigger_kind TEXT NOT NULL,
  started_at TEXT NOT NULL,
  finished_at TEXT,
  rows_written INTEGER NOT NULL DEFAULT 0,
  rows_rejected INTEGER NOT NULL DEFAULT 0,
  status TEXT NOT NULL,
  message TEXT
)
''',
  ],
  2: [
    '''
ALTER TABLE shared_catalog_facts ADD COLUMN category_scope TEXT NOT NULL DEFAULT 'grocery'
''',
    '''
ALTER TABLE discount_facts ADD COLUMN owner_id TEXT
''',
    '''
ALTER TABLE discount_facts ADD COLUMN period TEXT
''',
    '''
ALTER TABLE discount_facts ADD COLUMN currency TEXT NOT NULL DEFAULT 'NOK'
''',
    '''
CREATE INDEX IF NOT EXISTS idx_discount_facts_owner_period
  ON discount_facts (owner_id, period)
''',
    '''
ALTER TABLE job_runs ADD COLUMN owner_id TEXT
''',
    '''
ALTER TABLE job_runs ADD COLUMN period TEXT
''',
  ],
};
