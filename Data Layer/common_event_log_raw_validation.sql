-- ============================================================================
-- TABLE VALIDATION SCRIPT
-- Project: PhD thesis — OOPPM in healthcare
-- Platform: Google BigQuery / MIMIC-IV
-- ============================================================================
-- PURPOSE
--   Independently validates the materialised table named below.
--
-- REPRODUCIBILITY PRINCIPLE
--   Checks labelled INVARIANT should normally return zero failures or the
--   stated structural relationship regardless of the MIMIC-IV release.
--   Checks labelled DISTRIBUTION are descriptive diagnostics and should not be
--   treated as hard thresholds without inspecting the underlying records.
--
-- REFERENCE RESULTS
--   Values documented below are the results observed in the thesis extraction.
--   They are provided as a reproducibility benchmark. MIMIC-dependent row
--   counts may change if a different MIMIC-IV release or preprocessing scope
--   is used.
-- ============================================================================

-- TABLE
--   `mimic-iv-412215.hosp.common_event_log_raw`
--
-- REFERENCE RESULTS — FINAL THESIS EXTRACTION
--   rows = 1,560,787; cases = 431,231
--   null timestamps = 0; null outtimes = 0; negative durations = 0
--   cases without exactly one discharge = 0
--   discharge not terminal = 0
--   non-contiguous sequence cases = 0
--   events ending after terminal discharge = 0
--
-- FINAL POST-DISCHARGE REPAIR RESULTS
--   shifted discharge cases = 2,752
--   min shift = 0 min (integer-minute truncation for sub-minute shift)
--   median shift = 244 min
--   max shift = 10,004 min (< exact seven-day limit of 10,080 min)
--
-- SOURCE ANOMALY AUDIT
--   2,769 admissions contain a transfer start after recorded dischtime:
--     2,751 have all such starts within 7 days;
--     18 contain at least one start beyond 7 days.
--   Event level:
--     3,131 starts within the exact 7-day window;
--     18 starts beyond it.
--
-- The seven-day continuation rule is study-specific data repair, not an
-- official MIMIC-IV definition.

-- 1. INVARIANT: cardinality and basic temporal validity.
SELECT
  COUNT(*) AS row_count,
  COUNT(DISTINCT hadm_id) AS cases,
  COUNTIF(timestamp IS NULL) AS null_timestamps,
  COUNTIF(outtime IS NULL) AS null_outtimes,
  COUNTIF(outtime < timestamp) AS negative_duration_events
FROM `mimic-iv-412215.hosp.common_event_log_raw`;

-- 2. INVARIANT: one terminal discharge and contiguous sequence per case.
SELECT
  COUNTIF(discharge_count != 1) AS cases_without_exactly_one_discharge,
  COUNTIF(last_activity != 'Discharged') AS discharge_not_terminal,
  COUNTIF(min_seq != 1 OR max_seq != n OR distinct_seq != n)
    AS noncontiguous_sequence_cases
FROM (
  SELECT
    hadm_id,
    COUNT(*) AS n,
    COUNTIF(activity = 'Discharged') AS discharge_count,
    ARRAY_AGG(activity ORDER BY seq DESC LIMIT 1)[OFFSET(0)] AS last_activity,
    MIN(seq) AS min_seq,
    MAX(seq) AS max_seq,
    COUNT(DISTINCT seq) AS distinct_seq
  FROM `mimic-iv-412215.hosp.common_event_log_raw`
  GROUP BY hadm_id
);

-- 3. INVARIANT: no event may extend beyond the reconstructed terminal discharge.
SELECT COUNT(*) AS events_ending_after_terminal_discharge
FROM `mimic-iv-412215.hosp.common_event_log_raw` e
JOIN (
  SELECT hadm_id, timestamp AS terminal_dischtime
  FROM `mimic-iv-412215.hosp.common_event_log_raw`
  WHERE activity = 'Discharged'
) d USING (hadm_id)
WHERE e.outtime > d.terminal_dischtime;

-- 4. DISTRIBUTION: effective-discharge shifts.
SELECT
  COUNTIF(el.timestamp > a.dischtime) AS shifted_discharge_cases,
  MIN(IF(el.timestamp > a.dischtime,
         TIMESTAMP_DIFF(el.timestamp, a.dischtime, MINUTE), NULL))
    AS min_shift_minutes,
  APPROX_QUANTILES(
    IF(el.timestamp > a.dischtime,
       TIMESTAMP_DIFF(el.timestamp, a.dischtime, MINUTE), NULL), 100
  )[OFFSET(50)] AS median_shift_minutes,
  MAX(IF(el.timestamp > a.dischtime,
         TIMESTAMP_DIFF(el.timestamp, a.dischtime, MINUTE), NULL))
    AS max_shift_minutes
FROM `mimic-iv-412215.hosp.common_event_log_raw` el
JOIN `mimic-iv-412215.hosp.admissions` a
  ON el.hadm_id = a.hadm_id
WHERE el.activity = 'Discharged';

-- 5. INVARIANT: the final effective discharge cannot exceed recorded discharge
--    by more than the exact seven-day continuation window.
SELECT COUNT(*) AS discharge_shifts_beyond_7d
FROM `mimic-iv-412215.hosp.common_event_log_raw` el
JOIN `mimic-iv-412215.hosp.admissions` a
  ON el.hadm_id = a.hadm_id
WHERE el.activity = 'Discharged'
  AND el.timestamp > TIMESTAMP_ADD(a.dischtime, INTERVAL 7 DAY);

-- 6. SOURCE ANOMALY AUDIT — admission level.
WITH affected AS (
  SELECT
    t.hadm_id,
    COUNTIF(
      t.intime > a.dischtime
      AND t.intime <= TIMESTAMP_ADD(a.dischtime, INTERVAL 7 DAY)
    ) > 0 AS has_within_7d,
    COUNTIF(t.intime > TIMESTAMP_ADD(a.dischtime, INTERVAL 7 DAY)) > 0
      AS has_beyond_7d
  FROM `mimic-iv-412215.hosp.transfers` t
  JOIN `mimic-iv-412215.hosp.admissions` a
    ON t.hadm_id = a.hadm_id
  WHERE t.hadm_id IS NOT NULL
    AND t.careunit IS NOT NULL
    AND t.careunit != 'Unknown'
    AND t.eventtype != 'discharge'
    AND t.intime > a.dischtime
  GROUP BY t.hadm_id
)
SELECT
  COUNT(*) AS affected_admissions,
  COUNTIF(has_within_7d AND NOT has_beyond_7d)
    AS all_postdischarge_starts_within_7d,
  COUNTIF(has_beyond_7d) AS at_least_one_start_beyond_7d
FROM affected;

-- 7. SOURCE ANOMALY AUDIT — event level.
SELECT
  COUNTIF(
    t.intime > a.dischtime
    AND t.intime <= TIMESTAMP_ADD(a.dischtime, INTERVAL 7 DAY)
  ) AS postdischarge_events_within_7d,
  COUNTIF(t.intime > TIMESTAMP_ADD(a.dischtime, INTERVAL 7 DAY))
    AS postdischarge_events_beyond_7d
FROM `mimic-iv-412215.hosp.transfers` t
JOIN `mimic-iv-412215.hosp.admissions` a
  ON t.hadm_id = a.hadm_id
WHERE t.hadm_id IS NOT NULL
  AND t.careunit IS NOT NULL
  AND t.careunit != 'Unknown'
  AND t.eventtype != 'discharge';
