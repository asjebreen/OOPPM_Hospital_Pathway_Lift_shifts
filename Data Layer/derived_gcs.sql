-- ============================================================================
-- DERIVED GCS — TIMESTAMP-LEVEL GLASGOW COMA SCALE
-- MIMIC-IV / BigQuery
-- ============================================================================
-- PURPOSE
--   Materialises the MIT-LCP MIMIC-IV timestamp-level Glasgow Coma Scale (GCS)
--   concept for reusable thesis features. The table contains no case-study
--   decision-point logic.
--
-- PROVENANCE
--   Locally materialised from the MIT-LCP MIMIC-IV `measurement/gcs.sql`
--   concept. The implementation retains the concept's handling of
--   `No Response-ETT`, its six-hour carry-forward from the immediately
--   preceding GCS observation, and its default-to-normal behaviour for
--   unmeasured components at a recorded GCS timestamp.
--
-- SOURCE
--   `mimic-iv-412215.icu.chartevents`
--
-- OUTPUT GRAIN
--   One row per (`stay_id`, `charttime`) at which at least one GCS component
--   was recorded.
--
-- OUTPUT
--   stay_id, charttime, gcs.
-- ============================================================================

CREATE OR REPLACE TABLE `mimic-iv-412215.hosp.derived_gcs` AS

WITH base AS (
  SELECT
    ce.subject_id,
    ce.stay_id,
    ce.charttime,
    MAX(CASE WHEN ce.itemid = 223901 THEN ce.valuenum END) AS gcsmotor,
    MAX(CASE
          WHEN ce.itemid = 223900 AND ce.value = 'No Response-ETT' THEN 0
          WHEN ce.itemid = 223900 THEN ce.valuenum
        END) AS gcsverbal,
    MAX(CASE WHEN ce.itemid = 220739 THEN ce.valuenum END) AS gcseyes,
    MAX(CASE
          WHEN ce.itemid = 223900 AND ce.value = 'No Response-ETT' THEN 1
          ELSE 0
        END) AS endotrachflag,
    ROW_NUMBER() OVER (
      PARTITION BY ce.stay_id
      ORDER BY ce.charttime ASC
    ) AS rn
  FROM `mimic-iv-412215.icu.chartevents` ce
  WHERE ce.stay_id IS NOT NULL
    AND ce.itemid IN (223900, 223901, 220739)
  GROUP BY ce.subject_id, ce.stay_id, ce.charttime
),

gcs_with_previous AS (
  SELECT
    b.*,
    b2.gcsverbal AS gcsverbalprev,
    b2.gcsmotor AS gcsmotorprev,
    b2.gcseyes AS gcseyesprev,
    CASE
      WHEN b.gcsverbal = 0 THEN 15
      WHEN b.gcsverbal IS NULL AND b2.gcsverbal = 0 THEN 15
      WHEN b2.gcsverbal = 0 THEN
        COALESCE(b.gcsmotor, 6)
        + COALESCE(b.gcsverbal, 5)
        + COALESCE(b.gcseyes, 4)
      ELSE
        COALESCE(b.gcsmotor, COALESCE(b2.gcsmotor, 6))
        + COALESCE(b.gcsverbal, COALESCE(b2.gcsverbal, 5))
        + COALESCE(b.gcseyes, COALESCE(b2.gcseyes, 4))
    END AS gcs
  FROM base b
  LEFT JOIN base b2
    ON b.stay_id = b2.stay_id
   AND b.rn = b2.rn + 1
   AND b2.charttime > DATETIME_SUB(b.charttime, INTERVAL 6 HOUR)
)

SELECT
  stay_id,
  charttime,
  gcs
FROM gcs_with_previous;
