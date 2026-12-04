-- ============================================================================
-- DERIVED URINE OUTPUT — TIMESTAMP-LEVEL OUTPUT VOLUME
-- MIMIC-IV / BigQuery
-- ============================================================================
-- PURPOSE
--   Materialises the MIT-LCP MIMIC-IV timestamp-level urine-output concept for
--   reusable thesis features. The table contains no case-study decision-point
--   logic.
--
-- PROVENANCE
--   Locally materialised from MIT-LCP `measurement/urine_output.sql`.
--   GU irrigant volume in (itemid 227488) is treated as negative volume before
--   summing all urine-output records at the same stay/charttime.
--
-- SOURCE
--   `mimic-iv-412215.icu.outputevents`
--
-- OUTPUT GRAIN
--   One row per (`stay_id`, `charttime`) containing qualifying urine-output
--   documentation.
--
-- OUTPUT
--   stay_id, charttime, urineoutput.
-- ============================================================================

CREATE OR REPLACE TABLE `mimic-iv-412215.hosp.derived_urine_output` AS

WITH urine_rows AS (
  SELECT
    oe.stay_id,
    oe.charttime,
    CASE
      WHEN oe.itemid = 227488 AND oe.value > 0 THEN -1 * oe.value
      ELSE oe.value
    END AS urineoutput
  FROM `mimic-iv-412215.icu.outputevents` oe
  WHERE oe.stay_id IS NOT NULL
    AND oe.itemid IN (
      226559, 226560, 226561, 226584, 226563,
      226564, 226565, 226567, 226557, 226558,
      227488, 227489
    )
)

SELECT
  stay_id,
  charttime,
  SUM(urineoutput) AS urineoutput
FROM urine_rows
GROUP BY stay_id, charttime;
