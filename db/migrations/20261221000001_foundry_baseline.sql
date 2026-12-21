-- migrate:up
-- Fresh lab schema. Squashed from the goose Up sections in
-- backend/local/directory/migrations and backend/store/migrations.
-- Data backfills and information_schema check-drops are omitted:
-- this database starts empty. A generated identity hash is md5 of
-- the fields joined by a unit separator, not MySQL's JSON_ARRAY text.
-- Goose files are not edited.

CREATE TABLE users (
  id CHAR(26) NOT NULL PRIMARY KEY,
  email VARCHAR(320) NOT NULL,
  display_name VARCHAR(255) NOT NULL,
  created_at timestamptz NOT NULL DEFAULT CURRENT_TIMESTAMP,
  updated_at timestamptz NOT NULL DEFAULT CURRENT_TIMESTAMP
);

CREATE UNIQUE INDEX uq_users_email ON users (email);

CREATE TABLE workspaces (
  id CHAR(26) NOT NULL PRIMARY KEY,
  slug VARCHAR(64) NOT NULL,
  display_name VARCHAR(255) NOT NULL,
  region VARCHAR(32) NOT NULL,
  status VARCHAR(16) NOT NULL DEFAULT 'active',
  created_at timestamptz NOT NULL DEFAULT CURRENT_TIMESTAMP,
  updated_at timestamptz NOT NULL DEFAULT CURRENT_TIMESTAMP,
  deleted_at timestamptz NULL
);

CREATE UNIQUE INDEX uq_workspaces_slug ON workspaces (slug);

CREATE TABLE projects (
  id CHAR(26) NOT NULL PRIMARY KEY,
  workspace_id CHAR(26) NOT NULL,
  slug VARCHAR(64) NOT NULL,
  display_name VARCHAR(512) NOT NULL,
  created_at timestamptz NOT NULL DEFAULT CURRENT_TIMESTAMP,
  updated_at timestamptz NOT NULL DEFAULT CURRENT_TIMESTAMP,
  deleted_at timestamptz NULL
);

CREATE UNIQUE INDEX uq_projects_ws_slug ON projects (workspace_id, slug);

CREATE TABLE tenants (
  id CHAR(26) NOT NULL PRIMARY KEY,
  workspace_id CHAR(26) NOT NULL,
  project_id CHAR(26) NOT NULL,
  name VARCHAR(128) NOT NULL,
  slug VARCHAR(64) NOT NULL,
  status VARCHAR(16) NOT NULL DEFAULT 'active',
  created_at timestamptz NOT NULL DEFAULT CURRENT_TIMESTAMP,
  updated_at timestamptz NOT NULL DEFAULT CURRENT_TIMESTAMP,
  deleted_at timestamptz NULL
);

CREATE UNIQUE INDEX uq_tenants_slug ON tenants (slug);

CREATE INDEX idx_tenants_project ON tenants (project_id);

CREATE TABLE foundry_local_mcp_confirmations (
  id CHAR(26) NOT NULL PRIMARY KEY,
  token_hash CHAR(64) NOT NULL,
  owner_id CHAR(26) NOT NULL,
  operation VARCHAR(128) NOT NULL,
  target VARCHAR(255) NOT NULL,
  audience VARCHAR(255) NOT NULL,
  payload_hash CHAR(64) NOT NULL,
  expires_at timestamptz NOT NULL,
  consumed_at timestamptz NULL
);

CREATE INDEX ix_local_confirmations_expiry ON foundry_local_mcp_confirmations (expires_at);

CREATE TABLE foundry_local_agent_hosts (
  id CHAR(26) NOT NULL PRIMARY KEY,
  name VARCHAR(128) NOT NULL,
  token_hash CHAR(64) NOT NULL,
  runtimes text NOT NULL DEFAULT '',
  accounts jsonb NULL,
  version VARCHAR(64) NOT NULL DEFAULT '',
  platform VARCHAR(64) NOT NULL DEFAULT '',
  created_at timestamptz NOT NULL DEFAULT CURRENT_TIMESTAMP,
  last_seen_at timestamptz NULL,
  revoked_at timestamptz NULL
);

CREATE UNIQUE INDEX foundry_local_agent_hosts_token_uq ON foundry_local_agent_hosts (token_hash);

CREATE TABLE foundry_local_agent_pairings (
  code_hash CHAR(64) NOT NULL PRIMARY KEY,
  expires_at timestamptz NOT NULL,
  used_at timestamptz NULL
);

CREATE INDEX foundry_local_agent_pairings_expiry ON foundry_local_agent_pairings (expires_at);

CREATE TABLE foundry_local_agent_turn_tokens (
  token_hash CHAR(64) NOT NULL PRIMARY KEY,
  host_id CHAR(26) NOT NULL,
  turn_id CHAR(26) NOT NULL,
  workspace_id CHAR(26) NOT NULL,
  lease_owner VARCHAR(64) NOT NULL,
  expires_at timestamptz NOT NULL,
  deadline timestamptz NOT NULL,
  calls INT NOT NULL DEFAULT 0,
  asks INT NOT NULL DEFAULT 0,
  CONSTRAINT foundry_local_agent_turn_tokens_calls_chk CHECK (calls >= 0 AND asks >= 0 AND asks <= calls)
);

CREATE INDEX foundry_local_agent_turn_tokens_turn ON foundry_local_agent_turn_tokens (turn_id);

CREATE INDEX foundry_local_agent_turn_tokens_host ON foundry_local_agent_turn_tokens (host_id, lease_owner);

CREATE INDEX foundry_local_agent_turn_tokens_expiry ON foundry_local_agent_turn_tokens (expires_at);

CREATE TABLE foundry_local_agent_settings (
  workspace_id CHAR(26) NOT NULL PRIMARY KEY,
  runtime VARCHAR(16) NOT NULL,
  codex_confirmed_at timestamptz NULL,
  updated_at timestamptz NOT NULL DEFAULT CURRENT_TIMESTAMP,
  CONSTRAINT foundry_local_agent_settings_runtime_chk CHECK (runtime IN ('api', 'claude_code', 'codex')),
  CONSTRAINT foundry_local_agent_settings_codex_chk CHECK (runtime <> 'codex' OR codex_confirmed_at IS NOT NULL)
);

CREATE TABLE foundry_local_relay (
  id smallint NOT NULL PRIMARY KEY,
  hosted_origin VARCHAR(255) NOT NULL,
  link_id CHAR(26) NOT NULL,
  token_sealed bytea NOT NULL,
  key_id VARCHAR(64) NOT NULL,
  account_email VARCHAR(320) NOT NULL,
  slack_approvals boolean NOT NULL DEFAULT TRUE,
  linked_at timestamptz NOT NULL DEFAULT CURRENT_TIMESTAMP,
  last_ok_at timestamptz NULL,
  CONSTRAINT foundry_local_relay_one_chk CHECK (id = 1)
);

CREATE TABLE foundry_local_relay_pending (
  state_hash CHAR(64) NOT NULL PRIMARY KEY,
  verifier_sealed bytea NOT NULL,
  key_id VARCHAR(64) NOT NULL,
  expires_at timestamptz NOT NULL,
  used_at timestamptz NULL
);

CREATE INDEX foundry_local_relay_pending_expiry ON foundry_local_relay_pending (expires_at);

CREATE TABLE foundry_local_relay_revokes (
  link_id CHAR(26) NOT NULL PRIMARY KEY,
  hosted_origin VARCHAR(255) NOT NULL,
  token_sealed bytea NOT NULL,
  key_id VARCHAR(64) NOT NULL,
  forgot_at timestamptz NOT NULL DEFAULT CURRENT_TIMESTAMP
);

CREATE TABLE foundry_local_rebuilds (
  name VARCHAR(64) NOT NULL PRIMARY KEY,
  owed_since timestamptz NOT NULL DEFAULT CURRENT_TIMESTAMP,
  done_at timestamptz NULL
);

CREATE TABLE foundry_local_service_credentials (
  id CHAR(26) NOT NULL PRIMARY KEY,
  workspace_id CHAR(26) NOT NULL,
  name VARCHAR(64) NOT NULL,
  token_hash CHAR(64) NOT NULL,
  token_prefix VARCHAR(12) NOT NULL,
  created_by CHAR(26) NOT NULL,
  expires_at timestamptz NULL,
  created_at timestamptz NOT NULL DEFAULT CURRENT_TIMESTAMP,
  updated_at timestamptz NOT NULL DEFAULT CURRENT_TIMESTAMP,
  revoked_at timestamptz NULL
);

CREATE UNIQUE INDEX foundry_local_service_credentials_token_uq ON foundry_local_service_credentials (token_hash);

CREATE INDEX foundry_local_service_credentials_workspace ON foundry_local_service_credentials (workspace_id, created_at, id);

CREATE TABLE connectors (
  id CHAR(26) NOT NULL PRIMARY KEY,
  workspace_id CHAR(26) NOT NULL,
  kind VARCHAR(32) NOT NULL,
  name VARCHAR(120) NOT NULL,
  config jsonb NOT NULL,
  secret_ciphertext bytea NOT NULL,
  secret_key_id VARCHAR(32) NOT NULL,
  secret_hint VARCHAR(64) NOT NULL,
  created_by_user_id CHAR(26) NULL,
  created_at timestamptz NOT NULL DEFAULT CURRENT_TIMESTAMP,
  updated_at timestamptz NOT NULL DEFAULT CURRENT_TIMESTAMP,
  deleted_at timestamptz NULL
);

CREATE INDEX connectors_workspace_idx ON connectors (workspace_id, deleted_at, created_at);

CREATE TABLE connector_syncs (
  id CHAR(26) NOT NULL PRIMARY KEY,
  connector_id CHAR(26) NOT NULL,
  workspace_id CHAR(26) NOT NULL,
  status VARCHAR(16) NOT NULL,
  active_key smallint NULL,
  lease_owner VARCHAR(64) NULL,
  lease_until timestamptz NULL,
  attempts INT NOT NULL DEFAULT 0,
  next_attempt_at timestamptz NOT NULL DEFAULT CURRENT_TIMESTAMP,
  error text NULL,
  rows_synced BIGINT NULL,
  requested_by_user_id CHAR(26) NULL,
  created_at timestamptz NOT NULL DEFAULT CURRENT_TIMESTAMP,
  started_at timestamptz NULL,
  finished_at timestamptz NULL,
  CONSTRAINT connector_syncs_status_chk CHECK (status IN ('queued', 'running', 'succeeded', 'failed'))
);

CREATE UNIQUE INDEX connector_syncs_active_uq ON connector_syncs (connector_id, active_key);

CREATE INDEX connector_syncs_claim_idx ON connector_syncs (status, next_attempt_at);

CREATE INDEX connector_syncs_history_idx ON connector_syncs (connector_id, created_at);

CREATE TABLE connector_tables (
  id CHAR(26) NOT NULL PRIMARY KEY,
  connector_id CHAR(26) NOT NULL,
  workspace_id CHAR(26) NOT NULL,
  table_name VARCHAR(255) NOT NULL,
  columns jsonb NOT NULL,
  primary_key jsonb NOT NULL,
  foreign_keys jsonb NOT NULL,
  s3_key VARCHAR(1024) NOT NULL,
  row_count BIGINT NOT NULL,
  sync_id CHAR(26) NOT NULL,
  synced_at timestamptz NOT NULL
);

CREATE UNIQUE INDEX connector_tables_name_uq ON connector_tables (connector_id, table_name);

CREATE TABLE foundry_ontologies (
  id CHAR(26) NOT NULL PRIMARY KEY,
  workspace_id CHAR(26) NOT NULL,
  name VARCHAR(120) NOT NULL,
  project_id CHAR(26) NOT NULL,
  tenant_id CHAR(26) NOT NULL,
  current_version_id CHAR(26) NULL,
  loaded_version_id CHAR(26) NULL,
  client_token VARCHAR(64) NOT NULL,
  created_by_user_id CHAR(26) NULL,
  created_at timestamptz NOT NULL DEFAULT CURRENT_TIMESTAMP,
  deleted_at timestamptz NULL,
  live_key smallint NULL,
  CONSTRAINT foundry_ontologies_live_chk CHECK ((deleted_at IS NULL) = (live_key IS NOT NULL)),
  CONSTRAINT foundry_ontologies_live_key_chk CHECK (live_key IS NULL OR live_key = 1)
);

CREATE UNIQUE INDEX foundry_ontologies_tenant_uq ON foundry_ontologies (tenant_id, live_key);

CREATE UNIQUE INDEX foundry_ontologies_client_token_uq ON foundry_ontologies (workspace_id, client_token);

CREATE INDEX foundry_ontologies_list_idx ON foundry_ontologies (workspace_id, created_at, id);

CREATE TABLE foundry_ontology_versions (
  id CHAR(26) NOT NULL PRIMARY KEY,
  workspace_id CHAR(26) NOT NULL,
  ontology_id CHAR(26) NOT NULL,
  version integer NOT NULL,
  format VARCHAR(16) NOT NULL,
  definition jsonb NOT NULL,
  source VARCHAR(16) NOT NULL,
  generation_id CHAR(26) NULL,
  created_by_user_id CHAR(26) NULL,
  created_at timestamptz NOT NULL DEFAULT CURRENT_TIMESTAMP,
  CONSTRAINT foundry_ontology_versions_source_chk CHECK (source IN ('manual', 'generated'))
);

CREATE UNIQUE INDEX foundry_ontology_versions_number_uq ON foundry_ontology_versions (ontology_id, version);

CREATE TABLE foundry_ontology_generations (
  id CHAR(26) NOT NULL PRIMARY KEY,
  workspace_id CHAR(26) NOT NULL,
  ontology_id CHAR(26) NOT NULL,
  status VARCHAR(16) NOT NULL,
  active_key smallint NULL,
  goal text NULL,
  input jsonb NOT NULL,
  lease_owner VARCHAR(64) NULL,
  lease_until timestamptz NULL,
  attempts INT NOT NULL DEFAULT 0,
  next_attempt_at timestamptz NOT NULL DEFAULT CURRENT_TIMESTAMP,
  error text NULL,
  result_version_id CHAR(26) NULL,
  model VARCHAR(64) NULL,
  input_tokens INT NULL,
  output_tokens INT NULL,
  requested_by_user_id CHAR(26) NULL,
  created_at timestamptz NOT NULL DEFAULT CURRENT_TIMESTAMP,
  started_at timestamptz NULL,
  finished_at timestamptz NULL,
  CONSTRAINT foundry_ontology_generations_status_chk CHECK (status IN ('queued', 'running', 'succeeded', 'failed'))
);

CREATE UNIQUE INDEX foundry_ontology_generations_active_uq ON foundry_ontology_generations (ontology_id, active_key);

CREATE INDEX foundry_ontology_generations_claim_idx ON foundry_ontology_generations (status, next_attempt_at);

CREATE INDEX foundry_ontology_generations_history_idx ON foundry_ontology_generations (ontology_id, created_at, id);

CREATE TABLE foundry_documents (
  id CHAR(26) NOT NULL PRIMARY KEY,
  workspace_id CHAR(26) NOT NULL,
  ontology_id CHAR(26) NOT NULL,
  name VARCHAR(255) NOT NULL,
  media_type VARCHAR(32) NOT NULL,
  size_bytes BIGINT NOT NULL,
  sha256 CHAR(64) NOT NULL,
  client_token VARCHAR(64) NOT NULL,
  status VARCHAR(16) NOT NULL,
  s3_key VARCHAR(1024) NOT NULL,
  created_by_user_id CHAR(26) NULL,
  created_at timestamptz NOT NULL DEFAULT CURRENT_TIMESTAMP,
  uploaded_at timestamptz NULL,
  deleted_at timestamptz NULL,
  CONSTRAINT foundry_documents_status_chk CHECK (status IN ('pending_upload', 'uploaded', 'deleted'))
);

CREATE UNIQUE INDEX foundry_documents_client_token_uq ON foundry_documents (ontology_id, client_token);

CREATE INDEX foundry_documents_sha256_idx ON foundry_documents (ontology_id, sha256);

CREATE INDEX foundry_documents_list_idx ON foundry_documents (ontology_id, created_at, id);

CREATE INDEX foundry_documents_workspace_idx ON foundry_documents (workspace_id, status);

CREATE TABLE foundry_document_extractions (
  document_id CHAR(26) NOT NULL PRIMARY KEY,
  ontology_id CHAR(26) NOT NULL,
  workspace_id CHAR(26) NOT NULL,
  job_id CHAR(26) NOT NULL,
  status VARCHAR(16) NOT NULL,
  duplicate_of CHAR(26) NULL,
  error_code VARCHAR(16) NULL,
  error_retryable boolean NULL,
  sections INT NOT NULL DEFAULT 0,
  entities INT NOT NULL DEFAULT 0,
  mentions INT NOT NULL DEFAULT 0,
  facts INT NOT NULL DEFAULT 0,
  reviews INT NOT NULL DEFAULT 0,
  unresolved INT NOT NULL DEFAULT 0,
  rejected INT NOT NULL DEFAULT 0,
  usd_micros BIGINT NOT NULL DEFAULT 0,
  input_tokens BIGINT NOT NULL DEFAULT 0,
  output_tokens BIGINT NOT NULL DEFAULT 0,
  artifact_key VARCHAR(1024) NULL,
  finished_at timestamptz NOT NULL DEFAULT CURRENT_TIMESTAMP,
  CONSTRAINT foundry_document_extractions_status_chk CHECK (status IN ('extracted', 'duplicate', 'failed')),
  CONSTRAINT foundry_document_extractions_shape_chk CHECK (
 (status = 'duplicate') = (duplicate_of IS NOT NULL) AND
 (status = 'failed') = (error_code IS NOT NULL AND error_retryable IS NOT NULL)
 ),
  CONSTRAINT foundry_document_extractions_code_chk CHECK (error_code IS NULL OR error_code IN ('too_large', 'unsupported', 'model', 'store'))
);

CREATE INDEX foundry_document_extractions_ontology_idx ON foundry_document_extractions (ontology_id);

CREATE TABLE foundry_graph_jobs (
  id CHAR(26) NOT NULL PRIMARY KEY,
  workspace_id CHAR(26) NOT NULL,
  ontology_id CHAR(26) NOT NULL,
  version_id CHAR(26) NOT NULL,
  kind VARCHAR(16) NOT NULL,
  status VARCHAR(16) NOT NULL,
  phase VARCHAR(16) NOT NULL,
  active_key smallint NULL,
  client_token VARCHAR(64) NULL,
  lease_owner VARCHAR(64) NULL,
  lease_until timestamptz NULL,
  attempts INT NOT NULL DEFAULT 0,
  next_attempt_at timestamptz NOT NULL DEFAULT CURRENT_TIMESTAMP,
  error text NULL,
  report jsonb NULL,
  chunks_done INT NOT NULL DEFAULT 0,
  documents_done INT NOT NULL DEFAULT 0,
  documents_total INT NOT NULL DEFAULT 0,
  usd_micros BIGINT NOT NULL DEFAULT 0,
  input_tokens BIGINT NOT NULL DEFAULT 0,
  output_tokens BIGINT NOT NULL DEFAULT 0,
  requested_by_user_id CHAR(26) NULL,
  created_at timestamptz NOT NULL DEFAULT CURRENT_TIMESTAMP,
  started_at timestamptz NULL,
  finished_at timestamptz NULL,
  CONSTRAINT foundry_graph_jobs_kind_chk CHECK (kind IN ('load', 'extract')),
  CONSTRAINT foundry_graph_jobs_status_chk CHECK (status IN ('queued', 'running', 'succeeded', 'budget_exhausted', 'failed')),
  CONSTRAINT foundry_graph_jobs_phase_chk CHECK (phase IN ('provisioning', 'ingest', 'documents', 'finishing')),
  CONSTRAINT foundry_graph_jobs_live_chk CHECK ((status IN ('queued', 'running')) = (active_key IS NOT NULL))
);

CREATE UNIQUE INDEX foundry_graph_jobs_active_uq ON foundry_graph_jobs (ontology_id, active_key);

CREATE UNIQUE INDEX foundry_graph_jobs_client_token_uq ON foundry_graph_jobs (ontology_id, client_token);

CREATE INDEX foundry_graph_jobs_claim_idx ON foundry_graph_jobs (status, next_attempt_at);

CREATE INDEX foundry_graph_jobs_history_idx ON foundry_graph_jobs (ontology_id, created_at, id);

CREATE INDEX foundry_graph_jobs_spend_idx ON foundry_graph_jobs (workspace_id, created_at);

ALTER TABLE foundry_ontology_generations
  ADD COLUMN title VARCHAR(120) NULL;

CREATE TABLE foundry_loads (
  id CHAR(26) NOT NULL PRIMARY KEY,
  workspace_id CHAR(26) NOT NULL,
  ontology_id CHAR(26) NOT NULL,
  version_id CHAR(26) NOT NULL,
  status VARCHAR(16) NOT NULL,
  created_at timestamptz NOT NULL DEFAULT CURRENT_TIMESTAMP,
  finished_at timestamptz NULL,
  deleted_at timestamptz NULL,
  CONSTRAINT foundry_loads_status_chk CHECK (status IN ('writing', 'ready', 'partial', 'failed', 'deleting', 'delete_failed', 'deleted')),
  CONSTRAINT foundry_loads_finished_chk CHECK ((status = 'writing') = (finished_at IS NULL)),
  CONSTRAINT foundry_loads_deleted_chk CHECK ((status = 'deleted') = (deleted_at IS NOT NULL))
);

CREATE INDEX foundry_loads_list_idx ON foundry_loads (ontology_id, created_at, id);

ALTER TABLE foundry_ontologies DROP CONSTRAINT IF EXISTS foundry_ontologies_live_chk;

ALTER TABLE foundry_ontologies
  ADD COLUMN current_load_id CHAR(26) NULL,
  ADD COLUMN extract_owed boolean NOT NULL DEFAULT FALSE,
  ADD CONSTRAINT foundry_ontologies_bound_chk CHECK (deleted_at IS NOT NULL OR live_key IS NOT NULL),
  ADD CONSTRAINT foundry_ontologies_current_chk CHECK (deleted_at IS NULL OR current_load_id IS NULL);

DROP TABLE IF EXISTS foundry_document_extractions CASCADE;

CREATE TABLE foundry_load_extractions (
  load_id CHAR(26) NOT NULL,
  document_id CHAR(26) NOT NULL,
  ontology_id CHAR(26) NOT NULL,
  workspace_id CHAR(26) NOT NULL,
  job_id CHAR(26) NOT NULL,
  status VARCHAR(16) NOT NULL,
  duplicate_of CHAR(26) NULL,
  error_code VARCHAR(16) NULL,
  error_retryable boolean NULL,
  sections INT NOT NULL DEFAULT 0,
  entities INT NOT NULL DEFAULT 0,
  mentions INT NOT NULL DEFAULT 0,
  facts INT NOT NULL DEFAULT 0,
  reviews INT NOT NULL DEFAULT 0,
  unresolved INT NOT NULL DEFAULT 0,
  rejected INT NOT NULL DEFAULT 0,
  usd_micros BIGINT NOT NULL DEFAULT 0,
  input_tokens BIGINT NOT NULL DEFAULT 0,
  output_tokens BIGINT NOT NULL DEFAULT 0,
  artifact_key VARCHAR(1024) NULL,
  finished_at timestamptz NOT NULL DEFAULT CURRENT_TIMESTAMP,
  PRIMARY KEY (load_id, document_id),
  CONSTRAINT foundry_load_extractions_status_chk CHECK (status IN ('extracted', 'duplicate', 'failed')),
  CONSTRAINT foundry_load_extractions_shape_chk CHECK (
 (status = 'duplicate') = (duplicate_of IS NOT NULL) AND
 (status = 'failed') = (error_code IS NOT NULL AND error_retryable IS NOT NULL)
 ),
  CONSTRAINT foundry_load_extractions_code_chk CHECK (error_code IS NULL OR error_code IN ('too_large', 'unsupported', 'model', 'store'))
);

DROP TABLE IF EXISTS foundry_graph_jobs CASCADE;

CREATE TABLE foundry_load_jobs (
  id CHAR(26) NOT NULL PRIMARY KEY,
  workspace_id CHAR(26) NOT NULL,
  ontology_id CHAR(26) NOT NULL,
  version_id CHAR(26) NOT NULL,
  load_id CHAR(26) NOT NULL,
  kind VARCHAR(16) NOT NULL,
  status VARCHAR(16) NOT NULL,
  phase VARCHAR(16) NOT NULL,
  active_key smallint NULL,
  client_token VARCHAR(64) NULL,
  lease_owner VARCHAR(64) NULL,
  lease_until timestamptz NULL,
  attempts INT NOT NULL DEFAULT 0,
  next_attempt_at timestamptz NOT NULL DEFAULT CURRENT_TIMESTAMP,
  error text NULL,
  report jsonb NULL,
  chunks_done INT NOT NULL DEFAULT 0,
  documents_done INT NOT NULL DEFAULT 0,
  documents_total INT NOT NULL DEFAULT 0,
  usd_micros BIGINT NOT NULL DEFAULT 0,
  input_tokens BIGINT NOT NULL DEFAULT 0,
  output_tokens BIGINT NOT NULL DEFAULT 0,
  requested_by_user_id CHAR(26) NULL,
  created_at timestamptz NOT NULL DEFAULT CURRENT_TIMESTAMP,
  started_at timestamptz NULL,
  finished_at timestamptz NULL,
  CONSTRAINT foundry_load_jobs_kind_chk CHECK (kind IN ('load', 'extract', 'delete')),
  CONSTRAINT foundry_load_jobs_load_chk CHECK (kind <> 'load' OR load_id = id),
  CONSTRAINT foundry_load_jobs_status_chk CHECK (status IN ('queued', 'running', 'succeeded', 'budget_exhausted', 'failed', 'cancelled')),
  CONSTRAINT foundry_load_jobs_phase_chk CHECK (phase IN ('provisioning', 'ingest', 'documents', 'finishing', 'deleting')),
  CONSTRAINT foundry_load_jobs_delete_phase_chk CHECK ((kind = 'delete') = (phase = 'deleting')),
  CONSTRAINT foundry_load_jobs_live_chk CHECK ((status IN ('queued', 'running')) = (active_key IS NOT NULL))
);

CREATE UNIQUE INDEX foundry_load_jobs_active_uq ON foundry_load_jobs (ontology_id, active_key);

CREATE UNIQUE INDEX foundry_load_jobs_client_token_uq ON foundry_load_jobs (ontology_id, client_token);

CREATE INDEX foundry_load_jobs_claim_idx ON foundry_load_jobs (status, next_attempt_at);

CREATE INDEX foundry_load_jobs_history_idx ON foundry_load_jobs (ontology_id, kind, created_at, id);

CREATE INDEX foundry_load_jobs_load_idx ON foundry_load_jobs (load_id, created_at, id);

CREATE INDEX foundry_load_jobs_spend_idx ON foundry_load_jobs (workspace_id, created_at);

ALTER TABLE foundry_ontologies
  DROP COLUMN loaded_version_id;

CREATE TABLE foundry_questions (
  id CHAR(26) NOT NULL PRIMARY KEY,
  workspace_id CHAR(26) NOT NULL,
  ontology_id CHAR(26) NOT NULL,
  load_id CHAR(26) NOT NULL,
  version_id CHAR(26) NOT NULL,
  thread_id CHAR(26) NOT NULL,
  question text NOT NULL,
  focus jsonb NULL,
  status VARCHAR(16) NOT NULL,
  result jsonb NULL,
  error text NULL,
  client_token VARCHAR(64) NULL,
  lease_owner VARCHAR(64) NULL,
  lease_until timestamptz NULL,
  attempts INT NOT NULL DEFAULT 0,
  next_attempt_at timestamptz NOT NULL DEFAULT CURRENT_TIMESTAMP,
  max_usd_micros BIGINT NOT NULL,
  reserved_micros BIGINT NOT NULL DEFAULT 0,
  usd_micros BIGINT NOT NULL DEFAULT 0,
  input_tokens BIGINT NOT NULL DEFAULT 0,
  output_tokens BIGINT NOT NULL DEFAULT 0,
  last_seq INT NOT NULL DEFAULT 0,
  asked_by_user_id CHAR(26) NULL,
  charged_at timestamptz NULL,
  created_at timestamptz NOT NULL DEFAULT CURRENT_TIMESTAMP,
  started_at timestamptz NULL,
  finished_at timestamptz NULL,
  CONSTRAINT foundry_questions_status_chk CHECK (status IN ('queued', 'running', 'answered', 'cannot_answer', 'failed', 'cancelled')),
  CONSTRAINT foundry_questions_finished_chk CHECK ((status IN ('queued', 'running')) = (finished_at IS NULL)),
  CONSTRAINT foundry_questions_reserved_chk CHECK (reserved_micros >= 0 AND (status = 'running' OR reserved_micros = 0)),
  CONSTRAINT foundry_questions_spend_chk CHECK (max_usd_micros > 0 AND usd_micros >= 0),
  CONSTRAINT foundry_questions_charged_chk CHECK (charged_at IS NOT NULL OR (status <> 'running' AND usd_micros = 0))
);

CREATE UNIQUE INDEX foundry_questions_client_token_uq ON foundry_questions (ontology_id, client_token);

CREATE INDEX foundry_questions_claim_idx ON foundry_questions (status, next_attempt_at);

CREATE INDEX foundry_questions_list_idx ON foundry_questions (ontology_id, created_at, id);

CREATE INDEX foundry_questions_thread_idx ON foundry_questions (thread_id, created_at, id);

CREATE INDEX foundry_questions_hour_idx ON foundry_questions (workspace_id, created_at);

CREATE INDEX foundry_questions_spend_idx ON foundry_questions (workspace_id, charged_at);

CREATE INDEX foundry_questions_running_idx ON foundry_questions (workspace_id, status);

CREATE TABLE foundry_question_events (
  question_id CHAR(26) NOT NULL,
  seq INT NOT NULL,
  event jsonb NOT NULL,
  created_at timestamptz NOT NULL DEFAULT CURRENT_TIMESTAMP,
  PRIMARY KEY (question_id, seq)
);

CREATE TABLE foundry_document_sets (
  id CHAR(26) NOT NULL PRIMARY KEY,
  workspace_id CHAR(26) NOT NULL,
  ontology_id CHAR(26) NOT NULL,
  name VARCHAR(120) NOT NULL,
  description VARCHAR(1000) NOT NULL DEFAULT '',
  created_by_user_id CHAR(26) NULL,
  created_at timestamptz NOT NULL DEFAULT CURRENT_TIMESTAMP,
  deleted_at timestamptz NULL,
  live_key smallint NULL,
  CONSTRAINT foundry_document_sets_live_chk CHECK ((deleted_at IS NULL) = (live_key IS NOT NULL)),
  CONSTRAINT foundry_document_sets_live_key_chk CHECK (live_key IS NULL OR live_key = 1)
);

CREATE UNIQUE INDEX foundry_document_sets_name_uq ON foundry_document_sets (ontology_id, name, live_key);

ALTER TABLE foundry_documents
  ADD COLUMN set_id CHAR(26) NULL;

CREATE INDEX foundry_documents_set_idx ON foundry_documents (ontology_id, set_id, created_at);

CREATE TABLE foundry_load_documents (
  load_id CHAR(26) NOT NULL,
  document_id CHAR(26) NOT NULL,
  set_id CHAR(26) NOT NULL,
  PRIMARY KEY (load_id, document_id)
);

ALTER TABLE foundry_load_extractions DROP CONSTRAINT IF EXISTS foundry_load_extractions_status_chk;

ALTER TABLE foundry_load_extractions
  ADD CONSTRAINT foundry_load_extractions_status_chk CHECK (status IN ('extracted', 'duplicate', 'failed', 'out_of_scope'));

ALTER TABLE foundry_loads
  ADD COLUMN ingest_violations bigint NULL;

CREATE TABLE foundry_review_decisions (
  id CHAR(26) NOT NULL PRIMARY KEY,
  ontology_id CHAR(26) NOT NULL,
  kind VARCHAR(8) NOT NULL,
  type VARCHAR(120) NOT NULL,
  doc_id CHAR(26) NULL,
  norm_name VARCHAR(512) NULL,
  entity_key VARCHAR(512) NULL,
  prop VARCHAR(120) NULL,
  value jsonb NULL,
  decided_by_user_id CHAR(26) NOT NULL,
  decided_at timestamptz NOT NULL DEFAULT CURRENT_TIMESTAMP,
  identity_key bytea GENERATED ALWAYS AS (decode(md5(coalesce((kind)::text, '') || E'\x1f' || coalesce((type)::text, '') || E'\x1f' || coalesce((doc_id)::text, '') || E'\x1f' || coalesce((norm_name)::text, '') || E'\x1f' || coalesce(((CASE WHEN kind='prop' THEN entity_key ELSE NULL END))::text, '') || E'\x1f' || coalesce((prop)::text, '')), 'hex')) STORED,
  CONSTRAINT foundry_review_decisions_shape_chk CHECK (
 (kind='resolve' AND doc_id IS NOT NULL AND norm_name IS NOT NULL AND prop IS NULL AND value IS NULL) OR
 (kind='prop' AND doc_id IS NULL AND norm_name IS NULL AND entity_key IS NOT NULL AND prop IS NOT NULL AND value IS NOT NULL)
 )
);

CREATE UNIQUE INDEX foundry_review_decisions_identity_uq ON foundry_review_decisions (ontology_id, identity_key);

CREATE INDEX foundry_review_decisions_docs_idx ON foundry_review_decisions (ontology_id, kind, doc_id);

ALTER TABLE foundry_load_extractions
  ADD COLUMN attributes INT NOT NULL DEFAULT 0,
  ADD COLUMN attribute_reviews INT NOT NULL DEFAULT 0,
  ADD COLUMN prop_conflicts INT NOT NULL DEFAULT 0,
  ADD COLUMN created INT NOT NULL DEFAULT 0,
  ADD COLUMN identifiers_unverified INT NOT NULL DEFAULT 0,
  ADD COLUMN attributes_over_entries INT NOT NULL DEFAULT 0,
  ADD COLUMN resolved_user INT NOT NULL DEFAULT 0,
  ADD COLUMN resolved_adjudicated INT NOT NULL DEFAULT 0,
  ADD COLUMN resolved_identifier INT NOT NULL DEFAULT 0,
  ADD COLUMN resolved_name INT NOT NULL DEFAULT 0,
  ADD COLUMN resolved_alias INT NOT NULL DEFAULT 0,
  ADD COLUMN resolved_created INT NOT NULL DEFAULT 0;

CREATE TABLE foundry_load_decisions (
  load_id CHAR(26) NOT NULL,
  id CHAR(26) NOT NULL,
  ontology_id CHAR(26) NOT NULL,
  kind VARCHAR(8) NOT NULL,
  type VARCHAR(120) NOT NULL,
  doc_id CHAR(26) NULL,
  norm_name VARCHAR(512) NULL,
  entity_key VARCHAR(512) NULL,
  prop VARCHAR(120) NULL,
  value jsonb NULL,
  decided_by_user_id CHAR(26) NOT NULL,
  decided_at timestamptz NOT NULL,
  PRIMARY KEY (load_id, id)
);

ALTER TABLE foundry_ontology_generations
  ADD COLUMN revise_result jsonb NULL;

ALTER TABLE foundry_documents ALTER COLUMN set_id TYPE CHAR(26);

ALTER TABLE foundry_documents ALTER COLUMN set_id SET NOT NULL;

CREATE INDEX foundry_ontology_generations_workspace_idx ON foundry_ontology_generations (workspace_id, created_at);

ALTER TABLE foundry_ontology_versions
  ADD COLUMN document_set_ids jsonb NULL;

CREATE TABLE foundry_data_layouts (
  workspace_id CHAR(26) NOT NULL PRIMARY KEY,
  layout jsonb NOT NULL,
  revision BIGINT NOT NULL,
  updated_by_user_id CHAR(26) NULL,
  updated_at timestamptz NOT NULL DEFAULT CURRENT_TIMESTAMP
);

ALTER TABLE foundry_documents ALTER COLUMN ontology_id TYPE CHAR(26);

ALTER TABLE foundry_documents ALTER COLUMN ontology_id DROP NOT NULL;

CREATE UNIQUE INDEX foundry_documents_workspace_client_token_uq ON foundry_documents (workspace_id, client_token);

CREATE INDEX foundry_documents_workspace_sha256_idx ON foundry_documents (workspace_id, sha256);

CREATE INDEX foundry_documents_workspace_set_idx ON foundry_documents (workspace_id, set_id, created_at);

ALTER TABLE foundry_document_sets ALTER COLUMN ontology_id TYPE CHAR(26);

ALTER TABLE foundry_document_sets ALTER COLUMN ontology_id DROP NOT NULL;

CREATE INDEX foundry_document_sets_workspace_name_idx ON foundry_document_sets (workspace_id, name, live_key);

CREATE TABLE foundry_document_reads (
  document_id CHAR(26) NOT NULL,
  mode VARCHAR(16) NOT NULL,
  workspace_id CHAR(26) NOT NULL,
  status VARCHAR(16) NOT NULL,
  attempts INT NOT NULL DEFAULT 0,
  next_attempt_at timestamptz NOT NULL DEFAULT CURRENT_TIMESTAMP,
  claim_token CHAR(26) NULL,
  claimed_until timestamptz NULL,
  job_id VARCHAR(128) NULL,
  page_count INT NULL,
  row_count BIGINT NULL,
  usd_micros BIGINT NOT NULL DEFAULT 0,
  text_sha256 CHAR(64) NULL,
  artifact_key VARCHAR(1024) NULL,
  error_code VARCHAR(16) NULL,
  last_error VARCHAR(1024) NULL,
  requested_by_user_id CHAR(26) NULL,
  created_at timestamptz NOT NULL DEFAULT CURRENT_TIMESTAMP,
  finished_at timestamptz NULL,
  PRIMARY KEY (document_id, mode),
  CONSTRAINT foundry_document_reads_mode_chk CHECK (mode IN ('standard', 'deep')),
  CONSTRAINT foundry_document_reads_status_chk CHECK (status IN ('queued', 'running', 'submitted', 'succeeded', 'failed')),
  CONSTRAINT foundry_document_reads_shape_chk CHECK (
 (status <> 'submitted' OR job_id IS NOT NULL) AND
 (status = 'succeeded') = (artifact_key IS NOT NULL) AND
 (status = 'failed') = (error_code IS NOT NULL) AND
 (page_count IS NULL OR row_count IS NULL)
 ),
  CONSTRAINT foundry_document_reads_code_chk CHECK (error_code IS NULL OR error_code IN ('too_large', 'unsupported'))
);

CREATE INDEX foundry_document_reads_due_idx ON foundry_document_reads (status, next_attempt_at);

CREATE INDEX foundry_document_reads_workspace_idx ON foundry_document_reads (workspace_id, created_at);

ALTER TABLE connectors
  ADD COLUMN sync_every_seconds INT NULL,
  ADD COLUMN next_sync_at timestamptz NULL,
  ADD COLUMN schedule_paused VARCHAR(255) NULL,
  ADD COLUMN change_cursor jsonb NULL;

CREATE INDEX connectors_due_idx ON connectors (next_sync_at);

ALTER TABLE connector_syncs
  ADD COLUMN origin VARCHAR(16) NOT NULL DEFAULT 'manual',
  ADD COLUMN mode VARCHAR(16) NOT NULL DEFAULT 'changes';

ALTER TABLE connector_tables
  ADD COLUMN content_digest bytea NULL,
  ADD COLUMN change_seq BIGINT NOT NULL DEFAULT 0,
  ADD COLUMN reconciled_at timestamptz NULL;

CREATE TABLE connector_change_batches (
  id CHAR(26) NOT NULL PRIMARY KEY,
  workspace_id CHAR(26) NOT NULL,
  connector_id CHAR(26) NOT NULL,
  table_name VARCHAR(255) NOT NULL,
  seq BIGINT NOT NULL,
  sync_id CHAR(26) NOT NULL,
  kind VARCHAR(16) NOT NULL,
  s3_key VARCHAR(1024) NULL,
  inserts BIGINT NOT NULL,
  updates BIGINT NOT NULL,
  deletes BIGINT NOT NULL,
  created_at timestamptz NOT NULL DEFAULT CURRENT_TIMESTAMP
);

CREATE UNIQUE INDEX connector_change_batches_seq_uq ON connector_change_batches (connector_id, table_name, seq);

CREATE INDEX connector_change_batches_sync_idx ON connector_change_batches (sync_id, table_name);

CREATE INDEX connector_change_batches_age_idx ON connector_change_batches (created_at);

CREATE TABLE connector_replaced_snapshots (
  id CHAR(26) NOT NULL PRIMARY KEY,
  workspace_id CHAR(26) NOT NULL,
  connector_id CHAR(26) NOT NULL,
  s3_key VARCHAR(1024) NOT NULL,
  replaced_at timestamptz NOT NULL DEFAULT CURRENT_TIMESTAMP
);

CREATE INDEX connector_replaced_snapshots_age_idx ON connector_replaced_snapshots (replaced_at);

ALTER TABLE foundry_load_jobs
  ADD COLUMN sources jsonb NULL;

ALTER TABLE foundry_ontologies
  ADD COLUMN auto_refresh boolean NOT NULL DEFAULT TRUE,
  ADD COLUMN refresh_due_at timestamptz NULL;

CREATE INDEX foundry_ontologies_refresh_idx ON foundry_ontologies (refresh_due_at);

ALTER TABLE foundry_loads
  ADD COLUMN origin VARCHAR(16) NOT NULL DEFAULT 'user',
  ADD COLUMN refreshes_load_id CHAR(26) NULL;

CREATE TABLE foundry_enrichment_consents (
  id CHAR(26) NOT NULL PRIMARY KEY,
  workspace_id CHAR(26) NOT NULL,
  enabled boolean NOT NULL,
  monthly_credit_cap BIGINT NOT NULL,
  notice_version VARCHAR(32) NOT NULL,
  user_id CHAR(26) NOT NULL,
  created_at timestamptz NOT NULL DEFAULT CURRENT_TIMESTAMP,
  CONSTRAINT foundry_enrichment_consents_cap_chk CHECK (monthly_credit_cap >= 0)
);

CREATE INDEX foundry_enrichment_consents_workspace_idx ON foundry_enrichment_consents (workspace_id, created_at, id);

CREATE TABLE foundry_load_enrichments (
  load_id CHAR(26) NOT NULL PRIMARY KEY,
  workspace_id CHAR(26) NOT NULL,
  ontology_id CHAR(26) NOT NULL,
  job_id CHAR(26) NOT NULL,
  status VARCHAR(16) NOT NULL,
  stopped_by VARCHAR(16) NULL,
  claim_by timestamptz NULL,
  deadline timestamptz NULL,
  lease_owner VARCHAR(64) NULL,
  lease_until timestamptz NULL,
  batch_cursor INT NOT NULL DEFAULT 0,
  reserved_credits BIGINT NOT NULL DEFAULT 0,
  inflight_credits BIGINT NOT NULL DEFAULT 0,
  counts jsonb NULL,
  plan_key VARCHAR(1024) NULL,
  carried_key VARCHAR(1024) NULL,
  profiles_key VARCHAR(1024) NULL,
  results_key VARCHAR(1024) NULL,
  applied_key VARCHAR(1024) NULL,
  content_sha256 CHAR(64) NULL,
  stop_requested CHAR(26) NULL,
  cancel_requested boolean NOT NULL DEFAULT FALSE,
  purged_at timestamptz NULL,
  created_at timestamptz NOT NULL DEFAULT CURRENT_TIMESTAMP,
  claimed_at timestamptz NULL,
  ended_at timestamptz NULL,
  published_at timestamptz NULL,
  calls_deleted_at timestamptz NULL,
  CONSTRAINT foundry_load_enrichments_status_chk CHECK (status IN ('preparing', 'queued', 'running', 'done', 'partial', 'off', 'failed', 'cancelled')),
  CONSTRAINT foundry_load_enrichments_stopped_chk CHECK ((status = 'partial') = (stopped_by IS NOT NULL)),
  CONSTRAINT foundry_load_enrichments_stopped_by_chk CHECK (stopped_by IS NULL OR stopped_by IN ('cap', 'provider_credits', 'provider', 'time', 'busy', 'stopped', 'pro', 'flag')),
  CONSTRAINT foundry_load_enrichments_ended_chk CHECK ((status IN ('preparing', 'queued', 'running')) = (ended_at IS NULL)),
  CONSTRAINT foundry_load_enrichments_queued_chk CHECK (status <> 'queued' OR claim_by IS NOT NULL),
  CONSTRAINT foundry_load_enrichments_running_chk CHECK (status <> 'running' OR (deadline IS NOT NULL AND lease_owner IS NOT NULL AND lease_until IS NOT NULL)),
  CONSTRAINT foundry_load_enrichments_applied_chk CHECK ((applied_key IS NULL) = (content_sha256 IS NULL)),
  CONSTRAINT foundry_load_enrichments_credits_chk CHECK (batch_cursor >= 0 AND inflight_credits >= 0 AND inflight_credits <= reserved_credits)
);

CREATE INDEX foundry_load_enrichments_ontology_idx ON foundry_load_enrichments (ontology_id, created_at);

CREATE INDEX foundry_load_enrichments_claim_idx ON foundry_load_enrichments (status, claim_by);

CREATE TABLE foundry_enrichment_charges (
  load_id CHAR(26) NOT NULL,
  batch INT NOT NULL,
  workspace_id CHAR(26) NOT NULL,
  credits BIGINT NOT NULL,
  uncertain_credits BIGINT NOT NULL,
  charged_at timestamptz NOT NULL DEFAULT CURRENT_TIMESTAMP,
  PRIMARY KEY (load_id, batch),
  CONSTRAINT foundry_enrichment_charges_credits_chk CHECK (batch >= 0 AND credits >= 0 AND uncertain_credits >= 0)
);

CREATE INDEX foundry_enrichment_charges_workspace_idx ON foundry_enrichment_charges (workspace_id, charged_at);

CREATE TABLE foundry_enrichment_provider (
  provider VARCHAR(32) NOT NULL PRIMARY KEY,
  halted_until timestamptz NULL,
  halt_code VARCHAR(32) NULL
);

CREATE TABLE foundry_enrichment_purges (
  ontology_id CHAR(26) NOT NULL PRIMARY KEY,
  workspace_id CHAR(26) NOT NULL,
  requested_at timestamptz NOT NULL DEFAULT CURRENT_TIMESTAMP,
  attempts INT NOT NULL DEFAULT 0,
  last_load_id CHAR(26) NULL,
  done_at timestamptz NULL
);

ALTER TABLE foundry_documents
  ADD COLUMN external_id VARCHAR(255) NULL,
  ADD COLUMN source_version VARCHAR(128) NULL,
  ADD COLUMN source_at timestamptz NULL,
  ADD COLUMN source_url VARCHAR(2048) NULL,
  ADD COLUMN live_external_id VARCHAR(255)
 GENERATED ALWAYS AS ((CASE WHEN status = 'uploaded' THEN external_id ELSE NULL END)) STORED,
  ADD CONSTRAINT foundry_documents_source_chk CHECK (
 (external_id IS NULL) = (source_version IS NULL) AND
 (external_id IS NULL) = (source_at IS NULL) AND
 (external_id IS NULL) = (client_token IS NOT NULL) AND
 (external_id IS NULL OR (status <> 'pending_upload' AND created_by_user_id IS NULL)) AND
 (source_url IS NULL OR external_id IS NOT NULL));

ALTER TABLE foundry_documents ALTER COLUMN client_token TYPE VARCHAR(64);

ALTER TABLE foundry_documents ALTER COLUMN client_token DROP NOT NULL;

CREATE UNIQUE INDEX foundry_documents_live_external_uq ON foundry_documents (set_id, live_external_id);

ALTER TABLE foundry_document_sets
  ADD COLUMN connector_id CHAR(26) NULL,
  ADD COLUMN stream VARCHAR(32) NULL,
  ADD CONSTRAINT foundry_document_sets_owner_chk CHECK (
 (connector_id IS NULL) = (stream IS NULL) AND (connector_id IS NULL OR created_by_user_id IS NULL));

CREATE UNIQUE INDEX foundry_document_sets_stream_uq ON foundry_document_sets (connector_id, stream);

CREATE TABLE foundry_document_purges (
  document_id CHAR(26) NOT NULL PRIMARY KEY,
  workspace_id CHAR(26) NOT NULL,
  created_at timestamptz NOT NULL DEFAULT CURRENT_TIMESTAMP
);

CREATE INDEX foundry_document_purges_age_idx ON foundry_document_purges (created_at);

CREATE TABLE foundry_event_batches (
  id CHAR(26) NOT NULL PRIMARY KEY,
  workspace_id CHAR(26) NOT NULL,
  connector_id CHAR(26) NOT NULL,
  seq BIGINT NOT NULL,
  client_token VARCHAR(64) NULL,
  s3_key VARCHAR(1024) NOT NULL,
  events INT NOT NULL,
  bytes BIGINT NOT NULL,
  first_at timestamptz NOT NULL,
  last_at timestamptz NOT NULL,
  created_at timestamptz NOT NULL DEFAULT CURRENT_TIMESTAMP
);

CREATE UNIQUE INDEX foundry_event_batches_seq_uq ON foundry_event_batches (connector_id, seq);

CREATE UNIQUE INDEX foundry_event_batches_token_uq ON foundry_event_batches (connector_id, client_token);

CREATE INDEX foundry_event_batches_day_idx ON foundry_event_batches (workspace_id, created_at);

CREATE TABLE foundry_event_source_tokens (
  id CHAR(26) NOT NULL PRIMARY KEY,
  workspace_id CHAR(26) NOT NULL,
  connector_id CHAR(26) NOT NULL,
  hash CHAR(64) NOT NULL,
  prefix VARCHAR(16) NOT NULL,
  created_by CHAR(26) NOT NULL,
  created_at timestamptz NOT NULL DEFAULT CURRENT_TIMESTAMP,
  revoked_at timestamptz NULL,
  last_used_at timestamptz NULL
);

CREATE UNIQUE INDEX foundry_event_source_tokens_hash_uq ON foundry_event_source_tokens (hash);

CREATE INDEX foundry_event_source_tokens_source_idx ON foundry_event_source_tokens (connector_id, created_at);

CREATE TABLE foundry_document_set_spend (
  set_id CHAR(26) NOT NULL,
  month DATE NOT NULL,
  workspace_id CHAR(26) NOT NULL,
  usd_micros BIGINT NOT NULL DEFAULT 0,
  skipped boolean NOT NULL DEFAULT FALSE,
  PRIMARY KEY (set_id, month)
);

CREATE INDEX foundry_document_set_spend_workspace_idx ON foundry_document_set_spend (workspace_id, month);

CREATE TABLE foundry_ai_configs (
  id CHAR(26) NOT NULL PRIMARY KEY,
  workspace_id CHAR(26) NOT NULL,
  kind VARCHAR(32) NOT NULL,
  settings jsonb NOT NULL,
  secret_ciphertext bytea NULL,
  secret_key_id VARCHAR(32) NULL,
  secret_hint VARCHAR(64) NULL,
  probe_state VARCHAR(16) NOT NULL,
  probe_attempts INT NOT NULL DEFAULT 0,
  probe_owner VARCHAR(64) NULL,
  probe_until timestamptz NULL,
  probe_failure VARCHAR(32) NULL,
  probe_detail VARCHAR(32) NULL,
  probe_report jsonb NULL,
  created_by CHAR(26) NOT NULL,
  created_at timestamptz NOT NULL DEFAULT CURRENT_TIMESTAMP,
  probed_at timestamptz NULL,
  CONSTRAINT foundry_ai_configs_secret_chk CHECK ((secret_ciphertext IS NULL) = (secret_key_id IS NULL)),
  CONSTRAINT foundry_ai_configs_state_chk CHECK (probe_state IN ('queued', 'running', 'passed', 'failed', 'superseded')),
  CONSTRAINT foundry_ai_configs_running_chk CHECK (probe_state <> 'running' OR (probe_owner IS NOT NULL AND probe_until IS NOT NULL)),
  CONSTRAINT foundry_ai_configs_failed_chk CHECK ((probe_state = 'failed') = (probe_failure IS NOT NULL)),
  CONSTRAINT foundry_ai_configs_attempts_chk CHECK (probe_attempts >= 0)
);

CREATE INDEX foundry_ai_configs_workspace_idx ON foundry_ai_configs (workspace_id, created_at, id);

CREATE INDEX foundry_ai_configs_probe_idx ON foundry_ai_configs (probe_state, probe_until, created_at);

CREATE TABLE foundry_ai_activations (
  id CHAR(26) NOT NULL PRIMARY KEY,
  workspace_id CHAR(26) NOT NULL,
  config_id CHAR(26) NULL,
  user_id CHAR(26) NOT NULL,
  created_at timestamptz NOT NULL DEFAULT CURRENT_TIMESTAMP
);

CREATE INDEX foundry_ai_activations_workspace_idx ON foundry_ai_activations (workspace_id, created_at, id);

ALTER TABLE foundry_ontology_generations
  ADD COLUMN model_provider VARCHAR(32) NULL;

ALTER TABLE foundry_ontology_generations ALTER COLUMN model TYPE VARCHAR(255);

ALTER TABLE foundry_ontology_generations ALTER COLUMN model DROP NOT NULL;

ALTER TABLE foundry_load_jobs DROP CONSTRAINT IF EXISTS foundry_load_jobs_kind_chk;

ALTER TABLE foundry_load_jobs
  ADD CONSTRAINT foundry_load_jobs_kind_chk CHECK (kind IN ('load', 'extract', 'delete', 'apply'));

ALTER TABLE foundry_loads
  ADD COLUMN applied_at timestamptz NULL;

CREATE TABLE foundry_load_sources (
  load_id CHAR(26) NOT NULL,
  connector_id CHAR(26) NOT NULL,
  table_name VARCHAR(255) NOT NULL,
  s3_key VARCHAR(1024) NOT NULL,
  sync_id CHAR(26) NOT NULL,
  change_seq BIGINT NOT NULL,
  synced_at timestamptz NULL,
  updated_at timestamptz NOT NULL DEFAULT CURRENT_TIMESTAMP,
  PRIMARY KEY (load_id, connector_id, table_name)
);

CREATE TABLE foundry_notifications (
  id CHAR(26) NOT NULL PRIMARY KEY,
  kind VARCHAR(32) NOT NULL,
  subject_id CHAR(26) NOT NULL,
  workspace_id CHAR(26) NOT NULL,
  user_id CHAR(26) NOT NULL,
  ontology_id CHAR(26) NULL,
  status VARCHAR(16) NOT NULL DEFAULT 'pending',
  attempts INT NOT NULL DEFAULT 0,
  next_attempt_at timestamptz NOT NULL DEFAULT CURRENT_TIMESTAMP,
  claim_token CHAR(26) NULL,
  claimed_until timestamptz NULL,
  last_error text NULL,
  created_at timestamptz NOT NULL DEFAULT CURRENT_TIMESTAMP,
  sent_at timestamptz NULL,
  CONSTRAINT foundry_notifications_kind_chk CHECK (kind IN ('ontology_ready', 'sample_follow_up')),
  CONSTRAINT foundry_notifications_status_chk CHECK (status IN ('pending', 'sent', 'skipped', 'failed')),
  CONSTRAINT foundry_notifications_ontology_chk CHECK ((kind = 'ontology_ready') = (ontology_id IS NOT NULL)),
  CONSTRAINT foundry_notifications_sent_chk CHECK ((status = 'sent') = (sent_at IS NOT NULL)),
  CONSTRAINT foundry_notifications_why_chk CHECK (status NOT IN ('skipped', 'failed') OR last_error IS NOT NULL),
  CONSTRAINT foundry_notifications_claim_chk CHECK ((claim_token IS NULL) = (claimed_until IS NULL) AND
 (status = 'pending' OR claim_token IS NULL))
);

CREATE UNIQUE INDEX foundry_notifications_subject_uq ON foundry_notifications (kind, subject_id);

CREATE INDEX foundry_notifications_claim_idx ON foundry_notifications (status, next_attempt_at);

CREATE INDEX foundry_ontology_generations_finished_idx ON foundry_ontology_generations (finished_at);

CREATE TABLE foundry_load_access (
  load_id CHAR(26) NOT NULL PRIMARY KEY,
  created_at timestamptz NOT NULL DEFAULT CURRENT_TIMESTAMP
);

CREATE TABLE foundry_review_decision_documents (
  decision_id CHAR(26) NOT NULL,
  document_id CHAR(26) NOT NULL,
  PRIMARY KEY (decision_id, document_id)
);

CREATE TABLE foundry_access_grants (
  id CHAR(26) NOT NULL PRIMARY KEY,
  workspace_id CHAR(26) NOT NULL,
  principal_kind VARCHAR(24) NOT NULL,
  principal_id CHAR(26) NOT NULL,
  target_kind VARCHAR(16) NOT NULL,
  connector_id CHAR(26) NOT NULL DEFAULT '',
  table_name VARCHAR(255) NOT NULL DEFAULT '',
  document_set_id CHAR(26) NOT NULL DEFAULT '',
  created_by_user_id CHAR(26) NULL,
  created_at timestamptz NOT NULL DEFAULT CURRENT_TIMESTAMP,
  CONSTRAINT foundry_access_grants_principal_chk CHECK (principal_kind IN ('user', 'service_credential', 'team') AND principal_id <> ''),
  CONSTRAINT foundry_access_grants_target_chk CHECK (
 (target_kind = 'connector' AND connector_id <> '' AND table_name = '' AND document_set_id = '') OR
 (target_kind = 'table' AND connector_id <> '' AND table_name <> '' AND document_set_id = '') OR
 (target_kind = 'document_set' AND connector_id = '' AND table_name = '' AND document_set_id <> '') OR
 (target_kind = 'enrichment' AND connector_id = '' AND table_name = '' AND document_set_id = ''))
);

CREATE UNIQUE INDEX foundry_access_grants_uq ON foundry_access_grants (workspace_id, principal_kind, principal_id, target_kind, connector_id, table_name, document_set_id);

CREATE INDEX foundry_access_grants_connector_idx ON foundry_access_grants (workspace_id, connector_id);

CREATE INDEX foundry_access_grants_set_idx ON foundry_access_grants (workspace_id, document_set_id);

CREATE TABLE foundry_question_grantees (
  question_id CHAR(26) NOT NULL PRIMARY KEY,
  ontology_id CHAR(26) NOT NULL,
  principal_kind VARCHAR(24) NOT NULL,
  principal_id CHAR(26) NOT NULL,
  seen jsonb NULL,
  CONSTRAINT foundry_question_grantees_principal_chk CHECK (principal_kind IN ('user', 'service_credential'))
);

CREATE INDEX foundry_question_grantees_principal_idx ON foundry_question_grantees (ontology_id, principal_kind, principal_id);

CREATE INDEX foundry_question_grantees_asker_idx ON foundry_question_grantees (principal_kind, principal_id);

CREATE TABLE foundry_restricted_members (
  workspace_id CHAR(26) NOT NULL,
  user_id CHAR(26) NOT NULL,
  created_by_user_id CHAR(26) NULL,
  created_at timestamptz NOT NULL DEFAULT CURRENT_TIMESTAMP,
  PRIMARY KEY (workspace_id, user_id)
);

CREATE TABLE foundry_teams (
  id CHAR(26) NOT NULL PRIMARY KEY,
  workspace_id CHAR(26) NOT NULL,
  name VARCHAR(120) NOT NULL,
  created_by_user_id CHAR(26) NULL,
  created_at timestamptz NOT NULL DEFAULT CURRENT_TIMESTAMP
);

CREATE UNIQUE INDEX foundry_teams_name_uq ON foundry_teams (workspace_id, name);

CREATE TABLE foundry_team_members (
  team_id CHAR(26) NOT NULL,
  workspace_id CHAR(26) NOT NULL,
  user_id CHAR(26) NOT NULL,
  PRIMARY KEY (team_id, user_id)
);

CREATE INDEX foundry_team_members_user_idx ON foundry_team_members (workspace_id, user_id);

ALTER TABLE connectors
  ADD COLUMN account_id VARCHAR(64) NULL,
  ADD COLUMN account_user_id CHAR(26) NULL,
  ADD COLUMN account_label VARCHAR(255) NULL,
  ADD COLUMN account_identity VARCHAR(255) NULL,
  ADD COLUMN account_generation INT NOT NULL DEFAULT 0,
  ADD COLUMN account_broken VARCHAR(32) NULL,
  ADD COLUMN account_broken_at timestamptz NULL,
  ADD COLUMN account_checked_at timestamptz NULL,
  ADD COLUMN account_connected_at timestamptz NULL;

CREATE INDEX connectors_account_user_idx ON connectors (workspace_id, account_user_id);

CREATE INDEX connectors_account_checked_idx ON connectors (account_checked_at);

CREATE TABLE foundry_connector_sign_ins (
  id CHAR(26) NOT NULL PRIMARY KEY,
  workspace_id CHAR(26) NOT NULL,
  kind VARCHAR(32) NOT NULL,
  name VARCHAR(120) NOT NULL,
  config jsonb NOT NULL,
  connector_id CHAR(26) NULL,
  status VARCHAR(16) NOT NULL,
  failure VARCHAR(32) NULL,
  discovery_problem VARCHAR(512) NULL,
  identity_changed boolean NOT NULL DEFAULT false,
  verifier_ciphertext bytea NULL,
  verifier_key_id VARCHAR(32) NULL,
  account_id VARCHAR(64) NULL,
  created_by_user_id CHAR(26) NOT NULL,
  client_token VARCHAR(64) NULL,
  created_at timestamptz NOT NULL DEFAULT CURRENT_TIMESTAMP,
  updated_at timestamptz NOT NULL DEFAULT CURRENT_TIMESTAMP,
  expires_at timestamptz NOT NULL,
  CONSTRAINT foundry_connector_sign_ins_status_chk CHECK (status IN ('pending', 'authorizing', 'finishing', 'connected', 'declined', 'failed')),
  CONSTRAINT foundry_connector_sign_ins_failure_chk CHECK ((status = 'failed') = (failure IS NOT NULL)),
  CONSTRAINT foundry_connector_sign_ins_connected_chk CHECK (status <> 'connected' OR connector_id IS NOT NULL)
);

CREATE UNIQUE INDEX foundry_connector_sign_ins_client_token_uq ON foundry_connector_sign_ins (workspace_id, created_by_user_id, client_token);

CREATE INDEX foundry_connector_sign_ins_workspace_idx ON foundry_connector_sign_ins (workspace_id, created_at);

CREATE INDEX foundry_connector_sign_ins_user_idx ON foundry_connector_sign_ins (created_by_user_id, created_at);

CREATE INDEX foundry_connector_sign_ins_connector_idx ON foundry_connector_sign_ins (connector_id);

CREATE INDEX foundry_connector_sign_ins_expiry_idx ON foundry_connector_sign_ins (expires_at);

CREATE TABLE foundry_connector_account_purges (
  id CHAR(26) NOT NULL PRIMARY KEY,
  workspace_id CHAR(26) NOT NULL,
  kind VARCHAR(32) NOT NULL,
  account_id VARCHAR(64) NOT NULL,
  user_id CHAR(26) NOT NULL,
  attempts INT NOT NULL DEFAULT 0,
  next_attempt_at timestamptz NOT NULL DEFAULT CURRENT_TIMESTAMP,
  last_error VARCHAR(512) NULL,
  created_at timestamptz NOT NULL DEFAULT CURRENT_TIMESTAMP
);

CREATE UNIQUE INDEX foundry_connector_account_purges_account_uq ON foundry_connector_account_purges (workspace_id, kind, account_id);

CREATE INDEX foundry_connector_account_purges_due_idx ON foundry_connector_account_purges (next_attempt_at);

CREATE TABLE foundry_heal_findings (
  ontology_id CHAR(26) NOT NULL,
  fingerprint CHAR(64) NOT NULL,
  kind VARCHAR(32) NOT NULL,
  status VARCHAR(16) NOT NULL,
  base_version_id CHAR(26) NOT NULL,
  load_id CHAR(26) NOT NULL,
  finding jsonb NOT NULL,
  support BIGINT NOT NULL,
  sources BIGINT NOT NULL,
  support_at_dismissal BIGINT NULL,
  dismissed_by CHAR(26) NULL,
  PRIMARY KEY (ontology_id, fingerprint),
  CONSTRAINT foundry_heal_findings_status_chk CHECK (status IN ('open', 'dismissed', 'superseded', 'drafting', 'checking', 'approved', 'failed')),
  CONSTRAINT foundry_heal_findings_counts_chk CHECK (support >= 0 AND sources >= 0),
  CONSTRAINT foundry_heal_findings_dismissal_chk CHECK (
 (dismissed_by IS NULL) = (support_at_dismissal IS NULL) AND (status <> 'dismissed' OR dismissed_by IS NOT NULL)
 )
);

CREATE INDEX foundry_heal_findings_list_idx ON foundry_heal_findings (ontology_id, status, support DESC, fingerprint);

CREATE TABLE foundry_heal_runs (
  id CHAR(26) NOT NULL PRIMARY KEY,
  ontology_id CHAR(26) NOT NULL,
  load_id CHAR(26) NOT NULL,
  status VARCHAR(16) NOT NULL,
  pages INT NOT NULL DEFAULT 0,
  cuts INT NOT NULL DEFAULT 0,
  rows_measured boolean NOT NULL DEFAULT FALSE,
  active_key smallint NULL,
  lease_until timestamptz NULL,
  created_at timestamptz NOT NULL DEFAULT CURRENT_TIMESTAMP,
  finished_at timestamptz NULL,
  CONSTRAINT foundry_heal_runs_status_chk CHECK (status IN ('running', 'complete', 'incomplete', 'failed')),
  CONSTRAINT foundry_heal_runs_live_chk CHECK (
 (status = 'running') = (active_key IS NOT NULL) AND (status = 'running') = (lease_until IS NOT NULL) AND
 (status = 'running') = (finished_at IS NULL) AND (active_key IS NULL OR active_key = 1)
 ),
  CONSTRAINT foundry_heal_runs_counts_chk CHECK (pages >= 0 AND cuts >= 0 AND cuts <= pages)
);

CREATE UNIQUE INDEX foundry_heal_runs_active_uq ON foundry_heal_runs (ontology_id, active_key);

CREATE INDEX foundry_heal_runs_load_idx ON foundry_heal_runs (ontology_id, load_id, created_at, id);

CREATE INDEX foundry_heal_runs_newest_idx ON foundry_heal_runs (ontology_id, created_at, id);

ALTER TABLE foundry_review_decisions DROP CONSTRAINT IF EXISTS foundry_review_decisions_shape_chk;

ALTER TABLE foundry_review_decisions
  DROP COLUMN identity_key,
  ADD COLUMN claim_key CHAR(64) NULL,
  ADD COLUMN claim_section integer NULL,
  ADD COLUMN claim_start integer NULL,
  ADD COLUMN claim_end integer NULL,
  ADD COLUMN statement_hash CHAR(64) NULL,
  ADD COLUMN identity_key bytea GENERATED ALWAYS AS (decode(md5(coalesce((kind)::text, '') || E'\x1f' || coalesce((type)::text, '') || E'\x1f' || coalesce((doc_id)::text, '') || E'\x1f' || coalesce((norm_name)::text, '') || E'\x1f' || coalesce(((CASE WHEN kind='prop' THEN entity_key ELSE NULL END))::text, '') || E'\x1f' || coalesce((prop)::text, '') || E'\x1f' || coalesce((claim_key)::text, '') || E'\x1f' || coalesce((claim_section)::text, '') || E'\x1f' || coalesce((claim_start)::text, '') || E'\x1f' || coalesce((claim_end)::text, '')), 'hex')) STORED,
  ADD CONSTRAINT foundry_review_decisions_shape_chk CHECK (
 (kind='resolve' AND doc_id IS NOT NULL AND norm_name IS NOT NULL AND prop IS NULL AND value IS NULL AND claim_key IS NULL AND claim_section IS NULL AND claim_start IS NULL AND claim_end IS NULL AND statement_hash IS NULL) OR
 (kind='prop' AND doc_id IS NULL AND norm_name IS NULL AND entity_key IS NOT NULL AND prop IS NOT NULL AND value IS NOT NULL AND claim_key IS NULL AND claim_section IS NULL AND claim_start IS NULL AND claim_end IS NULL AND statement_hash IS NULL) OR
 (kind='release' AND type='' AND doc_id IS NOT NULL AND claim_key IS NOT NULL AND claim_section IS NOT NULL AND claim_start IS NOT NULL AND claim_end IS NOT NULL AND statement_hash IS NOT NULL AND claim_start < claim_end AND norm_name IS NULL AND entity_key IS NULL AND prop IS NULL AND value IS NULL)
 );

DROP INDEX IF EXISTS foundry_review_decisions_identity_uq;

CREATE UNIQUE INDEX foundry_review_decisions_identity_uq ON foundry_review_decisions (ontology_id, identity_key);

ALTER TABLE foundry_load_decisions
  ADD COLUMN claim_key CHAR(64) NULL,
  ADD COLUMN claim_section integer NULL,
  ADD COLUMN claim_start integer NULL,
  ADD COLUMN claim_end integer NULL,
  ADD COLUMN statement_hash CHAR(64) NULL;

ALTER TABLE foundry_teams
  ADD COLUMN directory_id VARCHAR(64) NULL,
  ADD COLUMN directory_group_id VARCHAR(64) NULL,
  ADD COLUMN directory_provider VARCHAR(64) NULL;

CREATE UNIQUE INDEX foundry_teams_directory_group_uq ON foundry_teams (workspace_id, directory_group_id);

CREATE TABLE foundry_team_left_out (
  team_id CHAR(26) NOT NULL,
  workspace_id CHAR(26) NOT NULL,
  user_id CHAR(26) NOT NULL,
  PRIMARY KEY (team_id, user_id)
);

CREATE INDEX foundry_team_left_out_user_idx ON foundry_team_left_out (workspace_id, user_id);

ALTER TABLE foundry_load_jobs DROP CONSTRAINT IF EXISTS foundry_load_jobs_kind_chk;

ALTER TABLE foundry_load_jobs
  ADD CONSTRAINT foundry_load_jobs_kind_chk CHECK (kind IN ('load', 'extract', 'delete', 'apply', 'resend'));

CREATE TABLE foundry_load_resends (
  load_id CHAR(26) NOT NULL,
  document_id CHAR(26) NOT NULL,
  reason VARCHAR(16) NOT NULL,
  status VARCHAR(8) NOT NULL DEFAULT 'owed',
  requests INT NOT NULL DEFAULT 1,
  requested_at timestamptz NOT NULL DEFAULT CURRENT_TIMESTAMP,
  ended_at timestamptz NULL,
  job_id CHAR(26) NULL,
  PRIMARY KEY (load_id, document_id, reason),
  CONSTRAINT foundry_load_resends_status_chk CHECK (status IN ('owed', 'done')),
  CONSTRAINT foundry_load_resends_ended_chk CHECK ((status = 'done') = (ended_at IS NOT NULL))
);

CREATE INDEX foundry_load_resends_owed_idx ON foundry_load_resends (load_id, status);

ALTER TABLE foundry_load_decisions
  ADD COLUMN applied_status VARCHAR(8) NULL,
  ADD COLUMN applied_reason VARCHAR(32) NULL,
  ADD COLUMN applied_at timestamptz NULL;

CREATE INDEX foundry_load_decisions_docs_idx ON foundry_load_decisions (load_id, kind, doc_id);

ALTER TABLE foundry_review_decisions DROP CONSTRAINT IF EXISTS foundry_review_decisions_shape_chk;

ALTER TABLE foundry_review_decisions
  ADD CONSTRAINT foundry_review_decisions_shape_chk CHECK (
 (kind='resolve' AND doc_id IS NOT NULL AND norm_name IS NOT NULL AND prop IS NULL AND value IS NULL AND claim_key IS NULL AND claim_section IS NULL AND claim_start IS NULL AND claim_end IS NULL AND statement_hash IS NULL) OR
 (kind='prop' AND doc_id IS NULL AND norm_name IS NULL AND entity_key IS NOT NULL AND prop IS NOT NULL AND value IS NOT NULL AND claim_key IS NULL AND claim_section IS NULL AND claim_start IS NULL AND claim_end IS NULL AND statement_hash IS NULL) OR
 (kind IN ('release', 'reject') AND type='' AND doc_id IS NOT NULL AND claim_key IS NOT NULL AND claim_section IS NOT NULL AND claim_start IS NOT NULL AND claim_end IS NOT NULL AND statement_hash IS NOT NULL AND claim_start < claim_end AND norm_name IS NULL AND entity_key IS NULL AND prop IS NULL AND value IS NULL)
 );

CREATE TABLE foundry_reminders (
  id CHAR(26) NOT NULL PRIMARY KEY,
  email VARCHAR(254) NOT NULL,
  time_zone VARCHAR(64) NOT NULL,
  consent VARCHAR(32) NOT NULL,
  status VARCHAR(16) NOT NULL DEFAULT 'scheduled',
  sent INT NOT NULL DEFAULT 0,
  next_send_at timestamptz NULL,
  attempts INT NOT NULL DEFAULT 0,
  claim_token CHAR(26) NULL,
  claimed_until timestamptz NULL,
  last_error text NULL,
  requested_at timestamptz NOT NULL DEFAULT CURRENT_TIMESTAMP,
  created_at timestamptz NOT NULL DEFAULT CURRENT_TIMESTAMP,
  last_sent_at timestamptz NULL,
  stopped_at timestamptz NULL,
  stop_reason VARCHAR(16) NULL,
  client_key VARCHAR(64) NULL,
  CONSTRAINT foundry_reminders_status_chk CHECK (status IN ('scheduled', 'done', 'stopped', 'failed')),
  CONSTRAINT foundry_reminders_next_chk CHECK ((status = 'scheduled') = (next_send_at IS NOT NULL)),
  CONSTRAINT foundry_reminders_stopped_chk CHECK ((status = 'stopped') = (stopped_at IS NOT NULL) AND
 (stopped_at IS NULL) = (stop_reason IS NULL) AND (stop_reason IS NULL OR stop_reason IN ('signed_in'))),
  CONSTRAINT foundry_reminders_why_chk CHECK (status <> 'failed' OR last_error IS NOT NULL),
  CONSTRAINT foundry_reminders_sent_chk CHECK (sent >= 0 AND attempts >= 0 AND (sent = 0 OR last_sent_at IS NOT NULL)),
  CONSTRAINT foundry_reminders_claim_chk CHECK ((claim_token IS NULL) = (claimed_until IS NULL) AND
 (status IN ('scheduled', 'stopped') OR claim_token IS NULL))
);

CREATE UNIQUE INDEX foundry_reminders_email_uq ON foundry_reminders (email);

CREATE INDEX foundry_reminders_claim_idx ON foundry_reminders (status, next_send_at);

CREATE INDEX foundry_reminders_requested_idx ON foundry_reminders (requested_at);

CREATE INDEX foundry_reminders_client_idx ON foundry_reminders (client_key, requested_at);

CREATE TABLE foundry_workflows (
  id CHAR(26) NOT NULL PRIMARY KEY,
  workspace_id CHAR(26) NOT NULL,
  ontology_id CHAR(26) NOT NULL,
  name VARCHAR(100) NOT NULL,
  description text NOT NULL,
  client_token VARCHAR(64) NOT NULL,
  created_by_user_id CHAR(26) NOT NULL,
  created_at timestamptz NOT NULL DEFAULT CURRENT_TIMESTAMP,
  CONSTRAINT foundry_workflows_name_chk CHECK (name <> '')
);

CREATE UNIQUE INDEX foundry_workflows_client_token_uq ON foundry_workflows (ontology_id, client_token);

CREATE INDEX foundry_workflows_list_idx ON foundry_workflows (ontology_id, created_at, id);

CREATE TABLE foundry_workflow_runs (
  id CHAR(26) NOT NULL PRIMARY KEY,
  workflow_id CHAR(26) NOT NULL,
  workspace_id CHAR(26) NOT NULL,
  ontology_id CHAR(26) NOT NULL,
  status VARCHAR(16) NOT NULL,
  input text NULL,
  output text NULL,
  client_token VARCHAR(64) NOT NULL,
  started_by_user_id CHAR(26) NULL,
  started_by_service_credential_id CHAR(26) NULL,
  started_at timestamptz NOT NULL DEFAULT CURRENT_TIMESTAMP,
  finished_at timestamptz NULL,
  accesses INT NOT NULL DEFAULT 0,
  reads_count INT NOT NULL DEFAULT 0,
  questions INT NOT NULL DEFAULT 0,
  sends INT NOT NULL DEFAULT 0,
  uploads INT NOT NULL DEFAULT 0,
  pieces INT NOT NULL DEFAULT 0,
  results_omitted INT NOT NULL DEFAULT 0,
  result_bytes BIGINT NOT NULL DEFAULT 0,
  CONSTRAINT foundry_workflow_runs_status_chk CHECK (status IN ('open', 'finished')),
  CONSTRAINT foundry_workflow_runs_finished_chk CHECK (
 (status = 'finished') = (finished_at IS NOT NULL) AND
 (status = 'open' OR (input IS NOT NULL AND output IS NOT NULL)) AND
 (status = 'finished' OR output IS NULL)
 ),
  CONSTRAINT foundry_workflow_runs_started_by_chk CHECK (
 (started_by_user_id IS NULL) <> (started_by_service_credential_id IS NULL)
 ),
  CONSTRAINT foundry_workflow_runs_counts_chk CHECK (
 accesses BETWEEN 0 AND 1000 AND accesses = reads_count + questions + sends + uploads AND
 pieces >= 0 AND results_omitted BETWEEN 0 AND reads_count AND result_bytes BETWEEN 0 AND 4194304
 )
);

CREATE UNIQUE INDEX foundry_workflow_runs_client_token_uq ON foundry_workflow_runs (workflow_id, client_token);

CREATE INDEX foundry_workflow_runs_list_idx ON foundry_workflow_runs (workflow_id, started_at, id);

CREATE INDEX foundry_workflow_runs_ontology_idx ON foundry_workflow_runs (ontology_id);

CREATE TABLE foundry_workflow_run_accesses (
  run_id CHAR(26) NOT NULL,
  seq INT NOT NULL,
  kind VARCHAR(16) NOT NULL,
  at timestamptz NOT NULL DEFAULT CURRENT_TIMESTAMP,
  dedupe_key VARCHAR(200) NULL,
  detail jsonb NOT NULL,
  result text NULL,
  PRIMARY KEY (run_id, seq),
  CONSTRAINT foundry_workflow_run_accesses_kind_chk CHECK (kind IN ('read', 'question', 'send', 'upload')),
  CONSTRAINT foundry_workflow_run_accesses_seq_chk CHECK (seq BETWEEN 1 AND 1000),
  CONSTRAINT foundry_workflow_run_accesses_shape_chk CHECK (
 (kind = 'read') = (dedupe_key IS NULL) AND (kind = 'read' OR result IS NULL)
 )
);

CREATE UNIQUE INDEX foundry_workflow_run_accesses_dedupe_uq ON foundry_workflow_run_accesses (run_id, dedupe_key);

CREATE TABLE foundry_workflow_run_assessments (
  run_id CHAR(26) NOT NULL PRIMARY KEY,
  workspace_id CHAR(26) NOT NULL,
  ontology_id CHAR(26) NOT NULL,
  workflow_id CHAR(26) NOT NULL,
  status VARCHAR(16) NOT NULL,
  attempts INT NOT NULL DEFAULT 0,
  lease_owner VARCHAR(255) NULL,
  lease_until timestamptz NULL,
  next_attempt_at timestamptz NOT NULL DEFAULT CURRENT_TIMESTAMP,
  verdict VARCHAR(16) NULL,
  assessment jsonb NULL,
  left_out jsonb NULL,
  failure VARCHAR(32) NULL,
  error text NULL,
  usd_micros BIGINT NOT NULL DEFAULT 0,
  queued_at timestamptz NOT NULL DEFAULT CURRENT_TIMESTAMP,
  finished_at timestamptz NULL,
  CONSTRAINT foundry_workflow_run_assessments_status_chk CHECK (status IN ('queued', 'running', 'done', 'failed', 'skipped')),
  CONSTRAINT foundry_workflow_run_assessments_shape_chk CHECK (
 (status = 'running') = (lease_owner IS NOT NULL AND lease_until IS NOT NULL) AND
 (status = 'done') = (assessment IS NOT NULL AND verdict IS NOT NULL) AND
 (status IN ('done', 'failed', 'skipped')) = (finished_at IS NOT NULL) AND
 (status NOT IN ('failed', 'skipped') OR error IS NOT NULL) AND
 (verdict IS NULL OR verdict IN ('essential', 'helpful', 'marginal', 'unused', 'misleading'))
 ),
  CONSTRAINT foundry_workflow_run_assessments_spend_chk CHECK (usd_micros >= 0 AND attempts >= 0)
);

CREATE INDEX foundry_workflow_run_assessments_due_idx ON foundry_workflow_run_assessments (status, next_attempt_at);

CREATE INDEX foundry_workflow_run_assessments_workflow_idx ON foundry_workflow_run_assessments (workflow_id, verdict);

CREATE TABLE foundry_workflow_assessment_spend (
  workspace_id CHAR(26) NOT NULL,
  month DATE NOT NULL,
  usd_micros BIGINT NOT NULL DEFAULT 0,
  PRIMARY KEY (workspace_id, month),
  CONSTRAINT foundry_workflow_assessment_spend_chk CHECK (usd_micros >= 0 AND EXTRACT(DAY FROM month) = 1)
);

CREATE TABLE foundry_access_workflows_off (
  workspace_id CHAR(26) NOT NULL,
  principal_kind VARCHAR(24) NOT NULL,
  principal_id CHAR(26) NOT NULL,
  created_by_user_id CHAR(26) NULL,
  created_at timestamptz NOT NULL DEFAULT CURRENT_TIMESTAMP,
  PRIMARY KEY (workspace_id, principal_kind, principal_id),
  CONSTRAINT foundry_access_workflows_off_principal_chk CHECK (principal_kind IN ('user', 'service_credential', 'team') AND principal_id <> '')
);

CREATE INDEX foundry_workflow_runs_started_idx ON foundry_workflow_runs (ontology_id, started_at);

ALTER TABLE foundry_review_decisions
  ADD COLUMN drawn VARCHAR(8) NULL,
  ADD CONSTRAINT foundry_review_decisions_drawn_chk CHECK (drawn IS NULL OR drawn IN ('ranked', 'random'));

CREATE TABLE foundry_review_labels (
  id CHAR(26) NOT NULL PRIMARY KEY,
  ontology_id CHAR(26) NOT NULL,
  load_id CHAR(26) NOT NULL,
  drawn VARCHAR(8) NOT NULL,
  doc_id CHAR(26) NOT NULL,
  claim_section integer NOT NULL,
  claim_start integer NOT NULL,
  claim_end integer NOT NULL,
  claim_key CHAR(64) NULL,
  statement_hash CHAR(64) NULL,
  fact_key VARCHAR(128) NULL,
  link VARCHAR(255) NULL,
  confidence double precision NULL,
  verdict VARCHAR(8) NOT NULL,
  decision_id CHAR(26) NULL,
  against VARCHAR(8) NULL,
  decided_by_user_id CHAR(26) NOT NULL,
  decided_at timestamptz NOT NULL DEFAULT CURRENT_TIMESTAMP,
  identity_key bytea GENERATED ALWAYS AS (decode(md5(coalesce((doc_id)::text, '') || E'\x1f' || coalesce((claim_section)::text, '') || E'\x1f' || coalesce((claim_start)::text, '') || E'\x1f' || coalesce((claim_end)::text, '') || E'\x1f' || coalesce((claim_key)::text, '') || E'\x1f' || coalesce((fact_key)::text, '')), 'hex')) STORED,
  CONSTRAINT foundry_review_labels_shape_chk CHECK (
 drawn IN ('random', 'recheck') AND
 verdict IN ('right', 'wrong') AND
 claim_start < claim_end AND
 ((claim_key IS NOT NULL AND statement_hash IS NOT NULL AND fact_key IS NULL) OR
 (claim_key IS NULL AND statement_hash IS NULL AND fact_key IS NOT NULL)) AND
 (drawn = 'recheck') = (against IS NOT NULL) AND
 (against IS NULL OR against IN ('right', 'wrong')) AND
 (confidence IS NULL OR (confidence >= 0 AND confidence <= 1))
 )
);

CREATE UNIQUE INDEX foundry_review_labels_identity_uq ON foundry_review_labels (ontology_id, identity_key, decided_by_user_id);

CREATE INDEX foundry_review_labels_ontology_idx ON foundry_review_labels (ontology_id, id);

ALTER TABLE foundry_load_decisions ALTER COLUMN applied_status TYPE VARCHAR(16);

ALTER TABLE foundry_load_decisions ALTER COLUMN applied_status DROP NOT NULL;

ALTER TABLE foundry_load_decisions
  ADD COLUMN was_written boolean NULL;

CREATE INDEX foundry_load_jobs_writing_idx ON foundry_load_jobs (load_id, status, lease_until);

ALTER TABLE foundry_load_jobs
  ADD COLUMN indexes_pending_since timestamptz NULL;

ALTER TABLE foundry_load_extractions
  ADD COLUMN resolved_carried INT NOT NULL DEFAULT 0,
  ADD COLUMN names jsonb NULL;

ALTER TABLE foundry_review_decisions
  ADD COLUMN name_key BIGINT NULL;

ALTER TABLE foundry_load_decisions
  ADD COLUMN name_key BIGINT NULL;

CREATE INDEX foundry_load_decisions_names_idx ON foundry_load_decisions (load_id, kind, name_key);

ALTER TABLE foundry_ontology_generations
  ADD COLUMN turn_state bytea NULL,
  ADD COLUMN draft_rev bigint NULL,
  ADD COLUMN questions jsonb NULL,
  ADD COLUMN asked_at timestamptz NULL,
  ADD COLUMN answers jsonb NULL,
  ADD COLUMN rounds integer NOT NULL DEFAULT 0;

ALTER TABLE foundry_ontology_generations DROP CONSTRAINT IF EXISTS foundry_ontology_generations_status_chk;

ALTER TABLE foundry_ontology_generations
  ADD CONSTRAINT foundry_ontology_generations_status_chk
 CHECK (status IN ('queued', 'running', 'needs_input', 'succeeded', 'failed', 'cancelled')),
  ADD CONSTRAINT foundry_ontology_generations_asked_chk CHECK (
 (draft_rev IS NULL) = (questions IS NULL) AND (questions IS NULL) = (asked_at IS NULL)
 AND (turn_state IS NULL OR questions IS NOT NULL)
 AND (answers IS NULL OR questions IS NOT NULL)
 AND (status <> 'needs_input' OR (turn_state IS NOT NULL AND answers IS NULL))
 AND (status NOT IN ('queued', 'running') OR answers IS NULL OR turn_state IS NOT NULL)
 AND (rounds > 0) = (questions IS NOT NULL)
 );

ALTER TABLE foundry_notifications DROP CONSTRAINT IF EXISTS foundry_notifications_kind_chk;

ALTER TABLE foundry_notifications DROP CONSTRAINT IF EXISTS foundry_notifications_ontology_chk;

ALTER TABLE foundry_notifications
  ADD CONSTRAINT foundry_notifications_kind_chk CHECK (kind IN ('ontology_ready', 'ontology_questions', 'sample_follow_up')),
  ADD CONSTRAINT foundry_notifications_ontology_chk CHECK ((kind IN ('ontology_ready', 'ontology_questions')) = (ontology_id IS NOT NULL));

CREATE TABLE foundry_agent_threads (
  id CHAR(26) NOT NULL PRIMARY KEY,
  workspace_id CHAR(26) NOT NULL,
  user_id VARCHAR(64) NOT NULL,
  kind VARCHAR(16) NOT NULL DEFAULT 'chat',
  title VARCHAR(200) NOT NULL,
  runtime VARCHAR(16) NOT NULL DEFAULT 'api',
  runtime_session_id VARCHAR(128) NULL,
  created_at timestamptz NOT NULL DEFAULT CURRENT_TIMESTAMP,
  updated_at timestamptz NOT NULL DEFAULT CURRENT_TIMESTAMP,
  deleted_at timestamptz NULL,
  CONSTRAINT foundry_agent_threads_runtime_chk CHECK (runtime IN ('api', 'claude_code', 'codex')),
  CONSTRAINT foundry_agent_threads_kind_chk CHECK (kind IN ('chat', 'automation'))
);

CREATE INDEX foundry_agent_threads_list_idx ON foundry_agent_threads (workspace_id, user_id, kind, updated_at, id);

CREATE TABLE foundry_agent_turns (
  id CHAR(26) NOT NULL PRIMARY KEY,
  workspace_id CHAR(26) NOT NULL,
  thread_id CHAR(26) NOT NULL,
  user_id VARCHAR(64) NOT NULL,
  runtime VARCHAR(16) NOT NULL,
  kind VARCHAR(16) NOT NULL,
  input text NOT NULL,
  asked jsonb NULL,
  answers jsonb NULL,
  automation_run_id CHAR(26) NULL,
  automation_node_id VARCHAR(32) NULL,
  page_context jsonb NULL,
  status VARCHAR(16) NOT NULL,
  error text NULL,
  client_token VARCHAR(64) NULL,
  lease_owner VARCHAR(64) NULL,
  lease_until timestamptz NULL,
  attempts INT NOT NULL DEFAULT 0,
  next_attempt_at timestamptz NOT NULL DEFAULT CURRENT_TIMESTAMP,
  max_usd_micros BIGINT NOT NULL,
  reserved_micros BIGINT NOT NULL DEFAULT 0,
  usd_micros BIGINT NOT NULL DEFAULT 0,
  lost_micros BIGINT NOT NULL DEFAULT 0,
  input_tokens BIGINT NOT NULL DEFAULT 0,
  output_tokens BIGINT NOT NULL DEFAULT 0,
  steps INT NOT NULL DEFAULT 0,
  last_seq INT NOT NULL DEFAULT 0,
  charged_at timestamptz NULL,
  created_at timestamptz NOT NULL DEFAULT CURRENT_TIMESTAMP,
  started_at timestamptz NULL,
  finished_at timestamptz NULL,
  live_thread CHAR(26) GENERATED ALWAYS AS ((CASE WHEN status IN ('queued', 'running') THEN thread_id ELSE NULL END)) STORED,
  answered_turn CHAR(26) GENERATED ALWAYS AS ((CASE WHEN kind = 'answers' THEN input ELSE NULL END)) STORED,
  CONSTRAINT foundry_agent_turns_runtime_chk CHECK (runtime IN ('api', 'claude_code', 'codex')),
  CONSTRAINT foundry_agent_turns_kind_chk CHECK (kind IN ('message', 'action_result', 'answers', 'automation') AND
 (kind = 'automation') = (automation_run_id IS NOT NULL) AND (automation_run_id IS NULL) = (automation_node_id IS NULL)),
  CONSTRAINT foundry_agent_turns_asked_chk CHECK ((kind = 'answers') = (answers IS NOT NULL) AND (asked IS NULL OR kind <> 'automation')),
  CONSTRAINT foundry_agent_turns_status_chk CHECK (status IN ('queued', 'running', 'done', 'failed', 'cancelled')),
  CONSTRAINT foundry_agent_turns_finished_chk CHECK ((status IN ('queued', 'running')) = (finished_at IS NULL)),
  CONSTRAINT foundry_agent_turns_reserved_chk CHECK (reserved_micros >= 0 AND (status = 'running' OR reserved_micros = 0)),
  CONSTRAINT foundry_agent_turns_spend_chk CHECK (max_usd_micros >= 0 AND (runtime = 'api') = (max_usd_micros > 0) AND usd_micros >= lost_micros AND lost_micros >= 0),
  CONSTRAINT foundry_agent_turns_charged_chk CHECK (charged_at IS NOT NULL OR (status <> 'running' AND usd_micros = 0))
);

CREATE UNIQUE INDEX foundry_agent_turns_live_uq ON foundry_agent_turns (live_thread);

CREATE UNIQUE INDEX foundry_agent_turns_answered_uq ON foundry_agent_turns (answered_turn);

CREATE UNIQUE INDEX foundry_agent_turns_client_token_uq ON foundry_agent_turns (workspace_id, user_id, client_token);

CREATE INDEX foundry_agent_turns_claim_idx ON foundry_agent_turns (runtime, status, next_attempt_at);

CREATE INDEX foundry_agent_turns_thread_idx ON foundry_agent_turns (thread_id, created_at, id);

CREATE INDEX foundry_agent_turns_hour_idx ON foundry_agent_turns (workspace_id, user_id, created_at);

CREATE INDEX foundry_agent_turns_spend_idx ON foundry_agent_turns (workspace_id, charged_at);

CREATE INDEX foundry_agent_turns_running_idx ON foundry_agent_turns (workspace_id, status);

CREATE TABLE foundry_agent_events (
  turn_id CHAR(26) NOT NULL,
  seq INT NOT NULL,
  event jsonb NOT NULL,
  created_at timestamptz NOT NULL DEFAULT CURRENT_TIMESTAMP,
  PRIMARY KEY (turn_id, seq)
);

CREATE TABLE foundry_agent_messages (
  thread_id CHAR(26) NOT NULL,
  seq INT NOT NULL,
  turn_id CHAR(26) NOT NULL,
  role VARCHAR(16) NOT NULL,
  content jsonb NOT NULL,
  est_tokens INT NOT NULL,
  created_at timestamptz NOT NULL DEFAULT CURRENT_TIMESTAMP,
  PRIMARY KEY (thread_id, seq),
  CONSTRAINT foundry_agent_messages_role_chk CHECK (role IN ('user', 'assistant'))
);

CREATE INDEX foundry_agent_messages_turn_idx ON foundry_agent_messages (turn_id);

CREATE TABLE foundry_agent_actions (
  id CHAR(26) NOT NULL PRIMARY KEY,
  turn_id CHAR(26) NOT NULL,
  thread_id CHAR(26) NOT NULL,
  workspace_id CHAR(26) NOT NULL,
  user_id VARCHAR(64) NOT NULL,
  operation VARCHAR(64) NOT NULL,
  target VARCHAR(255) NOT NULL,
  payload jsonb NOT NULL,
  payload_hash CHAR(64) NOT NULL,
  display jsonb NOT NULL,
  target_named_by_user boolean NOT NULL,
  confirmation_id VARCHAR(64) NOT NULL,
  confirmation_token_sealed bytea NOT NULL,
  confirmation_key_id VARCHAR(64) NOT NULL,
  status VARCHAR(16) NOT NULL,
  result jsonb NULL,
  error text NULL,
  expires_at timestamptz NOT NULL,
  decided_by VARCHAR(64) NULL,
  decided_at timestamptz NULL,
  created_at timestamptz NOT NULL DEFAULT CURRENT_TIMESTAMP,
  CONSTRAINT foundry_agent_actions_status_chk CHECK (status IN ('prepared', 'executing', 'succeeded', 'failed', 'unknown', 'expired', 'dismissed')),
  CONSTRAINT foundry_agent_actions_decided_chk CHECK ((status = 'prepared') = (decided_at IS NULL))
);

CREATE UNIQUE INDEX foundry_agent_actions_payload_uq ON foundry_agent_actions (turn_id, payload_hash);

CREATE INDEX foundry_agent_actions_thread_idx ON foundry_agent_actions (thread_id, created_at, id);

CREATE TABLE foundry_dashboards (
  id CHAR(26) NOT NULL PRIMARY KEY,
  workspace_id CHAR(26) NOT NULL,
  name VARCHAR(120) NOT NULL,
  description text NOT NULL,
  spec jsonb NOT NULL,
  revision BIGINT NOT NULL DEFAULT 1,
  created_by_user_id VARCHAR(64) NOT NULL,
  updated_by_user_id VARCHAR(64) NOT NULL,
  client_token VARCHAR(64) NULL,
  pinned_at timestamptz NULL,
  pinned_by_user_id VARCHAR(64) NULL,
  created_at timestamptz NOT NULL DEFAULT CURRENT_TIMESTAMP,
  updated_at timestamptz NOT NULL DEFAULT CURRENT_TIMESTAMP,
  CONSTRAINT foundry_dashboards_revision_chk CHECK (revision > 0),
  CONSTRAINT foundry_dashboards_pinned_chk CHECK ((pinned_at IS NULL) = (pinned_by_user_id IS NULL))
);

CREATE UNIQUE INDEX foundry_dashboards_client_token_uq ON foundry_dashboards (workspace_id, created_by_user_id, client_token);

CREATE INDEX foundry_dashboards_list_idx ON foundry_dashboards (workspace_id, updated_at, id);

CREATE TABLE foundry_dashboard_shares (
  dashboard_id CHAR(26) NOT NULL PRIMARY KEY,
  workspace_id CHAR(26) NOT NULL,
  token_sha256 CHAR(64) NOT NULL,
  token_sealed bytea NOT NULL,
  token_key_id VARCHAR(64) NOT NULL,
  snapshot jsonb NOT NULL,
  spec_revision BIGINT NOT NULL,
  ontology_ids jsonb NOT NULL,
  published_by_user_id VARCHAR(64) NOT NULL,
  published_at timestamptz NOT NULL,
  first_published_at timestamptz NOT NULL
);

CREATE UNIQUE INDEX foundry_dashboard_shares_token_uq ON foundry_dashboard_shares (token_sha256);

CREATE INDEX foundry_dashboard_shares_workspace_idx ON foundry_dashboard_shares (workspace_id);

CREATE TABLE foundry_automations (
  id CHAR(26) NOT NULL PRIMARY KEY,
  workspace_id CHAR(26) NOT NULL,
  owner_user_id VARCHAR(64) NOT NULL,
  name VARCHAR(120) NOT NULL,
  description text NOT NULL,
  spec jsonb NOT NULL,
  revision BIGINT NOT NULL DEFAULT 1,
  spec_revision BIGINT NOT NULL DEFAULT 1,
  approved_spec_revision BIGINT NULL,
  approved_at timestamptz NULL,
  trigger_kind VARCHAR(32) NOT NULL,
  trigger_target VARCHAR(128) NULL,
  status VARCHAR(16) NOT NULL,
  paused_reason VARCHAR(32) NULL,
  paused_by_user_id VARCHAR(64) NULL,
  paused_at timestamptz NULL,
  failures INT NOT NULL DEFAULT 0,
  backoff_until timestamptz NULL,
  next_fire_at timestamptz NULL,
  cursor_at timestamptz NULL,
  cursor_id VARCHAR(26) NOT NULL DEFAULT '',
  checked_at timestamptz NULL,
  notice_id CHAR(26) NULL,
  client_token VARCHAR(64) NULL,
  created_at timestamptz NOT NULL DEFAULT CURRENT_TIMESTAMP,
  updated_at timestamptz NOT NULL DEFAULT CURRENT_TIMESTAMP,
  CONSTRAINT foundry_automations_revision_chk CHECK (revision > 0 AND spec_revision > 0 AND spec_revision <= revision AND failures >= 0),
  CONSTRAINT foundry_automations_status_chk CHECK (status IN ('needs_approval', 'active', 'paused')),
  CONSTRAINT foundry_automations_trigger_chk CHECK (
 trigger_kind IN ('schedule', 'sync_finished', 'load_ready', 'document_arrived', 'generation_finished', 'manual') AND
 (trigger_target IS NULL) = (trigger_kind IN ('schedule', 'manual'))
 ),
  CONSTRAINT foundry_automations_approved_chk CHECK (
 (status IN ('active', 'paused')) = (approved_spec_revision IS NOT NULL AND approved_spec_revision = spec_revision) AND
 (approved_spec_revision IS NULL) = (approved_at IS NULL)
 ),
  CONSTRAINT foundry_automations_paused_chk CHECK (
 (status = 'paused') = (paused_reason IS NOT NULL) AND (paused_reason IS NULL) = (paused_at IS NULL) AND
 (paused_reason IS NULL OR paused_reason IN ('person', 'failures', 'owner_lost_access')) AND
 (paused_reason = 'person') = (paused_by_user_id IS NOT NULL)
 ),
  CONSTRAINT foundry_automations_fire_chk CHECK ((next_fire_at IS NOT NULL) = (status = 'active' AND trigger_kind = 'schedule')),
  CONSTRAINT foundry_automations_cursor_chk CHECK (
 (cursor_at IS NOT NULL) = (status = 'active' AND trigger_kind IN ('sync_finished', 'load_ready', 'document_arrived', 'generation_finished'))
 )
);

CREATE UNIQUE INDEX foundry_automations_client_token_uq ON foundry_automations (workspace_id, owner_user_id, client_token);

CREATE INDEX foundry_automations_list_idx ON foundry_automations (workspace_id, updated_at, id);

CREATE INDEX foundry_automations_fire_idx ON foundry_automations (status, next_fire_at);

CREATE INDEX foundry_automations_watch_idx ON foundry_automations (status, trigger_kind, checked_at);

CREATE TABLE foundry_automation_runs (
  id CHAR(26) NOT NULL PRIMARY KEY,
  automation_id CHAR(26) NOT NULL,
  workspace_id CHAR(26) NOT NULL,
  owner_user_id VARCHAR(64) NOT NULL,
  spec jsonb NULL,
  spec_revision BIGINT NOT NULL,
  trigger_key VARCHAR(96) NOT NULL,
  trigger_event jsonb NOT NULL,
  status VARCHAR(16) NOT NULL,
  error text NULL,
  thread_id CHAR(26) NULL,
  lease_owner VARCHAR(64) NULL,
  lease_until timestamptz NULL,
  attempts INT NOT NULL DEFAULT 0,
  next_attempt_at timestamptz NOT NULL DEFAULT CURRENT_TIMESTAMP,
  usd_micros BIGINT NOT NULL DEFAULT 0,
  created_at timestamptz NOT NULL DEFAULT CURRENT_TIMESTAMP,
  started_at timestamptz NULL,
  finished_at timestamptz NULL,
  live_automation CHAR(26) GENERATED ALWAYS AS ((CASE WHEN status IN ('queued', 'running') THEN automation_id ELSE NULL END)) STORED,
  CONSTRAINT foundry_automation_runs_status_chk CHECK (status IN ('queued', 'running', 'succeeded', 'failed', 'cancelled', 'skipped')),
  CONSTRAINT foundry_automation_runs_finished_chk CHECK ((status IN ('queued', 'running')) = (finished_at IS NULL)),
  CONSTRAINT foundry_automation_runs_why_chk CHECK (status NOT IN ('failed', 'skipped', 'cancelled') OR error IS NOT NULL),
  CONSTRAINT foundry_automation_runs_spec_chk CHECK ((status = 'skipped') = (spec IS NULL)),
  CONSTRAINT foundry_automation_runs_lease_chk CHECK ((lease_owner IS NULL) = (lease_until IS NULL) AND (status = 'running' OR lease_owner IS NULL)),
  CONSTRAINT foundry_automation_runs_spend_chk CHECK (usd_micros >= 0 AND attempts >= 0)
);

CREATE UNIQUE INDEX foundry_automation_runs_live_uq ON foundry_automation_runs (live_automation);

CREATE UNIQUE INDEX foundry_automation_runs_trigger_uq ON foundry_automation_runs (automation_id, trigger_key);

CREATE INDEX foundry_automation_runs_claim_idx ON foundry_automation_runs (status, next_attempt_at);

CREATE INDEX foundry_automation_runs_history_idx ON foundry_automation_runs (automation_id, created_at, id);

CREATE INDEX foundry_automation_runs_outcome_idx ON foundry_automation_runs (automation_id, status, created_at);

CREATE INDEX foundry_automation_runs_day_idx ON foundry_automation_runs (workspace_id, created_at);

CREATE INDEX foundry_automation_runs_ended_idx ON foundry_automation_runs (finished_at);

CREATE TABLE foundry_automation_run_nodes (
  run_id CHAR(26) NOT NULL,
  node_id VARCHAR(32) NOT NULL,
  status VARCHAR(16) NOT NULL,
  output jsonb NULL,
  error text NULL,
  turn_id CHAR(26) NULL,
  notification_id CHAR(26) NULL,
  usd_micros BIGINT NOT NULL DEFAULT 0,
  started_at timestamptz NOT NULL DEFAULT CURRENT_TIMESTAMP,
  finished_at timestamptz NULL,
  PRIMARY KEY (run_id, node_id),
  CONSTRAINT foundry_automation_run_nodes_status_chk CHECK (status IN ('running', 'executing', 'succeeded', 'failed', 'skipped', 'blocked')),
  CONSTRAINT foundry_automation_run_nodes_finished_chk CHECK ((status IN ('running', 'executing')) = (finished_at IS NULL)),
  CONSTRAINT foundry_automation_run_nodes_why_chk CHECK (status <> 'failed' OR error IS NOT NULL),
  CONSTRAINT foundry_automation_run_nodes_spend_chk CHECK (usd_micros >= 0)
);

CREATE UNIQUE INDEX foundry_automation_run_nodes_notification_uq ON foundry_automation_run_nodes (notification_id);

ALTER TABLE foundry_notifications DROP CONSTRAINT IF EXISTS foundry_notifications_kind_chk;

ALTER TABLE foundry_notifications
  ADD CONSTRAINT foundry_notifications_kind_chk CHECK (
 kind IN ('ontology_ready', 'sample_follow_up', 'ontology_questions', 'automation_run', 'automation_paused')
 );

ALTER TABLE foundry_ontology_generations DROP CONSTRAINT IF EXISTS foundry_ontology_generations_status_chk;

ALTER TABLE foundry_ontology_generations
  ADD CONSTRAINT foundry_ontology_generations_status_chk
 CHECK (status IN ('queued', 'running', 'needs_input', 'succeeded', 'failed', 'cancelled'));

ALTER TABLE foundry_workflows
  ADD COLUMN automation_id CHAR(26) NULL;

CREATE UNIQUE INDEX foundry_workflows_automation_uq ON foundry_workflows (ontology_id, automation_id);

CREATE INDEX foundry_workflows_automation_idx ON foundry_workflows (automation_id);

ALTER TABLE foundry_workflow_runs
  ADD COLUMN automation_run_id CHAR(26) NULL,
  ADD COLUMN automation_key CHAR(32) NULL,
  ADD CONSTRAINT foundry_workflow_runs_automation_chk CHECK (automation_run_id IS NULL OR started_by_user_id IS NOT NULL),
  ADD CONSTRAINT foundry_workflow_runs_automation_key_chk CHECK ((automation_run_id IS NULL) = (automation_key IS NULL));

CREATE INDEX foundry_workflow_runs_automation_run_idx ON foundry_workflow_runs (automation_run_id);

CREATE TABLE foundry_automation_untracked (
  automation_id CHAR(26) NOT NULL,
  ontology_id CHAR(26) NOT NULL,
  workspace_id CHAR(26) NOT NULL,
  reason VARCHAR(32) NOT NULL,
  at timestamptz NOT NULL DEFAULT CURRENT_TIMESTAMP,
  PRIMARY KEY (automation_id, ontology_id),
  CONSTRAINT foundry_automation_untracked_reason_chk CHECK (reason IN ('workflows_full'))
);

CREATE TABLE foundry_automation_suggestions (
  ontology_id CHAR(26) NOT NULL,
  version_id CHAR(26) NOT NULL,
  workspace_id CHAR(26) NOT NULL,
  status VARCHAR(16) NOT NULL,
  questions jsonb NOT NULL,
  suggestions jsonb NULL,
  failure VARCHAR(255) NULL,
  attempts INT NOT NULL DEFAULT 0,
  lease_owner VARCHAR(64) NULL,
  lease_until timestamptz NULL,
  requested_at timestamptz NOT NULL DEFAULT CURRENT_TIMESTAMP,
  updated_at timestamptz NOT NULL DEFAULT CURRENT_TIMESTAMP,
  PRIMARY KEY (ontology_id, version_id),
  CONSTRAINT foundry_automation_suggestions_status_chk CHECK (status IN ('queued', 'running', 'ready', 'failed')),
  CONSTRAINT foundry_automation_suggestions_ready_chk CHECK ((status = 'ready') = (suggestions IS NOT NULL))
);

CREATE INDEX foundry_automation_suggestions_workspace_idx ON foundry_automation_suggestions (workspace_id);

CREATE INDEX foundry_automation_suggestions_queue_idx ON foundry_automation_suggestions (status, lease_until);

CREATE TABLE foundry_automation_suggestion_ledger (
  id CHAR(26) NOT NULL,
  workspace_id CHAR(26) NOT NULL,
  kind VARCHAR(16) NOT NULL,
  usd_micros BIGINT NOT NULL DEFAULT 0,
  at timestamptz NOT NULL DEFAULT CURRENT_TIMESTAMP,
  PRIMARY KEY (id),
  CONSTRAINT foundry_automation_suggestion_ledger_kind_chk CHECK (kind IN ('queued', 'charged')),
  CONSTRAINT foundry_automation_suggestion_ledger_spend_chk CHECK (usd_micros >= 0)
);

CREATE INDEX foundry_automation_suggestion_ledger_idx ON foundry_automation_suggestion_ledger (workspace_id, kind, at);

ALTER TABLE connector_syncs
  ADD COLUMN started_by_automation_run_id CHAR(26) NULL,
  ADD COLUMN automation_chain_depth INT NULL;

ALTER TABLE foundry_loads
  ADD COLUMN started_by_automation_run_id CHAR(26) NULL,
  ADD COLUMN automation_chain_depth INT NULL;

ALTER TABLE foundry_ontologies
  ADD COLUMN refresh_cause_run_id CHAR(26) NULL,
  ADD COLUMN refresh_cause_depth INT NULL;

ALTER TABLE foundry_automation_run_nodes
  ADD COLUMN job_id CHAR(26) NULL;

ALTER TABLE foundry_agent_threads
  ADD COLUMN granted_targets jsonb NULL;

ALTER TABLE foundry_documents
  ADD COLUMN started_by_automation_run_id CHAR(26) NULL,
  ADD COLUMN automation_chain_depth INT NULL;

ALTER TABLE foundry_dashboard_shares
  ADD COLUMN expires_at timestamptz NULL;

CREATE TABLE foundry_dashboard_settings (
  workspace_id CHAR(26) NOT NULL PRIMARY KEY,
  public_links boolean NOT NULL,
  updated_by_user_id VARCHAR(64) NOT NULL,
  updated_at timestamptz NOT NULL DEFAULT CURRENT_TIMESTAMP
);

ALTER TABLE foundry_load_extractions
  ADD COLUMN model_failure VARCHAR(24) NULL,
  ADD CONSTRAINT foundry_load_extractions_model_failure_chk CHECK (model_failure IS NULL OR error_code = 'model');

CREATE INDEX foundry_load_extractions_failed_idx ON foundry_load_extractions (status, error_code, load_id);

ALTER TABLE foundry_questions
  ADD COLUMN as_of DATE NULL;

CREATE TABLE foundry_slack_installs (
  id CHAR(26) NOT NULL PRIMARY KEY,
  workspace_id CHAR(26) NOT NULL,
  team_id VARCHAR(32) NOT NULL,
  enterprise_id VARCHAR(32) NOT NULL DEFAULT '',
  team_name VARCHAR(255) NOT NULL,
  app_id VARCHAR(32) NOT NULL,
  bot_user_id VARCHAR(32) NOT NULL,
  scopes VARCHAR(1024) NOT NULL,
  installed_by_user_id VARCHAR(64) NOT NULL,
  installed_by_slack_user_id VARCHAR(32) NOT NULL,
  created_at timestamptz NOT NULL DEFAULT CURRENT_TIMESTAMP,
  updated_at timestamptz NOT NULL DEFAULT CURRENT_TIMESTAMP,
  revoked_at timestamptz NULL,
  uninstalled_at timestamptz NULL,
  live_team VARCHAR(32) GENERATED ALWAYS AS ((CASE WHEN revoked_at IS NULL THEN team_id ELSE NULL END)) STORED,
  live_workspace CHAR(26) GENERATED ALWAYS AS ((CASE WHEN revoked_at IS NULL THEN workspace_id ELSE NULL END)) STORED
);

CREATE UNIQUE INDEX foundry_slack_installs_team_uq ON foundry_slack_installs (live_team);

CREATE UNIQUE INDEX foundry_slack_installs_workspace_uq ON foundry_slack_installs (live_workspace);

CREATE INDEX foundry_slack_installs_sweep_idx ON foundry_slack_installs (revoked_at, uninstalled_at);

CREATE INDEX foundry_slack_installs_team_idx ON foundry_slack_installs (team_id, uninstalled_at);

CREATE INDEX foundry_slack_installs_workspace_idx ON foundry_slack_installs (workspace_id);

CREATE INDEX foundry_slack_installs_enterprise_idx ON foundry_slack_installs (enterprise_id, revoked_at);

CREATE TABLE foundry_slack_install_tokens (
  install_id CHAR(26) NOT NULL PRIMARY KEY,
  token_sealed bytea NOT NULL,
  key_id VARCHAR(64) NOT NULL
);

CREATE TABLE foundry_slack_install_states (
  state_hash CHAR(64) NOT NULL PRIMARY KEY,
  workspace_id CHAR(26) NOT NULL,
  user_id VARCHAR(64) NOT NULL,
  expires_at timestamptz NOT NULL,
  used_at timestamptz NULL
);

CREATE INDEX foundry_slack_install_states_expiry_idx ON foundry_slack_install_states (expires_at);

CREATE INDEX foundry_slack_install_states_workspace_idx ON foundry_slack_install_states (workspace_id);

CREATE TABLE foundry_slack_links (
  install_id CHAR(26) NOT NULL,
  slack_user_id VARCHAR(32) NOT NULL,
  user_id VARCHAR(64) NOT NULL,
  created_at timestamptz NOT NULL DEFAULT CURRENT_TIMESTAMP,
  PRIMARY KEY (install_id, slack_user_id)
);

CREATE INDEX foundry_slack_links_user_idx ON foundry_slack_links (install_id, user_id);

CREATE TABLE foundry_slack_link_tokens (
  token_hash CHAR(64) NOT NULL PRIMARY KEY,
  install_id CHAR(26) NOT NULL,
  slack_user_id VARCHAR(32) NOT NULL,
  expires_at timestamptz NOT NULL,
  used_at timestamptz NULL
);

CREATE INDEX foundry_slack_link_tokens_expiry_idx ON foundry_slack_link_tokens (expires_at);

CREATE INDEX foundry_slack_link_tokens_user_idx ON foundry_slack_link_tokens (install_id, slack_user_id);

CREATE TABLE foundry_slack_threads (
  id CHAR(26) NOT NULL PRIMARY KEY,
  install_id CHAR(26) NOT NULL,
  channel_id VARCHAR(32) NOT NULL,
  thread_ts VARCHAR(32) NOT NULL,
  slack_user_id VARCHAR(32) NOT NULL DEFAULT '',
  agent_thread_id CHAR(26) NOT NULL,
  created_at timestamptz NOT NULL DEFAULT CURRENT_TIMESTAMP,
  last_at timestamptz NOT NULL DEFAULT CURRENT_TIMESTAMP
);

CREATE UNIQUE INDEX foundry_slack_threads_uq ON foundry_slack_threads (install_id, channel_id, thread_ts, slack_user_id);

CREATE INDEX foundry_slack_threads_agent_idx ON foundry_slack_threads (agent_thread_id);

CREATE INDEX foundry_slack_threads_last_idx ON foundry_slack_threads (last_at);

CREATE TABLE foundry_slack_intake (
  id CHAR(26) NOT NULL PRIMARY KEY,
  install_id CHAR(26) NOT NULL,
  dedupe_key CHAR(66) NOT NULL,
  kind VARCHAR(16) NOT NULL,
  conversation CHAR(64) NOT NULL DEFAULT '',
  slack_user_id VARCHAR(32) NOT NULL DEFAULT '',
  payload jsonb NULL,
  status VARCHAR(16) NOT NULL DEFAULT 'queued',
  attempts INT NOT NULL DEFAULT 0,
  failures INT NOT NULL DEFAULT 0,
  next_attempt_at timestamptz NOT NULL DEFAULT CURRENT_TIMESTAMP,
  lease_owner CHAR(32) NULL,
  lease_until timestamptz NULL,
  waits_on_turn CHAR(26) NULL,
  error text NULL,
  created_at timestamptz NOT NULL DEFAULT CURRENT_TIMESTAMP,
  finished_at timestamptz NULL
);

CREATE UNIQUE INDEX foundry_slack_intake_dedupe_uq ON foundry_slack_intake (dedupe_key);

CREATE INDEX foundry_slack_intake_claim_idx ON foundry_slack_intake (status, next_attempt_at);

CREATE INDEX foundry_slack_intake_conv_idx ON foundry_slack_intake (conversation, status, id);

CREATE INDEX foundry_slack_intake_user_idx ON foundry_slack_intake (install_id, slack_user_id, created_at);

CREATE INDEX foundry_slack_intake_wait_idx ON foundry_slack_intake (waits_on_turn);

CREATE INDEX foundry_slack_intake_created_idx ON foundry_slack_intake (created_at);

CREATE TABLE foundry_slack_replies (
  turn_id CHAR(26) NOT NULL PRIMARY KEY,
  install_id CHAR(26) NOT NULL,
  channel_id VARCHAR(32) NOT NULL,
  thread_ts VARCHAR(32) NOT NULL,
  slack_user_id VARCHAR(32) NOT NULL,
  message_ts VARCHAR(32) NULL,
  after_seq INT NOT NULL DEFAULT 0,
  posted jsonb NULL,
  status VARCHAR(16) NOT NULL DEFAULT 'following',
  lease_owner CHAR(32) NULL,
  lease_until timestamptz NULL,
  next_poll_at timestamptz NOT NULL,
  next_update_at timestamptz NOT NULL DEFAULT CURRENT_TIMESTAMP,
  created_at timestamptz NOT NULL DEFAULT CURRENT_TIMESTAMP,
  finished_at timestamptz NULL
);

CREATE INDEX foundry_slack_replies_poll_idx ON foundry_slack_replies (status, next_poll_at);

CREATE INDEX foundry_slack_replies_conv_idx ON foundry_slack_replies (install_id, channel_id, thread_ts);

CREATE INDEX foundry_slack_replies_finished_idx ON foundry_slack_replies (finished_at);

ALTER TABLE foundry_agent_turns
  ADD COLUMN surface VARCHAR(16) NOT NULL DEFAULT 'site';

ALTER TABLE foundry_slack_installs
  ADD COLUMN bot_id VARCHAR(32) NOT NULL DEFAULT '',
  ADD COLUMN installer_admin boolean NOT NULL DEFAULT FALSE,
  ADD COLUMN events_limited_at timestamptz NULL;

ALTER TABLE foundry_slack_install_states
  ADD COLUMN return_path VARCHAR(255) NULL;

ALTER TABLE foundry_slack_threads
  ADD COLUMN bot_at timestamptz NULL,
  ADD COLUMN others_at timestamptz NULL;

ALTER TABLE connectors
  ADD COLUMN pushed boolean NOT NULL DEFAULT FALSE;

CREATE TABLE foundry_slack_slots (
  install_id CHAR(26) NOT NULL,
  method VARCHAR(16) NOT NULL,
  next_at timestamptz NOT NULL DEFAULT CURRENT_TIMESTAMP,
  PRIMARY KEY (install_id, method)
);

CREATE TABLE foundry_slack_feeds (
  id CHAR(26) NOT NULL PRIMARY KEY,
  connector_id CHAR(26) NOT NULL,
  workspace_id CHAR(26) NOT NULL,
  team_id VARCHAR(32) NOT NULL,
  enterprise_id VARCHAR(32) NOT NULL DEFAULT '',
  install_id CHAR(26) NOT NULL,
  last_seq BIGINT NOT NULL DEFAULT 0,
  folded_seq BIGINT NOT NULL DEFAULT 0,
  notice_version INT NOT NULL,
  bound_by VARCHAR(64) NOT NULL,
  bound_at timestamptz NOT NULL DEFAULT CURRENT_TIMESTAMP,
  deleting_at timestamptz NULL,
  live_connector CHAR(26) GENERATED ALWAYS AS ((CASE WHEN deleting_at IS NULL THEN connector_id ELSE NULL END)) STORED,
  live_install CHAR(26) GENERATED ALWAYS AS ((CASE WHEN deleting_at IS NULL THEN install_id ELSE NULL END)) STORED,
  live_enterprise VARCHAR(32) GENERATED ALWAYS AS ((CASE WHEN deleting_at IS NULL AND enterprise_id <> '' THEN enterprise_id ELSE NULL END)) STORED
);

CREATE UNIQUE INDEX foundry_slack_feeds_connector_uq ON foundry_slack_feeds (live_connector);

CREATE UNIQUE INDEX foundry_slack_feeds_install_uq ON foundry_slack_feeds (live_install);

CREATE UNIQUE INDEX foundry_slack_feeds_enterprise_uq ON foundry_slack_feeds (live_enterprise);

CREATE INDEX foundry_slack_feeds_workspace_idx ON foundry_slack_feeds (workspace_id, team_id);

CREATE INDEX foundry_slack_feeds_connector_idx ON foundry_slack_feeds (connector_id);

CREATE INDEX foundry_slack_feeds_deleting_idx ON foundry_slack_feeds (deleting_at);

CREATE TABLE foundry_slack_feed (
  feed_id CHAR(26) NOT NULL,
  seq BIGINT NOT NULL,
  dedupe_key CHAR(66) NOT NULL,
  channel_id VARCHAR(32) NOT NULL,
  day DATE NOT NULL,
  kind VARCHAR(16) NOT NULL,
  source VARCHAR(8) NOT NULL,
  payload jsonb NOT NULL,
  bytes INT NOT NULL,
  created_at timestamptz NOT NULL DEFAULT CURRENT_TIMESTAMP,
  PRIMARY KEY (feed_id, seq)
);

CREATE UNIQUE INDEX foundry_slack_feed_dedupe_uq ON foundry_slack_feed (feed_id, dedupe_key);

CREATE TABLE foundry_slack_feed_channels (
  feed_id CHAR(26) NOT NULL,
  channel_id VARCHAR(32) NOT NULL,
  covered_from timestamptz NOT NULL,
  PRIMARY KEY (feed_id, channel_id)
);

CREATE TABLE foundry_slack_feed_days (
  feed_id CHAR(26) NOT NULL,
  channel_id VARCHAR(32) NOT NULL,
  day DATE NOT NULL,
  object_key VARCHAR(512) NOT NULL,
  digest CHAR(64) NOT NULL,
  messages INT NOT NULL,
  bytes INT NOT NULL,
  state VARCHAR(16) NOT NULL,
  updated_seq BIGINT NOT NULL,
  documented_at timestamptz NULL,
  PRIMARY KEY (feed_id, channel_id, day)
);

CREATE INDEX foundry_slack_feed_days_updated_idx ON foundry_slack_feed_days (feed_id, updated_seq);

CREATE INDEX foundry_slack_feed_days_day_idx ON foundry_slack_feed_days (feed_id, day);

CREATE TABLE foundry_slack_backfill (
  feed_id CHAR(26) NOT NULL,
  channel_id VARCHAR(32) NOT NULL,
  oldest timestamptz NOT NULL,
  reason VARCHAR(16) NOT NULL,
  place INT NOT NULL DEFAULT 0,
  status VARCHAR(16) NOT NULL DEFAULT 'queued',
  latest timestamptz NOT NULL,
  page_cursor VARCHAR(255) NULL,
  attempts INT NOT NULL DEFAULT 0,
  pages INT NOT NULL DEFAULT 0,
  messages INT NOT NULL DEFAULT 0,
  threads INT NOT NULL DEFAULT 0,
  covered_s BIGINT NOT NULL DEFAULT 0,
  error VARCHAR(255) NULL,
  updated_at timestamptz NOT NULL DEFAULT CURRENT_TIMESTAMP,
  PRIMARY KEY (feed_id, channel_id, oldest)
);

CREATE INDEX foundry_slack_backfill_next_idx ON foundry_slack_backfill (feed_id, status, place);

CREATE TABLE foundry_slack_backfill_threads (
  feed_id CHAR(26) NOT NULL,
  channel_id VARCHAR(32) NOT NULL,
  thread_ts VARCHAR(32) NOT NULL,
  day DATE NOT NULL,
  page_cursor VARCHAR(255) NULL,
  status VARCHAR(16) NOT NULL DEFAULT 'queued',
  PRIMARY KEY (feed_id, channel_id, thread_ts)
);

CREATE INDEX foundry_slack_backfill_threads_next_idx ON foundry_slack_backfill_threads (feed_id, status, day);

CREATE TABLE foundry_slack_gap_budget (
  feed_id CHAR(26) NOT NULL,
  day DATE NOT NULL,
  calls INT NOT NULL DEFAULT 0,
  PRIMARY KEY (feed_id, day)
);

ALTER TABLE foundry_agent_threads
  ADD COLUMN principal_kind VARCHAR(24) NOT NULL DEFAULT 'user';

ALTER TABLE foundry_agent_turns
  ADD COLUMN principal_kind VARCHAR(24) NOT NULL DEFAULT 'user';

ALTER TABLE foundry_agent_actions
  ADD COLUMN principal_kind VARCHAR(24) NOT NULL DEFAULT 'user';

ALTER TABLE foundry_agent_actions ALTER COLUMN confirmation_id TYPE VARCHAR(64);

ALTER TABLE foundry_agent_actions ALTER COLUMN confirmation_id DROP NOT NULL;

ALTER TABLE foundry_agent_actions ALTER COLUMN confirmation_token_sealed TYPE bytea;

ALTER TABLE foundry_agent_actions ALTER COLUMN confirmation_token_sealed DROP NOT NULL;

ALTER TABLE foundry_agent_actions ALTER COLUMN confirmation_key_id TYPE VARCHAR(64);

ALTER TABLE foundry_agent_actions ALTER COLUMN confirmation_key_id DROP NOT NULL;

ALTER TABLE foundry_slack_installs
  ADD COLUMN bot_credential_id CHAR(26) NULL;

CREATE INDEX foundry_slack_installs_bot_idx ON foundry_slack_installs (bot_credential_id);

CREATE TABLE foundry_slack_thread_people (
  thread_id CHAR(26) NOT NULL,
  slack_user_id VARCHAR(32) NOT NULL,
  created_at timestamptz NOT NULL DEFAULT CURRENT_TIMESTAMP,
  PRIMARY KEY (thread_id, slack_user_id)
);

CREATE TABLE foundry_relay_links (
  id CHAR(26) NOT NULL PRIMARY KEY,
  workspace_id CHAR(26) NOT NULL,
  created_by_user_id VARCHAR(64) NOT NULL,
  name VARCHAR(128) NOT NULL,
  token_hash CHAR(64) NOT NULL,
  redirect_origin VARCHAR(255) NOT NULL,
  created_at timestamptz NOT NULL DEFAULT CURRENT_TIMESTAMP,
  last_seen_at timestamptz NULL,
  last_seen_addr VARCHAR(64) NULL,
  revoked_at timestamptz NULL
);

CREATE UNIQUE INDEX foundry_relay_links_token_uq ON foundry_relay_links (token_hash);

CREATE INDEX foundry_relay_links_workspace_idx ON foundry_relay_links (workspace_id, revoked_at);

CREATE TABLE foundry_relay_codes (
  code_hash CHAR(64) NOT NULL PRIMARY KEY,
  workspace_id CHAR(26) NOT NULL,
  user_id VARCHAR(64) NOT NULL,
  code_challenge CHAR(43) NOT NULL,
  redirect_uri VARCHAR(255) NOT NULL,
  name VARCHAR(128) NOT NULL,
  expires_at timestamptz NOT NULL,
  used_at timestamptz NULL
);

CREATE INDEX foundry_relay_codes_expiry_idx ON foundry_relay_codes (expires_at);

CREATE INDEX foundry_relay_codes_workspace_idx ON foundry_relay_codes (workspace_id);

CREATE TABLE foundry_relay_deliveries (
  id CHAR(26) NOT NULL PRIMARY KEY,
  link_id CHAR(26) NOT NULL,
  install_id CHAR(26) NOT NULL,
  relay_workspace_id CHAR(26) NOT NULL,
  dedupe_key CHAR(66) NOT NULL,
  conversation CHAR(64) NOT NULL DEFAULT '',
  slack_user_id VARCHAR(32) NOT NULL DEFAULT '',
  kind VARCHAR(16) NOT NULL,
  payload jsonb NULL,
  status VARCHAR(16) NOT NULL DEFAULT 'queued',
  attempts INT NOT NULL DEFAULT 0,
  lease_until timestamptz NULL,
  noticed_at timestamptz NULL,
  created_at timestamptz NOT NULL DEFAULT CURRENT_TIMESTAMP,
  expires_at timestamptz NOT NULL,
  finished_at timestamptz NULL
);

CREATE UNIQUE INDEX foundry_relay_deliveries_dedupe_uq ON foundry_relay_deliveries (dedupe_key);

CREATE INDEX foundry_relay_deliveries_claim_idx ON foundry_relay_deliveries (link_id, status, created_at);

CREATE INDEX foundry_relay_deliveries_expiry_idx ON foundry_relay_deliveries (status, expires_at);

CREATE INDEX foundry_relay_deliveries_conv_idx ON foundry_relay_deliveries (conversation, noticed_at);

CREATE INDEX foundry_relay_deliveries_install_idx ON foundry_relay_deliveries (install_id, status);

CREATE INDEX foundry_relay_deliveries_finished_idx ON foundry_relay_deliveries (finished_at);

CREATE TABLE foundry_relay_feed (
  id CHAR(26) NOT NULL PRIMARY KEY,
  link_id CHAR(26) NOT NULL,
  install_id CHAR(26) NOT NULL,
  relay_workspace_id CHAR(26) NOT NULL,
  dedupe_key CHAR(66) NOT NULL,
  channel_id VARCHAR(32) NOT NULL,
  day DATE NOT NULL,
  kind VARCHAR(16) NOT NULL,
  payload jsonb NOT NULL,
  bytes INT NOT NULL,
  lease_until timestamptz NULL,
  created_at timestamptz NOT NULL DEFAULT CURRENT_TIMESTAMP,
  expires_at timestamptz NOT NULL
);

CREATE UNIQUE INDEX foundry_relay_feed_dedupe_uq ON foundry_relay_feed (install_id, dedupe_key);

CREATE INDEX foundry_relay_feed_claim_idx ON foundry_relay_feed (link_id, created_at);

CREATE INDEX foundry_relay_feed_expiry_idx ON foundry_relay_feed (kind, expires_at);

CREATE INDEX foundry_relay_feed_gap_idx ON foundry_relay_feed (install_id, kind, channel_id);

CREATE TABLE foundry_relay_channels (
  install_id CHAR(26) NOT NULL,
  channel_id VARCHAR(32) NOT NULL,
  last_at timestamptz NOT NULL,
  PRIMARY KEY (install_id, channel_id)
);

CREATE INDEX foundry_relay_channels_last_idx ON foundry_relay_channels (last_at);

CREATE TABLE foundry_relay_users (
  install_id CHAR(26) NOT NULL,
  slack_user_id VARCHAR(32) NOT NULL,
  last_at timestamptz NOT NULL,
  PRIMARY KEY (install_id, slack_user_id)
);

CREATE INDEX foundry_relay_users_last_idx ON foundry_relay_users (last_at);

CREATE TABLE foundry_relay_usage (
  link_id CHAR(26) NOT NULL,
  day DATE NOT NULL,
  deliveries BIGINT NOT NULL DEFAULT 0,
  calls BIGINT NOT NULL DEFAULT 0,
  refused BIGINT NOT NULL DEFAULT 0,
  feed_rows BIGINT NOT NULL DEFAULT 0,
  feed_bytes BIGINT NOT NULL DEFAULT 0,
  PRIMARY KEY (link_id, day)
);

CREATE TABLE foundry_slack_access_requests (
  install_id CHAR(26) NOT NULL,
  slack_user_id VARCHAR(32) NOT NULL,
  slack_name VARCHAR(255) NOT NULL,
  created_at timestamptz NOT NULL DEFAULT CURRENT_TIMESTAMP,
  PRIMARY KEY (install_id, slack_user_id)
);

ALTER TABLE foundry_slack_installs
  ADD COLUMN relay_link_id CHAR(26) NULL,
  ADD COLUMN relay_workspace_id CHAR(26) NULL,
  ADD COLUMN feed_on boolean NOT NULL DEFAULT FALSE,
  ADD COLUMN follow_on boolean NOT NULL DEFAULT FALSE,
  ADD COLUMN relay_feed_rows BIGINT NOT NULL DEFAULT 0,
  DROP COLUMN live_workspace,
  ADD COLUMN live_destination VARCHAR(64) GENERATED ALWAYS AS ((CASE WHEN revoked_at IS NULL THEN (workspace_id || '/' || COALESCE(relay_workspace_id, '')) ELSE NULL END)) STORED;

DROP INDEX IF EXISTS foundry_slack_installs_workspace_uq;

CREATE UNIQUE INDEX foundry_slack_installs_destination_uq ON foundry_slack_installs (live_destination);

CREATE INDEX foundry_slack_installs_relay_idx ON foundry_slack_installs (relay_link_id, revoked_at);

ALTER TABLE foundry_slack_install_states
  ADD COLUMN relay_link_id CHAR(26) NULL,
  ADD COLUMN relay_workspace_id CHAR(26) NULL,
  ADD COLUMN return_to VARCHAR(255) NULL;

ALTER TABLE foundry_slack_links
  ADD COLUMN access VARCHAR(8) NOT NULL DEFAULT 'full';

ALTER TABLE foundry_agent_turns
  ADD COLUMN read_only boolean NOT NULL DEFAULT FALSE;

CREATE TABLE foundry_source_audiences (
  connector_id CHAR(26) NOT NULL PRIMARY KEY,
  workspace_id CHAR(26) NOT NULL,
  read_at timestamptz NULL,
  digest bytea NULL,
  problem VARCHAR(1024) NULL,
  problem_at timestamptz NULL,
  CONSTRAINT foundry_source_audiences_problem_chk CHECK ((problem IS NULL) = (problem_at IS NULL)),
  CONSTRAINT foundry_source_audiences_read_chk CHECK (read_at IS NOT NULL OR problem IS NOT NULL),
  CONSTRAINT foundry_source_audiences_digest_chk CHECK ((read_at IS NULL) = (digest IS NULL))
);

CREATE INDEX foundry_source_audiences_workspace_idx ON foundry_source_audiences (workspace_id);

CREATE TABLE foundry_source_people (
  connector_id CHAR(26) NOT NULL,
  email VARCHAR(320) NOT NULL,
  guest boolean NOT NULL,
  PRIMARY KEY (connector_id, email)
);

CREATE TABLE foundry_source_items (
  connector_id CHAR(26) NOT NULL,
  item_key VARCHAR(255) NOT NULL,
  everyone boolean NOT NULL,
  PRIMARY KEY (connector_id, item_key)
);

CREATE TABLE foundry_source_item_members (
  connector_id CHAR(26) NOT NULL,
  item_key VARCHAR(255) NOT NULL,
  email VARCHAR(320) NOT NULL,
  PRIMARY KEY (connector_id, item_key, email)
);

CREATE INDEX foundry_source_item_members_email_idx ON foundry_source_item_members (connector_id, email);

CREATE TABLE foundry_question_source_items (
  question_id CHAR(26) NOT NULL,
  connector_id CHAR(26) NOT NULL,
  item_key VARCHAR(255) NOT NULL,
  PRIMARY KEY (question_id, connector_id, item_key)
);

CREATE TABLE foundry_agent_thread_source_items (
  thread_id CHAR(26) NOT NULL,
  connector_id CHAR(26) NOT NULL,
  item_key VARCHAR(255) NOT NULL,
  PRIMARY KEY (thread_id, connector_id, item_key)
);

CREATE TABLE foundry_review_loads (
  load_id CHAR(26) NOT NULL PRIMARY KEY,
  ontology_id CHAR(26) NOT NULL,
  version SMALLINT NULL,
  full_owed_at timestamptz NULL,
  full_started_at timestamptz NULL,
  full_cursor CHAR(26) NULL,
  indexed_at timestamptz NULL,
  open_cards integer NOT NULL DEFAULT 0,
  more_cards boolean NOT NULL DEFAULT FALSE,
  dirty_at timestamptz NOT NULL DEFAULT CURRENT_TIMESTAMP,
  counted_at timestamptz NULL,
  attempts SMALLINT NOT NULL DEFAULT 0,
  retry_at timestamptz NULL,
  CONSTRAINT foundry_review_loads_shape_chk CHECK (
 (full_started_at IS NULL) = (full_cursor IS NULL) AND
 (full_started_at IS NULL OR full_owed_at IS NOT NULL) AND
 open_cards <= 10000
 )
);

CREATE INDEX foundry_review_loads_ontology_idx ON foundry_review_loads (ontology_id);

CREATE TABLE foundry_review_owed (
  load_id CHAR(26) NOT NULL,
  doc_id CHAR(26) NOT NULL,
  owed_at timestamptz NOT NULL DEFAULT CURRENT_TIMESTAMP,
  due_at timestamptz NOT NULL DEFAULT CURRENT_TIMESTAMP,
  claimed_by VARCHAR(64) NULL,
  attempts SMALLINT NOT NULL DEFAULT 0,
  PRIMARY KEY (load_id, doc_id)
);

CREATE INDEX foundry_review_owed_due_idx ON foundry_review_owed (due_at);

CREATE TABLE foundry_review_docs (
  load_id CHAR(26) NOT NULL,
  doc_id CHAR(26) NOT NULL,
  version SMALLINT NOT NULL,
  q_09 integer NOT NULL,
  q_08 integer NOT NULL,
  q_07 integer NOT NULL,
  q_06 integer NOT NULL,
  q_low integer NOT NULL,
  q_none integer NOT NULL,
  indexed_at timestamptz NOT NULL,
  PRIMARY KEY (load_id, doc_id)
);

CREATE TABLE foundry_review_cards (
  load_id CHAR(26) NOT NULL,
  card_id bytea NOT NULL,
  ontology_id CHAR(26) NOT NULL,
  kind VARCHAR(8) NOT NULL,
  lane VARCHAR(8) NOT NULL,
  kind_order smallint NOT NULL,
  on_card bytea NULL,
  doc_id CHAR(26) NOT NULL,
  type VARCHAR(120) NULL,
  subject_type VARCHAR(120) NULL,
  object_type VARCHAR(120) NULL,
  norm_name VARCHAR(512) NULL,
  entity_key VARCHAR(512) NULL,
  prop VARCHAR(120) NULL,
  claim_key CHAR(64) NULL,
  claim_section integer NULL,
  claim_start integer NULL,
  claim_end integer NULL,
  statement_hash CHAR(64) NULL,
  link VARCHAR(255) NULL,
  review_key VARCHAR(256) NOT NULL,
  review_keys jsonb NOT NULL,
  review_count integer NOT NULL,
  confidence double precision NULL,
  band VARCHAR(4) NULL,
  blocked integer NOT NULL,
  facts integer NOT NULL,
  per_decision double precision NOT NULL,
  shuffle integer NOT NULL,
  identity_key bytea GENERATED ALWAYS AS ((CASE WHEN kind='release' THEN NULL ELSE decode(md5(coalesce((kind)::text, '') || E'\x1f' || coalesce((type)::text, '') || E'\x1f' || coalesce(((CASE WHEN kind='resolve' THEN doc_id ELSE NULL END))::text, '') || E'\x1f' || coalesce(((CASE WHEN kind='resolve' THEN norm_name ELSE NULL END))::text, '') || E'\x1f' || coalesce(((CASE WHEN kind='prop' THEN entity_key ELSE NULL END))::text, '') || E'\x1f' || coalesce(((CASE WHEN kind='prop' THEN prop ELSE NULL END))::text, '') || E'\x1f' || coalesce((NULL)::text, '') || E'\x1f' || coalesce((NULL)::text, '') || E'\x1f' || coalesce((NULL)::text, '') || E'\x1f' || coalesce((NULL)::text, '')), 'hex') END)) STORED,
  PRIMARY KEY (load_id, card_id),
  CONSTRAINT foundry_review_cards_shape_chk CHECK (
 (kind='release') = (band IS NOT NULL) AND
 (lane='pool') <= (kind='release') AND
 ((kind='resolve' AND lane IN ('decide', 'fyi') AND kind_order=1 AND type IS NOT NULL AND norm_name IS NOT NULL
 AND on_card IS NULL AND claim_key IS NULL) OR
 (kind='prop' AND lane IN ('decide', 'fyi') AND kind_order=2 AND type IS NOT NULL AND entity_key IS NOT NULL AND prop IS NOT NULL
 AND on_card IS NULL AND claim_key IS NULL) OR
 (kind='release' AND lane IN ('decide', 'pool') AND kind_order=0 AND claim_key IS NOT NULL AND statement_hash IS NOT NULL
 AND claim_section IS NOT NULL AND claim_start < claim_end AND (on_card IS NULL OR lane='decide')))
 )
);

CREATE INDEX foundry_review_cards_walk_idx ON foundry_review_cards (load_id, lane, per_decision DESC, facts DESC, kind_order, shuffle, card_id);

CREATE INDEX foundry_review_cards_doc_idx ON foundry_review_cards (load_id, doc_id);

CREATE INDEX foundry_review_cards_pool_idx ON foundry_review_cards (load_id, kind, band, shuffle);

CREATE TABLE foundry_review_draws (
  load_id CHAR(26) NOT NULL,
  seq integer NOT NULL,
  kind VARCHAR(8) NOT NULL,
  band VARCHAR(4) NOT NULL,
  doc_id CHAR(26) NOT NULL,
  claim_section integer NOT NULL,
  claim_start integer NOT NULL,
  claim_end integer NOT NULL,
  link VARCHAR(255) NULL,
  confidence double precision NULL,
  claim_key CHAR(64) NULL,
  statement_hash CHAR(64) NULL,
  fact_key VARCHAR(128) NULL,
  drawn_at timestamptz NOT NULL DEFAULT CURRENT_TIMESTAMP,
  PRIMARY KEY (load_id, seq),
  CONSTRAINT foundry_review_draws_shape_chk CHECK (
 claim_start < claim_end AND
 band IN ('0.9', '0.8', '0.7', '0.6', 'low', 'none') AND
 ((kind='held' AND claim_key IS NOT NULL AND statement_hash IS NOT NULL AND fact_key IS NULL) OR
 (kind='quote' AND claim_key IS NULL AND statement_hash IS NULL AND fact_key IS NOT NULL))
 )
);

CREATE INDEX foundry_review_draws_place_idx ON foundry_review_draws (load_id, doc_id, claim_section, claim_start, claim_end);

CREATE TABLE foundry_review_reads (
  tenant_id VARCHAR(64) NOT NULL PRIMARY KEY,
  next_at timestamptz NOT NULL
);

ALTER TABLE foundry_review_decisions
  ADD COLUMN name_hash bytea GENERATED ALWAYS AS (decode(md5(coalesce((type)::text, '') || E'\x1f' || coalesce((norm_name)::text, '')), 'hex')) STORED;

CREATE INDEX foundry_review_decisions_names_idx ON foundry_review_decisions (ontology_id, kind, name_hash);

CREATE INDEX foundry_review_labels_place_idx ON foundry_review_labels (ontology_id, doc_id, claim_section, claim_start, claim_end);

CREATE TABLE foundry_review_advice_loads (
  load_id CHAR(26) NOT NULL PRIMARY KEY,
  workspace_id CHAR(26) NOT NULL,
  ontology_id CHAR(26) NOT NULL,
  owed_at timestamptz NOT NULL DEFAULT CURRENT_TIMESTAMP,
  due_at timestamptz NULL,
  claimed_by VARCHAR(64) NULL,
  attempts SMALLINT NOT NULL DEFAULT 0,
  failures SMALLINT NOT NULL DEFAULT 0,
  stopped VARCHAR(12) NULL,
  CONSTRAINT foundry_review_advice_loads_chk CHECK (stopped IN ('done', 'limit', 'budget', 'plan', 'no_model', 'failed'))
);

CREATE INDEX foundry_review_advice_loads_due_idx ON foundry_review_advice_loads (due_at);

CREATE TABLE foundry_review_advice (
  load_id CHAR(26) NOT NULL,
  card_id bytea NOT NULL,
  outcome VARCHAR(8) NOT NULL,
  offered jsonb NULL,
  choice jsonb NULL,
  rationale VARCHAR(300) NULL,
  cites jsonb NULL,
  model VARCHAR(255) NULL,
  prompt_version VARCHAR(32) NULL,
  created_at timestamptz NOT NULL DEFAULT CURRENT_TIMESTAMP,
  PRIMARY KEY (load_id, card_id),
  CONSTRAINT foundry_review_advice_shape_chk CHECK (outcome IN ('advised', 'none', 'rules', 'skipped')
 AND (outcome = 'advised') = (choice IS NOT NULL)
 AND (choice IS NULL) = (rationale IS NULL)
 AND (choice IS NULL) = (cites IS NULL)
 AND (outcome IN ('advised', 'none')) = (model IS NOT NULL)
 AND (model IS NULL) = (prompt_version IS NULL)
 AND (model IS NULL) = (offered IS NULL))
);

CREATE TABLE foundry_review_advice_spend (
  workspace_id CHAR(26) NOT NULL,
  month DATE NOT NULL,
  usd_micros BIGINT NOT NULL DEFAULT 0,
  PRIMARY KEY (workspace_id, month),
  CONSTRAINT foundry_review_advice_spend_chk CHECK (usd_micros >= 0 AND EXTRACT(DAY FROM month) = 1)
);

ALTER TABLE foundry_automations DROP CONSTRAINT IF EXISTS foundry_automations_cursor_chk;

ALTER TABLE foundry_automations DROP CONSTRAINT IF EXISTS foundry_automations_trigger_chk;

ALTER TABLE foundry_automations
  ADD CONSTRAINT foundry_automations_trigger_chk CHECK (
 trigger_kind IN ('schedule', 'sync_finished', 'load_ready', 'document_arrived', 'generation_finished', 'reviews_waiting', 'manual') AND
 (trigger_target IS NULL) = (trigger_kind IN ('schedule', 'manual'))
 ),
  ADD CONSTRAINT foundry_automations_cursor_chk CHECK (
 (cursor_at IS NOT NULL) = (status = 'active' AND trigger_kind IN ('sync_finished', 'load_ready', 'document_arrived', 'generation_finished', 'reviews_waiting'))
 );

CREATE TABLE foundry_heal_fills (
  id CHAR(26) NOT NULL,
  ontology_id CHAR(26) NOT NULL,
  load_id CHAR(26) NOT NULL,
  fingerprint CHAR(64) NOT NULL,
  from_version_id CHAR(26) NOT NULL,
  to_version_id CHAR(26) NOT NULL,
  state VARCHAR(10) NOT NULL,
  why jsonb NULL,
  links_added jsonb NULL,
  stop_reason VARCHAR(32) NULL,
  active_key CHAR(26) NULL,
  docs_owed BIGINT NOT NULL DEFAULT 0,
  docs_filled BIGINT NOT NULL DEFAULT 0,
  docs_nothing BIGINT NOT NULL DEFAULT 0,
  docs_refused BIGINT NOT NULL DEFAULT 0,
  docs_native BIGINT NOT NULL DEFAULT 0,
  docs_left BIGINT NOT NULL DEFAULT 0,
  reviews_taken BIGINT NOT NULL DEFAULT 0,
  facts_added BIGINT NOT NULL DEFAULT 0,
  spent_usd DECIMAL(12,6) NOT NULL DEFAULT 0,
  cap_usd DECIMAL(12,6) NOT NULL DEFAULT 0,
  paused_until timestamptz NULL,
  failures INT NOT NULL DEFAULT 0,
  last_error VARCHAR(512) NULL,
  created_at timestamptz NOT NULL DEFAULT CURRENT_TIMESTAMP,
  updated_at timestamptz NOT NULL DEFAULT CURRENT_TIMESTAMP,
  PRIMARY KEY (id),
  CONSTRAINT foundry_heal_fills_state_chk CHECK (state IN ('moving', 'needs_load', 'moved', 'applying', 'filled', 'stopped')),
  CONSTRAINT foundry_heal_fills_stop_chk CHECK ((stop_reason IS NULL) = (state <> 'stopped')),
  CONSTRAINT foundry_heal_fills_active_chk CHECK ((active_key IS NOT NULL) = (state = 'applying') AND (active_key IS NULL OR active_key = load_id)),
  CONSTRAINT foundry_heal_fills_why_chk CHECK (state <> 'needs_load' OR why IS NOT NULL),
  CONSTRAINT foundry_heal_fills_counts_chk CHECK (docs_owed >= 0 AND docs_filled >= 0 AND docs_nothing >= 0 AND docs_refused >= 0
 AND docs_native >= 0 AND docs_left >= 0 AND reviews_taken >= 0 AND facts_added >= 0 AND spent_usd >= 0 AND cap_usd >= 0)
);

CREATE UNIQUE INDEX foundry_heal_fills_load_uq ON foundry_heal_fills (load_id, fingerprint);

CREATE UNIQUE INDEX foundry_heal_fills_active_uq ON foundry_heal_fills (active_key);

CREATE INDEX foundry_heal_fills_ontology_idx ON foundry_heal_fills (ontology_id, state);

ALTER TABLE foundry_access_grants DROP CONSTRAINT IF EXISTS foundry_access_grants_target_chk;

ALTER TABLE foundry_access_grants
  ADD CONSTRAINT foundry_access_grants_target_chk CHECK (
 (target_kind = 'connector' AND connector_id <> '' AND table_name = '' AND document_set_id = '') OR
 (target_kind = 'table' AND connector_id <> '' AND table_name <> '' AND document_set_id = '') OR
 (target_kind = 'document_set' AND connector_id = '' AND table_name = '' AND document_set_id <> '') OR
 (target_kind = 'enrichment' AND connector_id = '' AND table_name = '' AND document_set_id = '') OR
 (target_kind = 'workspace' AND connector_id = '' AND table_name = '' AND document_set_id = ''));

CREATE TABLE foundry_company_research (
  id CHAR(26) NOT NULL,
  workspace_id CHAR(26) NOT NULL,
  user_id VARCHAR(64) NOT NULL,
  kind VARCHAR(16) NOT NULL,
  domain VARCHAR(253) NOT NULL,
  result jsonb NULL,
  usd_micros BIGINT NOT NULL DEFAULT 0,
  created_at timestamptz NOT NULL DEFAULT CURRENT_TIMESTAMP,
  PRIMARY KEY (id),
  CONSTRAINT foundry_company_research_kind_chk CHECK (kind IN ('research', 'goal')),
  CONSTRAINT foundry_company_research_result_chk CHECK (kind = 'research' OR result IS NULL),
  CONSTRAINT foundry_company_research_spend_chk CHECK (usd_micros >= 0)
);

CREATE INDEX foundry_company_research_user_idx ON foundry_company_research (user_id, created_at);

CREATE INDEX foundry_company_research_workspace_idx ON foundry_company_research (workspace_id, created_at);

ALTER TABLE foundry_heal_fills
  ADD COLUMN collect_after CHAR(26) NULL,
  ADD COLUMN collect_version_id CHAR(26) NULL,
  ADD COLUMN collect_owed BIGINT NOT NULL DEFAULT 0,
  ADD COLUMN collect_left BIGINT NOT NULL DEFAULT 0,
  ADD CONSTRAINT foundry_heal_fills_collect_chk CHECK ((collect_after IS NULL) = (collect_version_id IS NULL)
 AND (collect_after IS NOT NULL OR (collect_owed = 0 AND collect_left = 0)) AND collect_owed >= 0 AND collect_left >= 0);

ALTER TABLE foundry_slack_installs
  ADD COLUMN bot_scope VARCHAR(16) NOT NULL DEFAULT 'workspace';

CREATE TABLE foundry_gateway_sources (
  connector_id CHAR(26) NOT NULL PRIMARY KEY,
  workspace_id CHAR(26) NOT NULL,
  seq BIGINT NOT NULL DEFAULT 0,
  audience_generation BIGINT NULL,
  audiences bytea NULL,
  audiences_at timestamptz NULL,
  created_at timestamptz NOT NULL DEFAULT CURRENT_TIMESTAMP
);

CREATE TABLE foundry_gateway_audience_parts (
  connector_id CHAR(26) NOT NULL,
  generation BIGINT NOT NULL,
  part SMALLINT NOT NULL,
  parts SMALLINT NOT NULL,
  body bytea NOT NULL,
  created_at timestamptz NOT NULL DEFAULT CURRENT_TIMESTAMP,
  PRIMARY KEY (connector_id, generation, part)
);

CREATE TABLE foundry_gateway_documents (
  connector_id CHAR(26) NOT NULL,
  external_id VARCHAR(255) NOT NULL,
  seq BIGINT NOT NULL,
  version VARCHAR(128) NOT NULL,
  library VARCHAR(255) NOT NULL,
  title VARCHAR(255) NOT NULL,
  url VARCHAR(2048) NULL,
  modified_at timestamptz NOT NULL,
  item VARCHAR(255) NOT NULL,
  sha256 CHAR(64) NOT NULL,
  text bytea NULL,
  deleted_at timestamptz NULL,
  PRIMARY KEY (connector_id, external_id)
);

CREATE UNIQUE INDEX foundry_gateway_documents_seq_uq ON foundry_gateway_documents (connector_id, seq);

CREATE TABLE foundry_gateway_writes (
  connector_id CHAR(26) NOT NULL,
  client_token VARCHAR(64) NOT NULL,
  kind VARCHAR(16) NOT NULL,
  request_sha256 CHAR(64) NOT NULL,
  answer jsonb NOT NULL,
  created_at timestamptz NOT NULL DEFAULT CURRENT_TIMESTAMP,
  PRIMARY KEY (connector_id, client_token)
);

CREATE INDEX foundry_gateway_writes_age_idx ON foundry_gateway_writes (created_at);

ALTER TABLE foundry_agent_turns DROP CONSTRAINT IF EXISTS foundry_agent_turns_finished_chk;

ALTER TABLE foundry_agent_turns DROP CONSTRAINT IF EXISTS foundry_agent_turns_status_chk;

ALTER TABLE foundry_agent_turns
  ADD COLUMN sent_at timestamptz NOT NULL DEFAULT CURRENT_TIMESTAMP,
  ADD CONSTRAINT foundry_agent_turns_status_chk
 CHECK (status IN ('held', 'queued', 'running', 'done', 'failed', 'cancelled') AND (status <> 'held' OR kind = 'message')),
  ADD CONSTRAINT foundry_agent_turns_finished_chk
 CHECK ((status IN ('held', 'queued', 'running')) = (finished_at IS NULL));

CREATE INDEX foundry_agent_turns_sent_idx ON foundry_agent_turns (workspace_id, user_id, sent_at);

DROP INDEX IF EXISTS foundry_agent_turns_hour_idx;

-- migrate:down
DROP TABLE IF EXISTS foundry_gateway_writes CASCADE;
DROP TABLE IF EXISTS foundry_gateway_documents CASCADE;
DROP TABLE IF EXISTS foundry_gateway_audience_parts CASCADE;
DROP TABLE IF EXISTS foundry_gateway_sources CASCADE;
DROP TABLE IF EXISTS foundry_company_research CASCADE;
DROP TABLE IF EXISTS foundry_heal_fills CASCADE;
DROP TABLE IF EXISTS foundry_review_advice_spend CASCADE;
DROP TABLE IF EXISTS foundry_review_advice CASCADE;
DROP TABLE IF EXISTS foundry_review_advice_loads CASCADE;
DROP TABLE IF EXISTS foundry_review_reads CASCADE;
DROP TABLE IF EXISTS foundry_review_draws CASCADE;
DROP TABLE IF EXISTS foundry_review_cards CASCADE;
DROP TABLE IF EXISTS foundry_review_docs CASCADE;
DROP TABLE IF EXISTS foundry_review_owed CASCADE;
DROP TABLE IF EXISTS foundry_review_loads CASCADE;
DROP TABLE IF EXISTS foundry_agent_thread_source_items CASCADE;
DROP TABLE IF EXISTS foundry_question_source_items CASCADE;
DROP TABLE IF EXISTS foundry_source_item_members CASCADE;
DROP TABLE IF EXISTS foundry_source_items CASCADE;
DROP TABLE IF EXISTS foundry_source_people CASCADE;
DROP TABLE IF EXISTS foundry_source_audiences CASCADE;
DROP TABLE IF EXISTS foundry_slack_access_requests CASCADE;
DROP TABLE IF EXISTS foundry_relay_usage CASCADE;
DROP TABLE IF EXISTS foundry_relay_users CASCADE;
DROP TABLE IF EXISTS foundry_relay_channels CASCADE;
DROP TABLE IF EXISTS foundry_relay_feed CASCADE;
DROP TABLE IF EXISTS foundry_relay_deliveries CASCADE;
DROP TABLE IF EXISTS foundry_relay_codes CASCADE;
DROP TABLE IF EXISTS foundry_relay_links CASCADE;
DROP TABLE IF EXISTS foundry_slack_thread_people CASCADE;
DROP TABLE IF EXISTS foundry_slack_gap_budget CASCADE;
DROP TABLE IF EXISTS foundry_slack_backfill_threads CASCADE;
DROP TABLE IF EXISTS foundry_slack_backfill CASCADE;
DROP TABLE IF EXISTS foundry_slack_feed_days CASCADE;
DROP TABLE IF EXISTS foundry_slack_feed_channels CASCADE;
DROP TABLE IF EXISTS foundry_slack_feed CASCADE;
DROP TABLE IF EXISTS foundry_slack_feeds CASCADE;
DROP TABLE IF EXISTS foundry_slack_slots CASCADE;
DROP TABLE IF EXISTS foundry_slack_replies CASCADE;
DROP TABLE IF EXISTS foundry_slack_intake CASCADE;
DROP TABLE IF EXISTS foundry_slack_threads CASCADE;
DROP TABLE IF EXISTS foundry_slack_link_tokens CASCADE;
DROP TABLE IF EXISTS foundry_slack_links CASCADE;
DROP TABLE IF EXISTS foundry_slack_install_states CASCADE;
DROP TABLE IF EXISTS foundry_slack_install_tokens CASCADE;
DROP TABLE IF EXISTS foundry_slack_installs CASCADE;
DROP TABLE IF EXISTS foundry_dashboard_settings CASCADE;
DROP TABLE IF EXISTS foundry_automation_suggestion_ledger CASCADE;
DROP TABLE IF EXISTS foundry_automation_suggestions CASCADE;
DROP TABLE IF EXISTS foundry_automation_untracked CASCADE;
DROP TABLE IF EXISTS foundry_automation_run_nodes CASCADE;
DROP TABLE IF EXISTS foundry_automation_runs CASCADE;
DROP TABLE IF EXISTS foundry_automations CASCADE;
DROP TABLE IF EXISTS foundry_dashboard_shares CASCADE;
DROP TABLE IF EXISTS foundry_dashboards CASCADE;
DROP TABLE IF EXISTS foundry_agent_actions CASCADE;
DROP TABLE IF EXISTS foundry_agent_messages CASCADE;
DROP TABLE IF EXISTS foundry_agent_events CASCADE;
DROP TABLE IF EXISTS foundry_agent_turns CASCADE;
DROP TABLE IF EXISTS foundry_agent_threads CASCADE;
DROP TABLE IF EXISTS foundry_review_labels CASCADE;
DROP TABLE IF EXISTS foundry_access_workflows_off CASCADE;
DROP TABLE IF EXISTS foundry_workflow_assessment_spend CASCADE;
DROP TABLE IF EXISTS foundry_workflow_run_assessments CASCADE;
DROP TABLE IF EXISTS foundry_workflow_run_accesses CASCADE;
DROP TABLE IF EXISTS foundry_workflow_runs CASCADE;
DROP TABLE IF EXISTS foundry_workflows CASCADE;
DROP TABLE IF EXISTS foundry_reminders CASCADE;
DROP TABLE IF EXISTS foundry_load_resends CASCADE;
DROP TABLE IF EXISTS foundry_team_left_out CASCADE;
DROP TABLE IF EXISTS foundry_heal_runs CASCADE;
DROP TABLE IF EXISTS foundry_heal_findings CASCADE;
DROP TABLE IF EXISTS foundry_connector_account_purges CASCADE;
DROP TABLE IF EXISTS foundry_connector_sign_ins CASCADE;
DROP TABLE IF EXISTS foundry_team_members CASCADE;
DROP TABLE IF EXISTS foundry_teams CASCADE;
DROP TABLE IF EXISTS foundry_restricted_members CASCADE;
DROP TABLE IF EXISTS foundry_question_grantees CASCADE;
DROP TABLE IF EXISTS foundry_access_grants CASCADE;
DROP TABLE IF EXISTS foundry_review_decision_documents CASCADE;
DROP TABLE IF EXISTS foundry_load_access CASCADE;
DROP TABLE IF EXISTS foundry_notifications CASCADE;
DROP TABLE IF EXISTS foundry_load_sources CASCADE;
DROP TABLE IF EXISTS foundry_ai_activations CASCADE;
DROP TABLE IF EXISTS foundry_ai_configs CASCADE;
DROP TABLE IF EXISTS foundry_document_set_spend CASCADE;
DROP TABLE IF EXISTS foundry_event_source_tokens CASCADE;
DROP TABLE IF EXISTS foundry_event_batches CASCADE;
DROP TABLE IF EXISTS foundry_document_purges CASCADE;
DROP TABLE IF EXISTS foundry_enrichment_purges CASCADE;
DROP TABLE IF EXISTS foundry_enrichment_provider CASCADE;
DROP TABLE IF EXISTS foundry_enrichment_charges CASCADE;
DROP TABLE IF EXISTS foundry_load_enrichments CASCADE;
DROP TABLE IF EXISTS foundry_enrichment_consents CASCADE;
DROP TABLE IF EXISTS connector_replaced_snapshots CASCADE;
DROP TABLE IF EXISTS connector_change_batches CASCADE;
DROP TABLE IF EXISTS foundry_document_reads CASCADE;
DROP TABLE IF EXISTS foundry_data_layouts CASCADE;
DROP TABLE IF EXISTS foundry_load_decisions CASCADE;
DROP TABLE IF EXISTS foundry_review_decisions CASCADE;
DROP TABLE IF EXISTS foundry_load_documents CASCADE;
DROP TABLE IF EXISTS foundry_document_sets CASCADE;
DROP TABLE IF EXISTS foundry_question_events CASCADE;
DROP TABLE IF EXISTS foundry_questions CASCADE;
DROP TABLE IF EXISTS foundry_load_jobs CASCADE;
DROP TABLE IF EXISTS foundry_load_extractions CASCADE;
DROP TABLE IF EXISTS foundry_loads CASCADE;
DROP TABLE IF EXISTS foundry_documents CASCADE;
DROP TABLE IF EXISTS foundry_ontology_generations CASCADE;
DROP TABLE IF EXISTS foundry_ontology_versions CASCADE;
DROP TABLE IF EXISTS foundry_ontologies CASCADE;
DROP TABLE IF EXISTS connector_tables CASCADE;
DROP TABLE IF EXISTS connector_syncs CASCADE;
DROP TABLE IF EXISTS connectors CASCADE;
DROP TABLE IF EXISTS foundry_local_service_credentials CASCADE;
DROP TABLE IF EXISTS foundry_local_rebuilds CASCADE;
DROP TABLE IF EXISTS foundry_local_relay_revokes CASCADE;
DROP TABLE IF EXISTS foundry_local_relay_pending CASCADE;
DROP TABLE IF EXISTS foundry_local_relay CASCADE;
DROP TABLE IF EXISTS foundry_local_agent_settings CASCADE;
DROP TABLE IF EXISTS foundry_local_agent_turn_tokens CASCADE;
DROP TABLE IF EXISTS foundry_local_agent_pairings CASCADE;
DROP TABLE IF EXISTS foundry_local_agent_hosts CASCADE;
DROP TABLE IF EXISTS foundry_local_mcp_confirmations CASCADE;
DROP TABLE IF EXISTS tenants CASCADE;
DROP TABLE IF EXISTS projects CASCADE;
DROP TABLE IF EXISTS workspaces CASCADE;
DROP TABLE IF EXISTS users CASCADE;
