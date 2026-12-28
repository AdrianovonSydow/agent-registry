BEGIN;

DROP RULE IF EXISTS agent_versions_no_update ON audit.agent_versions;
DROP RULE IF EXISTS agent_versions_no_delete ON audit.agent_versions;

CREATE OR REPLACE FUNCTION audit.reject_agent_versions_mutation()
RETURNS trigger
LANGUAGE plpgsql
AS $$
BEGIN
    RAISE EXCEPTION 'audit.agent_versions is append-only';
END;
$$;

DROP TRIGGER IF EXISTS agent_versions_append_only ON audit.agent_versions;
CREATE TRIGGER agent_versions_append_only
    BEFORE UPDATE OR DELETE OR TRUNCATE ON audit.agent_versions
    FOR EACH STATEMENT
    EXECUTE FUNCTION audit.reject_agent_versions_mutation();

ALTER TABLE audit.agent_versions
    DROP CONSTRAINT IF EXISTS agent_versions_agent_id_content_hash_key,
    DROP CONSTRAINT IF EXISTS agent_versions_agent_id_git_commit_key;

ALTER TABLE audit.agent_versions
    ADD CONSTRAINT agent_versions_agent_id_git_commit_key
    UNIQUE (agent_id, git_commit);

COMMIT;
