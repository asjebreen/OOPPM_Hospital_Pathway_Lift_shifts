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
--   `mimic-iv-412215.hosp.common_patients_demographics`
--
-- REFERENCE RESULTS — THESIS EXTRACTION
--   admissions_rows = feature_rows = distinct_hadm_ids = 431,231
--   null_age_group_rows = 0
--
--   age_group:
--     18-27 31,141; 28-37 43,521; 38-47 46,418; 48-57 72,046;
--     58-67 84,064; 68-77 72,687; 78-87 55,756; 88+ 25,598.
--
-- MIMIC NOTE
--   MIMIC-IV de-identification top-codes very old patients; exact ages in the
--   oldest group cannot be reconstructed.

-- 1. INVARIANT: one row per admission.
SELECT
  (SELECT COUNT(*) FROM `mimic-iv-412215.hosp.admissions`) AS admissions_rows,
  COUNT(*) AS feature_rows,
  COUNT(DISTINCT hadm_id) AS distinct_hadm_ids,
  COUNTIF(age_group IS NULL) AS null_age_group_rows
FROM `mimic-iv-412215.hosp.common_patient_demographics`;

-- 2. INVARIANT: duplicate hadm_id values should be zero.
SELECT COUNT(*) AS duplicate_hadm_ids
FROM (
  SELECT hadm_id
  FROM `mimic-iv-412215.hosp.common_patient_demographics`
  GROUP BY hadm_id
  HAVING COUNT(*) > 1
);

-- 3. DISTRIBUTIONS.
SELECT age_group, COUNT(*) AS n
FROM `mimic-iv-412215.hosp.common_patient_demographics`
GROUP BY age_group
ORDER BY age_group;

SELECT race, COUNT(*) AS n
FROM `mimic-iv-412215.hosp.common_patient_demographics`
GROUP BY race
ORDER BY n DESC;

SELECT insurance, COUNT(*) AS n
FROM `mimic-iv-412215.hosp.common_patient_demographics`
GROUP BY insurance
ORDER BY n DESC;

SELECT marital_status, COUNT(*) AS n
FROM `mimic-iv-412215.hosp.common_patient_demographics`
GROUP BY marital_status
ORDER BY n DESC;
