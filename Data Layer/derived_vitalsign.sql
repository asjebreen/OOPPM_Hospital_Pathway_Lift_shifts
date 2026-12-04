-- ============================================================================
-- DERIVED VITAL SIGNS — OASIS-RELEVANT TIMESTAMP-LEVEL MEASUREMENTS
-- MIMIC-IV / BigQuery
-- ============================================================================
-- PURPOSE
--   Materialises the OASIS-relevant subset of the MIT-LCP MIMIC-IV
--   timestamp-level `vitalsign` concept. The table contains no case-study
--   decision-point logic.
--
-- PROVENANCE
--   Locally materialised from MIT-LCP `measurement/vitalsign.sql` using the
--   same item identifiers, plausibility filters, averaging at equal charttime,
--   and Fahrenheit-to-Celsius conversion.
--
-- SOURCE
--   `mimic-iv-412215.icu.chartevents`
--
-- OUTPUT GRAIN
--   One row per (`stay_id`, `charttime`) containing at least one selected
--   vital-sign source row.
--
-- OUTPUT
--   stay_id, charttime, heart_rate, mbp, resp_rate, temperature.
-- ============================================================================

CREATE OR REPLACE TABLE `mimic-iv-412215.hosp.derived_vitalsign` AS

SELECT
  ce.stay_id,
  ce.charttime,
  AVG(CASE
        WHEN ce.itemid = 220045
         AND ce.valuenum > 0 AND ce.valuenum < 300
        THEN ce.valuenum
      END) AS heart_rate,
  AVG(CASE
        WHEN ce.itemid IN (220052, 220181, 225312)
         AND ce.valuenum > 0 AND ce.valuenum < 300
        THEN ce.valuenum
      END) AS mbp,
  AVG(CASE
        WHEN ce.itemid IN (220210, 224690)
         AND ce.valuenum > 0 AND ce.valuenum < 70
        THEN ce.valuenum
      END) AS resp_rate,
  ROUND(CAST(
    AVG(CASE
          WHEN ce.itemid = 223761
           AND ce.valuenum > 70 AND ce.valuenum < 120
          THEN (ce.valuenum - 32) / 1.8
          WHEN ce.itemid = 223762
           AND ce.valuenum > 10 AND ce.valuenum < 50
          THEN ce.valuenum
        END)
    AS NUMERIC), 2) AS temperature
FROM `mimic-iv-412215.icu.chartevents` ce
WHERE ce.stay_id IS NOT NULL
  AND ce.itemid IN (
    220045,                  -- heart rate
    220052, 220181, 225312, -- mean blood pressure
    220210, 224690,         -- respiratory rate
    223762, 223761          -- temperature C / F
  )
GROUP BY ce.stay_id, ce.charttime;
