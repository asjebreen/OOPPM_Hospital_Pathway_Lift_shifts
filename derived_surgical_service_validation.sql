-- ============================================================================
-- derived_surgical_service_validation
-- Validation for: `mimic-iv-412215.hosp.derived_surgical_service`
-- ============================================================================
-- Unless explicitly marked descriptive, violation/mismatch counts should be 0.
-- No aggregate COUNT(DISTINCT ...) operations are used.
-- ============================================================================

-- 1. Source grain and required values
WITH grain AS (
  SELECT hadm_id, transfertime, curr_service, COUNT(*) AS n
  FROM `mimic-iv-412215.hosp.derived_surgical_service`
  GROUP BY hadm_id, transfertime, curr_service
)
SELECT
  (SELECT COUNT(*) FROM `mimic-iv-412215.hosp.derived_surgical_service`) AS row_count,
  (SELECT COUNT(*) FROM grain) AS unique_hadm_time_service,
  (SELECT COALESCE(SUM(n - 1), 0) FROM grain) AS duplicate_hadm_time_service_rows,
  (SELECT COUNTIF(hadm_id IS NULL) FROM `mimic-iv-412215.hosp.derived_surgical_service`) AS null_hadm_id,
  (SELECT COUNTIF(transfertime IS NULL) FROM `mimic-iv-412215.hosp.derived_surgical_service`) AS null_transfertime,
  (SELECT COUNTIF(is_surgical_service NOT IN (0,1)) FROM `mimic-iv-412215.hosp.derived_surgical_service`) AS invalid_surgical_flag;

-- 2. Exact source-to-output correspondence and classification
WITH expected AS (
  SELECT
    hadm_id,
    transfertime,
    curr_service,
    CASE
      WHEN LOWER(curr_service) LIKE '%surg%' THEN 1
      WHEN UPPER(curr_service) = 'ORTHO' THEN 1
      ELSE 0
    END AS is_surgical_service
  FROM `mimic-iv-412215.hosp.services`
),
actual AS (
  SELECT hadm_id, transfertime, curr_service, is_surgical_service
  FROM `mimic-iv-412215.hosp.derived_surgical_service`
),
missing AS (
  SELECT * FROM expected EXCEPT DISTINCT SELECT * FROM actual
),
extra AS (
  SELECT * FROM actual EXCEPT DISTINCT SELECT * FROM expected
)
SELECT
  (SELECT COUNT(*) FROM expected) AS expected_rows,
  (SELECT COUNT(*) FROM actual) AS actual_rows,
  (SELECT COUNT(*) FROM missing) AS expected_rows_missing,
  (SELECT COUNT(*) FROM extra) AS unexpected_rows;

-- 3. ORTHO handling must be surgical
SELECT
  COUNT(*) AS ortho_classification_mismatches
FROM `mimic-iv-412215.hosp.derived_surgical_service`
WHERE UPPER(curr_service) = 'ORTHO'
  AND is_surgical_service != 1;

-- 4. DESCRIPTIVE service distribution
SELECT
  is_surgical_service,
  COUNT(*) AS service_rows
FROM `mimic-iv-412215.hosp.derived_surgical_service`
GROUP BY is_surgical_service
ORDER BY is_surgical_service;
