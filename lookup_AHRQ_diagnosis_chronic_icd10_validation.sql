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
--   `mimic-iv-412215.hosp.lookup_AHRQ_diagnosis_chronic_icd10`
--
-- DEFINITION
--   AHRQ CCIR v2026.1 chronic ICD-10-CM codes mapped to all associated
--   CCSR v2026.1 categories.
--
-- REFERENCE RESULT FROM SOURCE FILES
--   rows = 15,346
--   distinct ICD codes = 12,955
--   duplicate ICD-code/category pairs = 0
--
-- Multiple rows per ICD code are EXPECTED because an ICD-10-CM code may map
-- to more than one CCSR category.

-- 1. Cardinality and null checks.
SELECT
  COUNT(*) AS row_count,
  COUNT(DISTINCT ICD_Code) AS distinct_icd_codes,
  COUNT(DISTINCT Category) AS distinct_categories,
  COUNTIF(ICD_Code IS NULL OR TRIM(ICD_Code) = '') AS null_or_blank_icd_codes,
  COUNTIF(Category IS NULL OR TRIM(Category) = '') AS null_or_blank_categories
FROM `mimic-iv-412215.hosp.lookup_AHRQ_diagnosis_chronic_icd10`;

-- 2. INVARIANT: duplicate code/category mappings should be zero.
SELECT COUNT(*) AS duplicate_code_category_pairs
FROM (
  SELECT ICD_Code, Category
  FROM `mimic-iv-412215.hosp.lookup_AHRQ_diagnosis_chronic_icd10`
  GROUP BY ICD_Code, Category
  HAVING COUNT(*) > 1
);

-- 3. DISTRIBUTION: quantify the intentional many-to-many CCSR mapping.
SELECT
  COUNT(*) AS codes_with_multiple_categories,
  MAX(category_count) AS maximum_categories_for_one_code
FROM (
  SELECT ICD_Code, COUNT(DISTINCT Category) AS category_count
  FROM `mimic-iv-412215.hosp.lookup_AHRQ_diagnosis_chronic_icd10`
  GROUP BY ICD_Code
  HAVING COUNT(DISTINCT Category) > 1
);
