-- Usage Monitor ledger v1. Project only numeric slots, never the raw accounting or detail records.
-- Slots 9–11 are uncached input, cached input and output (including reasoning).
WITH samples AS (
    SELECT pos, step_count,
           json_extract(accounting_json, '$[2]') AS flags,
           json_extract(accounting_json, '$[9]') AS fresh,
           json_extract(accounting_json, '$[10]') AS cached,
           json_extract(accounting_json, '$[11]') AS generated,
           CASE WHEN json_valid(detail_json) AND json_type(detail_json, '$.turnIndex') = 'integer'
                THEN json_extract(detail_json, '$.turnIndex') END AS turn,
           CASE WHEN json_valid(detail_json) AND json_type(detail_json, '$.isTurnStart') = 'true' THEN 1 ELSE 0 END AS starts,
           CASE WHEN json_valid(detail_json) AND json_type(detail_json, '$.estimatedContextTokens') = 'integer'
                THEN json_extract(detail_json, '$.estimatedContextTokens') END AS used,
           CASE WHEN json_valid(detail_json) AND json_type(detail_json, '$.reportedContextLimitTokens') = 'integer'
                THEN json_extract(detail_json, '$.reportedContextLimitTokens') END AS capacity
    FROM conversations JOIN steps USING (cascade_id)
    WHERE lower_id = lower(?1) AND cascade_id = ?1 COLLATE NOCASE AND is_archived = 0
      AND (SELECT value FROM ledger_meta WHERE key = 'schema_version') = '1'
      AND pos BETWEEN 0 AND step_count - 1
      AND json_array_length(accounting_json) IN (21, 22)
      AND json_type(accounting_json, '$[2]') = 'integer'
      AND json_type(accounting_json, '$[9]') = 'integer'
      AND json_type(accounting_json, '$[10]') = 'integer'
      AND json_type(accounting_json, '$[11]') = 'integer'
), totals AS (
    -- Reverted (64) and failed (128) steps are billed but cannot describe the current branch.
    SELECT sum(fresh + cached + generated) AS tokens,
           max(CASE WHEN flags & 192 = 0 THEN pos END) AS last_pos,
           max(CASE WHEN flags & 192 = 0 THEN turn END) AS turns,
           max(CASE WHEN flags & 192 = 0 AND starts THEN pos END) AS turn_start,
           sum(CASE WHEN flags & 192 = 0 THEN flags & 1 END) AS compactions
    FROM samples GROUP BY step_count
    HAVING count(*) = step_count AND min(fresh) >= 0 AND min(cached) >= 0 AND min(generated) >= 0
       AND min(flags) >= 0 AND max(flags) <= 255 AND tokens BETWEEN 0 AND 9007199254740991
)
-- The monitor also writes zero for missing cache and context readings. Do not infer a window size.
SELECT json_object(
    'sessionTokens', nullif(tokens, 0),
    'input', CASE WHEN fresh + cached > 0 THEN fresh + cached END,
    'output', (SELECT nullif(sum(generated), 0) FROM samples
               WHERE flags & 192 = 0 AND pos >= turn_start
               HAVING count(turn) = count(*) AND min(turn) = turns AND max(turn) = turns
                  AND turns BETWEEN 1 AND 9007199254740991),
    'cache', CASE WHEN cached > 0 THEN 1.0 * cached / (fresh + cached) END,
    'turns', CASE WHEN turns BETWEEN 1 AND 9007199254740991 THEN turns END,
    'compactions', CASE WHEN compactions > 0 OR turn_start IS NOT NULL THEN compactions END,
    'contextTokens', CASE WHEN used BETWEEN 1 AND 9007199254740991 THEN used END,
    'window', CASE WHEN capacity BETWEEN 1 AND 9007199254740991 THEN capacity END,
    'context', CASE WHEN used BETWEEN 1 AND capacity AND capacity <= 9007199254740991 THEN 1.0 * used / capacity END
)
FROM totals LEFT JOIN samples ON pos = last_pos
