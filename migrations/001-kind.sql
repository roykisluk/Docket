-- backlog sections. Run once per database; schema.sql already has the column for new ones.
--   npx wrangler d1 execute docket --local  --file migrations/001-kind.sql
--   npx wrangler d1 execute docket --remote --file migrations/001-kind.sql   (before deploying the Worker that knows `kind`)
ALTER TABLE tasks ADD COLUMN kind TEXT;
