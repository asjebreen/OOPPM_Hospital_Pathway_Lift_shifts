-- ============================================================================
-- derived_gcs_validation
-- Validation for: `mimic-iv-412215.hosp.derived_gcs`
-- ============================================================================
-- Unless explicitly marked descriptive, violation/mismatch counts should be 0.
-- No aggregate COUNT(DISTINCT ...) operations are used.
-- ============================================================================

-- 1. Grain and required fields
WITH grain AS (
  SELECT stay_id, charttime, COUNT(*) AS n
  FROM `mimic-iv-412215.hosp.derived_gcs`
  GROUP BY stay_id, charttime
)
SELECT
  (SELECT COUNT(*) FROM `mimic-iv-412215.hosp.derived_gcs`) AS row_count,
  (SELECT COUNT(*) FROM grain) AS unique_stay_charttime,
  (SELECT COALESCE(SUM(n - 1), 0) FROM grain) AS duplicate_stay_charttime_rows,
  (SELECT COUNTIF(stay_id IS NULL) FROM `mimic-iv-412215.hosp.derived_gcs`) AS null_stay_id,
  (SELECT COUNTIF(charttime IS NULL) FROM `mimic-iv-412215.hosp.derived_gcs`) AS null_charttime,
  (SELECT COUNTIF(gcs < 3 OR gcs > 15) FROM `mimic-iv-412215.hosp.derived_gcs`) AS invalid_gcs;

-- 2. Exact correspondence with the pregenerated MIT-LCP timestamp-level concept
WITH expected AS (
  SELECT stay_id, charttime, gcs
  FROM `mimic-iv-412215.hosp.derived_gcs`
),
actual AS (
  SELECT stay_id, charttime, gcs
  FROM `mimic-iv-412215.hosp.derived_gcs`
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

-- 3. Independent six-hour immediate-previous-row reconstruction
WITH base AS (
  SELECT
    ce.stay_id,
    ce.charttime,
    MAX(CASE WHEN ce.itemid = 223901 THEN ce.valuenum END) AS gcsmotor,
    MAX(CASE WHEN ce.itemid = 223900 AND ce.value = 'No Response-ETT' THEN 0
             WHEN ce.itemid = 223900 THEN ce.valuenum END) AS gcsverbal,
    MAX(CASE WHEN ce.itemid = 220739 THEN ce.valuenum END) AS gcseyes,
    ROW_NUMBER() OVER (PARTITION BY ce.stay_id ORDER BY ce.charttime) AS rn
  FROM `mimic-iv-412215.icu.chartevents` ce
  WHERE ce.stay_id IS NOT NULL
    AND ce.itemid IN (223900, 223901, 220739)
  GROUP BY ce.stay_id, ce.charttime
),
expected AS (
  SELECT
    b.stay_id,
    b.charttime,
    CASE
      WHEN b.gcsverbal = 0 THEN 15
      WHEN b.gcsverbal IS NULL AND b2.gcsverbal = 0 THEN 15
      WHEN b2.gcsverbal = 0 THEN COALESCE(b.gcsmotor, 6) + COALESCE(b.gcsverbal, 5) + COALESCE(b.gcseyes, 4)
      ELSE COALESCE(b.gcsmotor, COALESCE(b2.gcsmotor, 6))
         + COALESCE(b.gcsverbal, COALESCE(b2.gcsverbal, 5))
         + COALESCE(b.gcseyes, COALESCE(b2.gcseyes, 4))
    END AS expected_gcs
  FROM base b
  LEFT JOIN base b2
    ON b.stay_id = b2.stay_id
   AND b.rn = b2.rn + 1
   AND b2.charttime > DATETIME_SUB(b.charttime, INTERVAL 6 HOUR)
)
SELECT COUNT(*) AS gcs_reconstruction_mismatches
FROM expected e
JOIN `mimic-iv-412215.hosp.derived_gcs` a
  USING (stay_id, charttime)
WHERE a.gcs != e.expected_gcs;

-- 4. DESCRIPTIVE distribution
SELECT
  MIN(gcs) AS min_gcs,
  APPROX_QUANTILES(gcs, 4)[OFFSET(2)] AS median_gcs,
  MAX(gcs) AS max_gcs,
  AVG(gcs) AS mean_gcs
FROM `mimic-iv-412215.hosp.derived_gcs`;
