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
--   `mimic-iv-412215.hosp.lookup_AHRQ_procedures_surgery_icd9`
--
-- DEFINITION
--   ICD-9-CM procedure codes in AHRQ Procedure Classes 3 or 4:
--   major diagnostic/therapeutic procedures expected to require an operating
--   room. This is a major/operating-room procedure lookup, not a definition of
--   all surgery.
--
-- REFERENCE RESULT FROM AHRQ PROCEDURE CLASSES 2015
--   rows = 2,539
--   distinct ICD codes = 2,539
--   duplicate codes = 0

SELECT
  COUNT(*) AS row_count,
  COUNT(DISTINCT ICD_Code) AS distinct_icd_codes,
  COUNTIF(ICD_Code IS NULL OR TRIM(ICD_Code) = '') AS null_or_blank_icd_codes
FROM `mimic-iv-412215.hosp.lookup_AHRQ_procedures_surgery_icd9`;

-- INVARIANT: duplicate codes should be zero.
SELECT COUNT(*) AS duplicate_codes
FROM (
  SELECT ICD_Code
  FROM `mimic-iv-412215.hosp.lookup_AHRQ_procedures_surgery_icd9`
  GROUP BY ICD_Code
  HAVING COUNT(*) > 1
);
