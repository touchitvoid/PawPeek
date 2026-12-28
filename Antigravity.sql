-- Usage Monitor ledger v1. Project only numeric slots, never the raw accounting or detail records.
-- Slots 9–11 are uncached input, cached input and output (including reasoning).
WITH samples AS (
    SELECT pos, step_count,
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
           CASE WHEN json_extract(accounting_json, '$[18]') = 4
                     AND json_type(accounting_json, '$[16]') IN ('integer', 'real')
                THEN json_extract(accounting_json, '$[16]') END AS ttft,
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
), prompt AS (
    -- An image (2), undo (64) or failed attempt (128) must not replace the latest prompt.
    SELECT fresh + cached AS input, 1.0 * cached / (fresh + cached) AS hit
    FROM samples WHERE flags & 194 = 0 AND fresh + cached > 0
    ORDER BY pos DESC LIMIT 1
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
SELECT json_object(
    -- Match the monitor's independent last-known values. TTFT may arrive before completion (4).
    -- A completed compaction (1) can report its own speed but is not a fallback sample.
    'tps', (SELECT rate FROM samples WHERE flags & 194 = 0 AND flags & 4 != 0
            AND (flags & 1 = 0 OR pos = last_pos) AND rate BETWEEN 0.05 AND 2 * generated
            ORDER BY pos DESC LIMIT 1),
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
FROM totals LEFT JOIN samples ON pos = last_pos LEFT JOIN prompt ON true
