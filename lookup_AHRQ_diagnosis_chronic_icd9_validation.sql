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
--   `mimic-iv-412215.hosp.lookup_AHRQ_diagnosis_chronic_icd9`
--
-- DEFINITION
--   AHRQ CCI 2015 chronic ICD-9-CM codes mapped to single-level CCS 2015.
--
-- REFERENCE RESULT FROM SOURCE FILES
--   rows = 4,584
--   distinct ICD codes = 4,584
--   duplicate ICD-code/category pairs = 0
--
-- The 4,584-code count is tied to the stated AHRQ source release, rather than
-- to the MIMIC-IV cohort.

-- 1. Cardinality and null checks.
SELECT
  COUNT(*) AS row_count,
  COUNT(DISTINCT ICD_Code) AS distinct_icd_codes,
  COUNTIF(ICD_Code IS NULL OR TRIM(ICD_Code) = '') AS null_or_blank_icd_codes,
  COUNTIF(Category IS NULL OR TRIM(Category) = '') AS null_or_blank_categories
FROM `mimic-iv-412215.hosp.lookup_AHRQ_diagnosis_chronic_icd9`;

-- 2. INVARIANT: duplicate code/category mappings should be zero.
SELECT COUNT(*) AS duplicate_code_category_pairs
FROM (
  SELECT ICD_Code, Category
  FROM `mimic-iv-412215.hosp.lookup_AHRQ_diagnosis_chronic_icd9`
  GROUP BY ICD_Code, Category
  HAVING COUNT(*) > 1
);

-- 3. ICD-9 CCS mapping should be one category per retained code.
--    Expected for this source: zero codes mapped to more than one category.
SELECT COUNT(*) AS codes_with_multiple_categories
FROM (
  SELECT ICD_Code
  FROM `mimic-iv-412215.hosp.lookup_AHRQ_diagnosis_chronic_icd9`
  GROUP BY ICD_Code
  HAVING COUNT(DISTINCT Category) > 1
);
