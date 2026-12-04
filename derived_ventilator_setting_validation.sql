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
--   `mimic-iv-412215.hosp.derived_ventilator_setting`
--
-- PROVENANCE
--   Materialised locally from the MIT-LCP MIMIC-IV ventilator_setting concept.
--
-- REFERENCE RESULTS — THESIS EXTRACTION
--   rows = 1,006,127
--   distinct subject_id/charttime = 1,006,127
--   FiO2 outside 20–100 = 0
--   PEEP outside 0–100 = 0
--   null stay_id = 0

-- 1. INVARIANT: grain and cleaning ranges.
SELECT
  COUNT(*) AS row_count,
  COUNT(DISTINCT FORMAT('%d|%s', subject_id, CAST(charttime AS STRING)))
    AS distinct_subject_charttime,
  COUNTIF(subject_id IS NULL) AS null_subject_id_rows,
  COUNTIF(charttime IS NULL) AS null_charttime_rows,
  COUNTIF(stay_id IS NULL) AS null_stay_id_rows,
  COUNTIF(fio2 IS NOT NULL AND (fio2 < 20 OR fio2 > 100))
    AS fio2_out_of_range,
  COUNTIF(peep IS NOT NULL AND (peep < 0 OR peep > 100))
    AS peep_out_of_range
FROM `mimic-iv-412215.hosp.derived_ventilator_setting`;

-- 2. INVARIANT: no duplicate output rows at the implemented grain.
SELECT COUNT(*) AS duplicate_subject_charttime_keys
FROM (
  SELECT subject_id, charttime
  FROM `mimic-iv-412215.hosp.derived_ventilator_setting`
  GROUP BY subject_id, charttime
  HAVING COUNT(*) > 1
);
