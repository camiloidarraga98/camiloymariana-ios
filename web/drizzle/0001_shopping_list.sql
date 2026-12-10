CREATE TABLE IF NOT EXISTS shopping_list (
  id INTEGER PRIMARY KEY CHECK (id = 1),
  revision INTEGER NOT NULL CHECK (revision >= 0),
  items_json TEXT NOT NULL
);

INSERT OR IGNORE INTO shopping_list (id, revision, items_json) VALUES (1, 0, '[]');
