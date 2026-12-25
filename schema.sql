-- Docket D1 schema. Apply: npx wrangler d1 execute docket --remote --file schema.sql
CREATE TABLE IF NOT EXISTS tasks (
  id        TEXT PRIMARY KEY,            -- uuid made on the client; also the event UID and file name
  title     TEXT NOT NULL,
  notes     TEXT NOT NULL DEFAULT '',    -- markdown
  tags      TEXT NOT NULL DEFAULT '[]',  -- JSON list, from #tag
  category  TEXT,                        -- from @category
  done_at   INTEGER,                     -- ms; NULL = open
  start     TEXT,                        -- NULL = backlog | '2026-12-17' = that day | '2026-12-17T07:00:00Z' = block
  minutes   INTEGER NOT NULL DEFAULT 30,
  pos       REAL NOT NULL DEFAULT 0,     -- order in the list
  cal_etag  TEXT,                        -- set = an event exists in Blocks
  cal_dirty INTEGER NOT NULL DEFAULT 0,  -- 1 = a calendar write is still owed
  rev       INTEGER NOT NULL,            -- server counter; the sync cursor
  deleted   INTEGER NOT NULL DEFAULT 0,
  kind      TEXT                         -- NULL = task | 'section' = a backlog section header (title = name)
);
CREATE INDEX IF NOT EXISTS tasks_rev ON tasks (rev);
CREATE TABLE IF NOT EXISTS meta (k TEXT PRIMARY KEY, v TEXT);  -- calendar URLs, sync token, last pull time
