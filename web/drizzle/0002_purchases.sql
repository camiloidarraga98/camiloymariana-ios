CREATE TABLE IF NOT EXISTS purchase_cart (
  id INTEGER PRIMARY KEY CHECK (id = 1),
  revision INTEGER NOT NULL CHECK (revision >= 0),
  draft_json TEXT NOT NULL,
  references_json TEXT NOT NULL
);

INSERT OR IGNORE INTO purchase_cart (id, revision, draft_json, references_json) VALUES (1, 0, 'null', '[]');

CREATE TABLE IF NOT EXISTS purchase_history (
  id TEXT PRIMARY KEY COLLATE NOCASE,
  finished_at REAL NOT NULL,
  revision INTEGER NOT NULL,
  receipt_json TEXT NOT NULL
);

CREATE INDEX IF NOT EXISTS purchase_finished ON purchase_history (finished_at DESC, id);
