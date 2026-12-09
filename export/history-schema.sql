LOAD json;

CREATE TABLE IF NOT EXISTS commits (
    host_id VARCHAR NOT NULL,
    commit_id VARCHAR NOT NULL,
    first_parent VARCHAR,
    seq BIGINT,
    generated_at TIMESTAMPTZ,
    outcome VARCHAR NOT NULL,
    findings JSON,
    verification_policy_revision VARCHAR,
    model_revision VARCHAR,
    PRIMARY KEY (host_id, commit_id),
    UNIQUE (host_id, seq)
);

CREATE TABLE IF NOT EXISTS observations (
    host_id VARCHAR NOT NULL,
    commit_id VARCHAR NOT NULL,
    observation_index INTEGER NOT NULL,
    component_id VARCHAR NOT NULL,
    metric VARCHAR NOT NULL,
    observed_at TIMESTAMPTZ NOT NULL,
    status VARCHAR NOT NULL,
    value_type VARCHAR NOT NULL,
    value_integer HUGEINT,
    value_float DOUBLE,
    value_boolean BOOLEAN,
    value_json JSON,
    unit VARCHAR,
    collection_interval_s INTEGER,
    unknown_reason VARCHAR,
    PRIMARY KEY (host_id, commit_id, observation_index)
);

CREATE TABLE IF NOT EXISTS attributes (
    host_id VARCHAR NOT NULL,
    commit_id VARCHAR NOT NULL,
    entity_id VARCHAR NOT NULL,
    attribute VARCHAR NOT NULL,
    observed_at TIMESTAMPTZ,
    status VARCHAR,
    value JSON,
    source VARCHAR,
    provenance VARCHAR,
    PRIMARY KEY (host_id, commit_id, entity_id, attribute)
);

CREATE TABLE IF NOT EXISTS checkpoints (
    host_id VARCHAR PRIMARY KEY,
    commit_id VARCHAR NOT NULL,
    seq BIGINT,
    updated_at TIMESTAMPTZ NOT NULL DEFAULT current_timestamp
);

-- Kept with the schema because SQL needs the registry's kind to distinguish
-- cumulative counters from integer gauges. Keep this list in sync with telemetry.pl.
CREATE TABLE IF NOT EXISTS telemetry_metric_types (
    metric VARCHAR PRIMARY KEY,
    value_type VARCHAR NOT NULL,
    kind VARCHAR NOT NULL
);

INSERT INTO telemetry_metric_types VALUES
    ('smart_passed', 'boolean', 'state'), ('smart_raw', 'object', 'raw'),
    ('temperature', 'number', 'gauge'), ('power_on_hours', 'integer', 'gauge'),
    ('reallocated_sectors', 'integer', 'gauge'), ('pending_sectors', 'integer', 'gauge'),
    ('uncorrectable_sectors', 'integer', 'gauge'), ('nvme_critical_warning', 'integer', 'state'),
    ('nvme_available_spare', 'integer', 'gauge'), ('nvme_percentage_used', 'integer', 'gauge'),
    ('nvme_media_errors', 'integer', 'counter'), ('disk_read_bytes', 'integer', 'counter'),
    ('disk_write_bytes', 'integer', 'counter'), ('disk_io_busy_ms', 'integer', 'counter'),
    ('cpu_temperature', 'number', 'gauge'), ('board_temperature', 'number', 'gauge'),
    ('load_average_1m', 'number', 'gauge'), ('load_average_5m', 'number', 'gauge'),
    ('load_average_15m', 'number', 'gauge'), ('uptime_seconds', 'integer', 'gauge'),
    ('memory_available_bytes', 'integer', 'gauge'), ('swap_used_bytes', 'integer', 'gauge'),
    ('net_rx_bytes', 'integer', 'counter'), ('net_tx_bytes', 'integer', 'counter'),
    ('net_rx_errors', 'integer', 'counter'), ('net_tx_errors', 'integer', 'counter'),
    ('net_rx_dropped', 'integer', 'counter'), ('net_tx_dropped', 'integer', 'counter')
ON CONFLICT (metric) DO UPDATE SET value_type=excluded.value_type, kind=excluded.kind;
