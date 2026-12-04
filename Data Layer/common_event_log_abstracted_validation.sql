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
--   `mimic-iv-412215.hosp.common_event_log_abstracted`
--
-- EXPECTED ACTIVITY VOCABULARY
--   Emergency, ICU, Surgery, Recovery, Stepdown, Admission, Ward, Discharged.
--
-- REFERENCE RESULTS — FINAL THESIS EXTRACTION
--   rows = 1,560,787; cases = 431,231
--   null timestamps/outtimes = 0; negative durations = 0; unmapped events = 0
--   raw/abstracted structural mismatch rows = 0
--
-- EVENT COUNTS
--   Discharged 431,231
--   Emergency 376,790
--   Admission 260,538
--   Ward 242,740
--   Surgery 116,003
--   ICU 98,637
--   Recovery 23,230
--   Stepdown 11,618
--
-- FINAL DURATION DIAGNOSTIC (hours)
--   Emergency mean 7.709362, median 5.783333, max 493.0667
--   Admission mean 50.98038, median 21.7, max 3298.633
--   Ward mean 70.28679, median 44.56667, max 3865.733
--   Surgery mean 64.74414, median 43.2, max 3522.3
--   ICU mean 63.89235, median 36.03333, max 2184.317
--   Recovery mean 5.140255, median 2.4, max 154.3
--   Stepdown mean 73.11093, median 49.71667, max 1201.1
--
-- Long durations are not automatically invalid: several occur in genuinely
-- long admissions. Temporal consistency with the reconstructed case boundary,
-- rather than a global duration cap, is the governing validation rule.

-- 1. INVARIANT: basic structure and complete abstraction.
SELECT
  COUNT(*) AS row_count,
  COUNT(DISTINCT hadm_id) AS cases,
  COUNTIF(timestamp IS NULL) AS null_timestamps,
  COUNTIF(outtime IS NULL) AS null_outtimes,
  COUNTIF(outtime < timestamp) AS negative_duration_events,
  COUNTIF(STARTS_WITH(activity, 'UNMAPPED:')) AS unmapped_events
FROM `mimic-iv-412215.hosp.common_event_log_abstracted`;

-- 2. INVARIANT: vocabulary contains only the eight approved activities.
SELECT COUNT(*) AS unexpected_activity_rows
FROM `mimic-iv-412215.hosp.common_event_log_abstracted`
WHERE activity NOT IN (
  'Emergency', 'ICU', 'Surgery', 'Recovery',
  'Stepdown', 'Admission', 'Ward', 'Discharged'
);

-- 3. DISTRIBUTION: activity counts.
SELECT activity, COUNT(*) AS events
FROM `mimic-iv-412215.hosp.common_event_log_abstracted`
GROUP BY activity
ORDER BY events DESC;

-- 4. INVARIANT: exactly one terminal discharge and contiguous sequence.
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
  FROM `mimic-iv-412215.hosp.common_event_log_abstracted`
  GROUP BY hadm_id
);

-- 5. INVARIANT: abstraction must preserve the raw event skeleton exactly.
SELECT COUNT(*) AS mismatch_rows
FROM (
  SELECT
    COALESCE(r.hadm_id, a.hadm_id) AS hadm_id,
    COALESCE(r.seq, a.seq) AS seq
  FROM `mimic-iv-412215.hosp.common_event_log_raw` r
  FULL OUTER JOIN `mimic-iv-412215.hosp.common_event_log_abstracted` a
    ON r.hadm_id = a.hadm_id
   AND r.seq = a.seq
   AND r.timestamp = a.timestamp
   AND r.outtime = a.outtime
   AND r.eventtype = a.eventtype
  WHERE r.hadm_id IS NULL OR a.hadm_id IS NULL
);

-- 6. DISTRIBUTION: duration by abstracted activity.
SELECT
  activity,
  COUNT(*) AS events,
  AVG(TIMESTAMP_DIFF(outtime, timestamp, MINUTE) / 60.0) AS mean_hours,
  APPROX_QUANTILES(
    TIMESTAMP_DIFF(outtime, timestamp, MINUTE) / 60.0, 100
  )[OFFSET(50)] AS median_hours,
  MAX(TIMESTAMP_DIFF(outtime, timestamp, MINUTE) / 60.0) AS max_hours
FROM `mimic-iv-412215.hosp.common_event_log_abstracted`
GROUP BY activity
ORDER BY events DESC;
