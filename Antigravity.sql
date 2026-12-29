-- Usage Monitor ledger v1. Project only numeric slots, never the raw accounting or detail records.
WITH root AS (
    SELECT lower_id,
           CASE WHEN json_valid(meta_json) AND json_type(meta_json, '$.subagentRefs') = 'array'
                THEN json_extract(meta_json, '$.subagentRefs') END AS roster,
           coalesce((SELECT json_extract(accounting_json, '$[1]') FROM steps
                     WHERE steps.cascade_id = conversations.cascade_id AND pos = 0
                       AND json_valid(accounting_json) AND json_type(accounting_json, '$[1]') = 'integer'), 0) AS started
    FROM conversations
    WHERE lower_id = lower(?1) AND cascade_id = ?1 COLLATE NOCASE AND is_archived = 0
      AND (SELECT value FROM ledger_meta WHERE key = 'schema_version') = '1'
), refs AS (
    -- The monitor merges the native Swarm roster into subagentRefs alongside ordinary subagents.
    SELECT lower(json_extract(ref.value, '$.cascadeId')) AS id,
           lower(trim(json_extract(ref.value, '$.typeName'))) AS kind,
           replace(lower(trim(json_extract(ref.value, '$.role'))), ' (', '(') AS role
    FROM root, json_each(root.roster) AS ref
    WHERE ref.type = 'object'
), links AS (
    SELECT id, kind IN ('worker', 'swarm_worker') OR role GLOB 'swarm worker(?*)' AS worker
    FROM refs WHERE coalesce(kind, '') <> 'side_question'
    UNION ALL
    -- Workers can reach the ledger before the roster. Bound reverse lookups by the indexed write time.
    SELECT c.lower_id, 0 FROM root CROSS JOIN conversations c
    WHERE c.updated_at_ms >= root.started AND c.is_archived = 0 AND json_valid(c.meta_json)
      AND coalesce(nullif(lower(json_extract(c.meta_json, '$.rootConversationId')), ''),
                   lower(json_extract(c.meta_json, '$.parentConversationId'))) = root.lower_id
      AND NOT EXISTS (SELECT 1 FROM refs WHERE id = c.lower_id)
), members AS (
    SELECT lower_id FROM root
    UNION
    SELECT c.lower_id
    FROM links JOIN conversations c ON c.lower_id = links.id
    WHERE c.is_archived = 0 AND c.lower_id <> lower(?1) AND json_valid(c.meta_json)
      AND coalesce(json_extract(c.meta_json, '$.isSideQuestion'), 0) = 0
      AND coalesce(lower(trim(json_extract(c.meta_json, '$.subagentSpec.typeName'))), '') <> 'side_question'
      AND coalesce(nullif(lower(json_extract(c.meta_json, '$.rootConversationId')), ''),
                   nullif(lower(json_extract(c.meta_json, '$.parentConversationId')), ''), lower(?1)) = lower(?1)
      AND (links.worker
           OR lower(trim(json_extract(c.meta_json, '$.subagentSpec.typeName'))) IN ('worker', 'swarm_worker')
           OR replace(lower(trim(json_extract(c.meta_json, '$.subagentSpec.role'))), ' (', '(') GLOB 'swarm worker(?*)')
), requests AS (
    -- Slots 9–11 are uncached input, cached input and output (including reasoning).
    SELECT lower_id, pos, step_count,
           CASE WHEN json_type(accounting_json, '$[1]') = 'integer'
                     AND json_extract(accounting_json, '$[1]') BETWEEN 1 AND 9007199254740991
                THEN json_extract(accounting_json, '$[1]') END AS created,
           json_extract(accounting_json, '$[2]') AS flags,
           json_extract(accounting_json, '$[9]') AS fresh,
           json_extract(accounting_json, '$[10]') AS cached,
           json_extract(accounting_json, '$[11]') AS generated,
           -- Measurement v4 stores full request seconds, output tokens/s and native TTFT seconds.
           CASE WHEN json_extract(accounting_json, '$[18]') = 4
                     AND json_type(accounting_json, '$[14]') IN ('integer', 'real')
                     AND json_extract(accounting_json, '$[14]') >= 0.5
                     AND json_type(accounting_json, '$[15]') IN ('integer', 'real')
                THEN json_extract(accounting_json, '$[15]') END AS rate,
           CASE WHEN lower_id = lower(?1) AND json_extract(accounting_json, '$[18]') = 4
                     AND json_type(accounting_json, '$[16]') IN ('integer', 'real')
                THEN json_extract(accounting_json, '$[16]') END AS ttft,
           CASE WHEN lower_id = lower(?1) AND json_valid(detail_json) AND json_type(detail_json, '$.turnIndex') = 'integer'
                THEN json_extract(detail_json, '$.turnIndex') END AS turn,
           CASE WHEN lower_id = lower(?1) AND json_valid(detail_json) AND json_type(detail_json, '$.isTurnStart') = 'true' THEN 1 ELSE 0 END AS starts,
           CASE WHEN lower_id = lower(?1) AND json_valid(detail_json) AND json_type(detail_json, '$.estimatedContextTokens') = 'integer'
                THEN json_extract(detail_json, '$.estimatedContextTokens') END AS used,
           CASE WHEN lower_id = lower(?1) AND json_valid(detail_json) AND json_type(detail_json, '$.reportedContextLimitTokens') = 'integer'
                THEN json_extract(detail_json, '$.reportedContextLimitTokens') END AS capacity
    FROM conversations JOIN steps USING (cascade_id)
    WHERE lower_id IN (SELECT lower_id FROM members) AND lower(cascade_id) = lower_id
      AND json_valid(accounting_json)
      AND pos BETWEEN 0 AND step_count - 1
      AND json_array_length(accounting_json) IN (21, 22)
      AND json_type(accounting_json, '$[2]') = 'integer'
      AND json_type(accounting_json, '$[9]') = 'integer'
      AND json_type(accounting_json, '$[10]') = 'integer'
      AND json_type(accounting_json, '$[11]') = 'integer'
), totals AS (
    -- Reverted (64) and failed (128) steps are billed but cannot describe the current branch.
    SELECT lower_id, sum(fresh + cached + generated) AS tokens,
           max(CASE WHEN flags & 192 = 0 THEN pos END) AS last_pos,
           max(CASE WHEN flags & 192 = 0 THEN turn END) AS turns,
           max(CASE WHEN flags & 192 = 0 AND starts THEN pos END) AS turn_start,
           sum(CASE WHEN flags & 192 = 0 THEN flags & 1 END) AS compactions
    FROM requests GROUP BY lower_id, step_count
    HAVING count(*) = step_count AND min(fresh) >= 0 AND min(cached) >= 0 AND min(generated) >= 0
       AND min(flags) >= 0 AND max(flags) <= 255 AND tokens BETWEEN 0 AND 9007199254740991
), samples AS (
    SELECT requests.* FROM requests JOIN totals USING (lower_id) WHERE lower_id = lower(?1)
), prompt AS (
    -- An image (2), undo (64) or failed attempt (128) must not replace the latest prompt.
    SELECT fresh + cached AS input, 1.0 * cached / (fresh + cached) AS hit
    FROM samples WHERE flags & 194 = 0 AND fresh + cached > 0
    ORDER BY pos DESC LIMIT 1
), speeds AS (
    -- Only the current conversation's latest step may report a compaction speed.
    SELECT lower_id, pos, created, rate FROM requests JOIN totals USING (lower_id)
    WHERE flags & 194 = 0 AND flags & 4 != 0 AND rate BETWEEN 0.05 AND 2 * generated
      AND (flags & 1 = 0 OR (lower_id = lower(?1) AND pos = last_pos))
), main_speed AS (
    SELECT rate, created FROM speeds WHERE lower_id = lower(?1) ORDER BY created DESC, pos DESC LIMIT 1
), worker_speed AS (
    -- Positions are local to each worker. Only compare timestamped requests across conversations.
    SELECT rate, created FROM speeds WHERE lower_id <> lower(?1) AND created IS NOT NULL
    ORDER BY created DESC, lower_id, pos DESC LIMIT 1
)
SELECT json_object(
    -- Match the monitor's independent last-known values. TTFT may arrive before completion (4).
    'tps', CASE WHEN worker_speed.created >= coalesce(main_speed.created, 0) THEN worker_speed.rate ELSE main_speed.rate END,
    'swarmTps', worker_speed.rate,
    'tpsFromSwarm', CASE WHEN worker_speed.created >= coalesce(main_speed.created, 0) THEN 1 END,
    'firstTokenMs', (SELECT CAST(round(1000.0 * ttft) AS INTEGER) FROM samples
                     WHERE flags & 194 = 0 AND ttft BETWEEN 0 AND 9007199254740
                     ORDER BY pos DESC LIMIT 1),
    'sessionTokens', nullif(tokens, 0),
    'input', prompt.input,
    'output', (SELECT nullif(sum(generated), 0) FROM samples
               WHERE flags & 192 = 0 AND pos >= turn_start
               HAVING count(turn) = count(*) AND min(turn) = turns AND max(turn) = turns
                  AND turns BETWEEN 1 AND 9007199254740991),
    'cache', prompt.hit,
    'turns', CASE WHEN turns BETWEEN 1 AND 9007199254740991 THEN turns END,
    'compactions', CASE WHEN compactions > 0 OR turn_start IS NOT NULL THEN compactions END,
    'contextTokens', CASE WHEN used BETWEEN 1 AND 9007199254740991 THEN used END,
    'window', CASE WHEN capacity BETWEEN 1 AND 9007199254740991 THEN capacity END,
    'context', CASE WHEN used BETWEEN 1 AND capacity AND capacity <= 9007199254740991 THEN 1.0 * used / capacity END
)
FROM root LEFT JOIN totals USING (lower_id) LEFT JOIN samples ON pos = last_pos LEFT JOIN prompt ON true
LEFT JOIN main_speed ON true LEFT JOIN worker_speed ON true
WHERE tokens IS NOT NULL OR worker_speed.rate IS NOT NULL
