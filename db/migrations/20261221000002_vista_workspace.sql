-- migrate:up
-- The lab peer's home facility. slug is the Kerberos location segment.
-- Goose is not this database's migration path.

UPDATE workspaces
SET slug = 'vista',
    display_name = 'Buena Vista',
    updated_at = CURRENT_TIMESTAMP
WHERE slug = 'my-workspace';

-- migrate:down

UPDATE workspaces
SET slug = 'my-workspace',
    display_name = 'My workspace',
    updated_at = CURRENT_TIMESTAMP
WHERE slug = 'vista'
  AND display_name = 'Buena Vista';
