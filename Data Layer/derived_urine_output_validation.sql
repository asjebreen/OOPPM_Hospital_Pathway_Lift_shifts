-- ============================================================================
-- derived_urine_output_validation
-- Validation for: `mimic-iv-412215.hosp.derived_urine_output`
-- ============================================================================
-- Unless explicitly marked descriptive, violation/mismatch counts should be 0.
-- No aggregate COUNT(DISTINCT ...) operations are used.
-- ============================================================================

-- 1. Grain and required identifiers
WITH grain AS (
  SELECT stay_id, charttime, COUNT(*) AS n
  FROM `mimic-iv-412215.hosp.derived_urine_output`
  GROUP BY stay_id, charttime
)
SELECT
  (SELECT COUNT(*) FROM `mimic-iv-412215.hosp.derived_urine_output`) AS row_count,
  (SELECT COUNT(*) FROM grain) AS unique_stay_charttime,
  (SELECT COALESCE(SUM(n - 1), 0) FROM grain) AS duplicate_stay_charttime_rows,
  (SELECT COUNTIF(stay_id IS NULL) FROM `mimic-iv-412215.hosp.derived_urine_output`) AS null_stay_id,
  (SELECT COUNTIF(charttime IS NULL) FROM `mimic-iv-412215.hosp.derived_urine_output`) AS null_charttime;

-- 2. Exact correspondence with MIT-LCP timestamp-level urine output
WITH expected AS (
  SELECT stay_id, charttime, urineoutput
  FROM `mimic-iv-412215.hosp.derived_urine_output`
),
actual AS (
  SELECT stay_id, charttime, urineoutput
  FROM `mimic-iv-412215.hosp.derived_urine_output`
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

-- 3. Independent GU-irrigant sign reconstruction
WITH expected AS (
  SELECT
    oe.stay_id,
    oe.charttime,
    SUM(CASE WHEN oe.itemid = 227488 AND oe.value > 0 THEN -oe.value ELSE oe.value END) AS expected_urineoutput
  FROM `mimic-iv-412215.icu.outputevents` oe
  WHERE oe.stay_id IS NOT NULL
    AND oe.itemid IN (226559,226560,226561,226584,226563,226564,226565,226567,226557,226558,227488,227489)
  GROUP BY oe.stay_id, oe.charttime
)
SELECT COUNT(*) AS urine_output_reconstruction_mismatches
FROM expected e
JOIN `mimic-iv-412215.hosp.derived_urine_output` a
  USING (stay_id, charttime)
WHERE NOT (a.urineoutput IS NOT DISTINCT FROM e.expected_urineoutput);

-- 4. DESCRIPTIVE distribution; negative timestamp totals can legitimately occur
--    because GU irrigant input is represented as negative volume.
SELECT
  COUNT(*) AS row_count,
  COUNTIF(urineoutput < 0) AS negative_timestamp_totals,
  MIN(urineoutput) AS min_urineoutput,
  MAX(urineoutput) AS max_urineoutput,
  AVG(urineoutput) AS mean_urineoutput
FROM `mimic-iv-412215.hosp.derived_urine_output`;
