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
--   `mimic-iv-412215.hosp.derived_oxygen_delivery`
--
-- PROVENANCE
--   Adapted from the MIT-LCP MIMIC-IV oxygen_delivery concept and materialised
--   locally, with deterministic ordering matching the current concept logic.
--
-- REFERENCE RESULTS — THESIS EXTRACTION
--   rows = 601,546
--   distinct subject_id/charttime = 601,546
--   null stay_id = 0

-- 1. INVARIANT: grain and required identifiers.
SELECT
  COUNT(*) AS row_count,
  COUNT(DISTINCT FORMAT('%d|%s', subject_id, CAST(charttime AS STRING)))
    AS distinct_subject_charttime,
  COUNTIF(subject_id IS NULL) AS null_subject_id_rows,
  COUNTIF(charttime IS NULL) AS null_charttime_rows,
  COUNTIF(stay_id IS NULL) AS null_stay_id_rows
FROM `mimic-iv-412215.hosp.derived_oxygen_delivery`;

-- 2. INVARIANT: no duplicate output rows at the implemented grain.
SELECT COUNT(*) AS duplicate_subject_charttime_keys
FROM (
  SELECT subject_id, charttime
  FROM `mimic-iv-412215.hosp.derived_oxygen_delivery`
  GROUP BY subject_id, charttime
  HAVING COUNT(*) > 1
);

-- 3. DISTRIBUTION: number of simultaneously retained delivery devices.
SELECT
  COUNTIF(o2_delivery_device_1 IS NOT NULL) AS rows_with_device_1,
  COUNTIF(o2_delivery_device_2 IS NOT NULL) AS rows_with_device_2,
  COUNTIF(o2_delivery_device_3 IS NOT NULL) AS rows_with_device_3,
  COUNTIF(o2_delivery_device_4 IS NOT NULL) AS rows_with_device_4
FROM `mimic-iv-412215.hosp.derived_oxygen_delivery`;
