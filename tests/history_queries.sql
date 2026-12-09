LOAD json;

INSERT INTO commits (host_id, commit_id, seq, generated_at, outcome) VALUES
('host:test', 'c1', 1, '2026-11-30 23:59:50+00', 'accepted'),
('host:test', 'c2', 2, '2026-11-30 23:59:56+00', 'accepted'),
('host:test', 'c3', 3, '2026-12-01 00:00:02+00', 'accepted'),
('host:test', 'c4', 4, '2026-12-01 00:00:08+00', 'accepted'),
('host:test', 'c5', 5, '2026-12-01 00:00:14+00', 'accepted'),
('host:test', 'c6', 6, '2026-12-01 00:00:20+00', 'accepted');

INSERT INTO observations
    (host_id, commit_id, observation_index, component_id, metric, observed_at,
     status, value_type, value_integer, value_float, value_boolean, value_json, unit)
VALUES
('host:test','c1',1,'network_interface:em0','net_rx_bytes','2026-11-30 23:59:50+00','observed','integer',100,NULL,NULL,NULL,'bytes'),
('host:test','c2',1,'network_interface:em0','net_rx_bytes','2026-11-30 23:59:56+00','observed','integer',160,NULL,NULL,NULL,'bytes'),
('host:test','c3',1,'network_interface:em0','net_rx_bytes','2026-12-01 00:00:02+00','unknown', 'integer',NULL,NULL,NULL,NULL,'bytes'),
('host:test','c4',1,'network_interface:em0','net_rx_bytes','2026-12-01 00:00:08+00','observed','integer',240,NULL,NULL,NULL,'bytes'),
('host:test','c5',1,'network_interface:em0','net_rx_bytes','2026-12-01 00:00:14+00','observed','integer',20,NULL,NULL,NULL,'bytes'),
('host:test','c6',1,'network_interface:em0','net_rx_bytes','2026-12-01 00:00:20+00','observed','integer',50,NULL,NULL,NULL,'bytes'),
('host:test','c1',2,'host:test','board_temperature','2026-11-30 23:59:50+00','observed','number',NULL,20.0,NULL,NULL,'celsius');

INSERT INTO attributes (host_id, commit_id, entity_id, attribute, observed_at, status, value)
VALUES
('host:test','c1','host:test','kernel_release','2026-11-30 23:59:50+00','observed','"a"'::JSON),
('host:test','c2','host:test','kernel_release','2026-11-30 23:59:56+00','observed','"b"'::JSON),
('host:test','c3','host:test','kernel_release','2026-12-01 00:00:02+00','observed','"b"'::JSON);

SELECT CASE WHEN abs((SELECT rate_per_second FROM history_counter_rates WHERE commit_id='c2') - 10.0) < 1e-9
            THEN true ELSE error('counter rate incorrect') END;
SELECT CASE WHEN (SELECT gap_reason FROM history_counter_rates WHERE commit_id='c3') = 'unknown'
            AND (SELECT gap_reason FROM history_counter_rates WHERE commit_id='c4') = 'after_unknown'
            AND (SELECT rate_per_second FROM history_counter_rates WHERE commit_id='c4') IS NULL
            THEN true ELSE error('unknown counter sample did not create a gap') END;
SELECT CASE WHEN (SELECT gap_reason FROM history_counter_rates WHERE commit_id='c5') = 'counter_reset'
            AND (SELECT rate_per_second FROM history_counter_rates WHERE commit_id='c5') IS NULL
            AND abs((SELECT rate_per_second FROM history_counter_rates WHERE commit_id='c6') - 5.0) < 1e-9
            THEN true ELSE error('counter reset handling incorrect') END;
SELECT CASE WHEN (SELECT count(*) FROM history_attribute_changes) = 1
            AND (SELECT from_value FROM history_attribute_changes) = '"a"'::JSON
            AND (SELECT to_value FROM history_attribute_changes) = '"b"'::JSON
            THEN true ELSE error('attribute change derivation incorrect') END;
SELECT CASE WHEN (SELECT count(*) FROM history_series_monthly WHERE metric='net_rx_bytes' AND month='2026-11') = 2
            AND (SELECT count(*) FROM history_series_monthly WHERE metric='net_rx_bytes' AND month='2026-12') = 4
            AND (SELECT count(*) FROM history_series_monthly WHERE metric='board_temperature') = 1
            THEN true ELSE error('monthly series grouping incorrect') END;

