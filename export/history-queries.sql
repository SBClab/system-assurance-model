-- Derived views over the verified, append-only tables in history-schema.sql.
-- Unknown rows stay in the ordering so they break a counter rate/change chain.
LOAD json;

CREATE OR REPLACE VIEW history_counter_rates AS
WITH ordered AS (
    SELECT
        o.host_id, o.commit_id, o.observation_index, o.component_id, o.metric,
        o.observed_at, o.status, o.value_type, o.value_integer, o.value_float,
        o.value_boolean, o.value_json,
        o.unit, o.collection_interval_s,
        lag(o.observed_at) OVER w AS previous_at,
        lag(o.status) OVER w AS previous_status,
        lag(o.value_integer) OVER w AS previous_integer,
        lag(o.value_float) OVER w AS previous_float,
        lag(o.value_type) OVER w AS previous_type
    FROM observations o
    JOIN telemetry_metric_types t USING (metric)
    WHERE t.kind = 'counter'
    WINDOW w AS (
        PARTITION BY o.host_id, o.component_id, o.metric
        ORDER BY o.observed_at, o.commit_id, o.observation_index
    )
)
SELECT
    host_id, commit_id, observation_index, component_id, metric,
    observed_at, status, value_type, value_integer, value_float,
    value_boolean, value_json, unit,
    collection_interval_s,
    CASE
        WHEN status <> 'unknown'
         AND previous_status <> 'unknown'
         AND previous_at IS NOT NULL
         AND observed_at > previous_at
         AND value_type = previous_type
         AND CASE value_type
               WHEN 'integer' THEN value_integer >= previous_integer
               WHEN 'number' THEN value_float >= previous_float
               ELSE false
             END
        THEN CASE value_type
               WHEN 'integer' THEN (value_integer - previous_integer)::DOUBLE
               WHEN 'number' THEN value_float - previous_float
             END / date_diff('microsecond', previous_at, observed_at) * 1000000.0
        ELSE NULL
    END AS rate_per_second,
    CASE
        WHEN status = 'unknown' THEN 'unknown'
        WHEN previous_at IS NULL THEN 'first_sample'
        WHEN previous_status = 'unknown' THEN 'after_unknown'
        WHEN observed_at <= previous_at THEN 'non_increasing_time'
        WHEN value_type <> previous_type THEN 'type_changed'
        WHEN value_type = 'integer' AND value_integer < previous_integer THEN 'counter_reset'
        WHEN value_type = 'number' AND value_float < previous_float THEN 'counter_reset'
        ELSE NULL
    END AS gap_reason
FROM ordered;

CREATE OR REPLACE VIEW history_attribute_changes AS
WITH ordered AS (
    SELECT
        a.host_id, a.commit_id, c.seq, a.entity_id, a.attribute,
        a.observed_at, a.status, a.value,
        lag(a.status) OVER w AS previous_status,
        lag(a.value) OVER w AS previous_value,
        lag(a.commit_id) OVER w AS previous_commit_id,
        lag(a.observed_at) OVER w AS previous_at
    FROM attributes a
    JOIN commits c USING (host_id, commit_id)
    WINDOW w AS (
        PARTITION BY a.host_id, a.entity_id, a.attribute
        ORDER BY c.seq NULLS LAST, a.observed_at, a.commit_id
    )
)
SELECT host_id, entity_id, attribute, value,
       previous_value AS from_value, value AS to_value,
       previous_commit_id AS from_commit, commit_id AS to_commit,
       previous_at AS from_at, observed_at AS to_at
FROM ordered
WHERE status <> 'unknown'
  AND previous_status <> 'unknown'
  AND previous_status IS NOT NULL
  AND value IS DISTINCT FROM previous_value;

-- One typed row per observation, labelled by UTC calendar month. Counter rate
-- gaps remain rows with NULL rate and an explicit gap_reason.
CREATE OR REPLACE VIEW history_series_monthly AS
SELECT
    r.host_id, r.component_id, r.metric,
    strftime(r.observed_at AT TIME ZONE 'UTC', '%Y-%m') AS month,
    r.observed_at, r.commit_id, r.observation_index, r.status,
    r.value_type, r.value_integer, r.value_float, r.value_boolean,
    r.value_json, r.unit, r.rate_per_second, r.gap_reason
FROM history_counter_rates r
UNION ALL
SELECT
    o.host_id, o.component_id, o.metric,
    strftime(o.observed_at AT TIME ZONE 'UTC', '%Y-%m') AS month,
    o.observed_at, o.commit_id, o.observation_index, o.status,
    o.value_type, o.value_integer, o.value_float, o.value_boolean,
    o.value_json, o.unit, NULL::DOUBLE AS rate_per_second,
    CASE WHEN o.status = 'unknown' THEN 'unknown' ELSE NULL END AS gap_reason
FROM observations o
    JOIN telemetry_metric_types t USING (metric)
WHERE t.kind <> 'counter';

