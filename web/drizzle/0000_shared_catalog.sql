CREATE TABLE IF NOT EXISTS catalog_changes (
  id TEXT PRIMARY KEY,
  category TEXT,
  name TEXT,
  name_key TEXT,
  hidden INTEGER NOT NULL DEFAULT 0 CHECK (hidden IN (0, 1)),
  UNIQUE(category, name_key)
);
