-- ============================================================================
-- DERIVED OXYGEN-DELIVERY MEASUREMENTS
-- MIMIC-IV / BigQuery
-- Adapted from the MIT-LCP MIMIC-IV oxygen_delivery concept
-- ============================================================================
-- PURPOSE
--   Materialises a reusable ICU measurement concept describing documented
--   oxygen delivery at each charted time. The table contains:
--
--     * o2_flow
--     * o2_flow_additional
--     * up to four simultaneously documented oxygen-delivery devices
--
--   This is a derived infrastructure table rather than a case-study-specific
--   feature table. Downstream case-study queries may use it when constructing
--   ventilation or respiratory-support information.
--
-- OFFICIAL UPSTREAM SOURCE
--   MIT Laboratory for Computational Physiology (MIT-LCP), mimic-code:
--     MIMIC-IV / concepts / measurement / oxygen_delivery.sql
--
--   Upstream repository:
--     https://github.com/MIT-LCP/mimic-code
--
--   The version reviewed for this thesis workflow was the current `main`
--   implementation in August 2026.
--
-- RELATIONSHIP TO THE UPSTREAM CONCEPT
--   The executable logic below follows the current MIT-LCP BigQuery concept.
--   The intentional local adaptations are:
--
--     1. The source `chartevents` references use this project's MIMIC-IV
--        BigQuery dataset:
--            `mimic-iv-412215.icu.chartevents`
--        instead of:
--            `physionet-data.mimiciv_icu.chartevents`.
--
--     2. The result is materialised as:
--            `mimic-iv-412215.hosp.derived_oxygen_delivery`
--        so that it can be reused by downstream thesis queries.
--
--   Item IDs, oxygen-flow merging, duplicate resolution, oxygen-device
--   handling, and final aggregation otherwise follow the MIT-LCP concept.
--
-- ---------------------------------------------------------------------------
-- MEASUREMENTS INCLUDED
-- ---------------------------------------------------------------------------
--   Oxygen flow:
--     223834 : O2 flow
--     227582 : BiPAP O2 flow
--
--   These two source item IDs are merged into the common internal item ID
--   223834, following MIT-LCP.
--
--   Additional oxygen flow:
--     227287 : additional O2 flow
--
--   Oxygen-delivery device:
--     226732 : O2 Delivery Device(s)
--
--   Item 224691 ("Flow Rate (L)") is deliberately NOT interpreted as oxygen
--   flow, following the upstream concept.
--
-- ---------------------------------------------------------------------------
-- DUPLICATE AND SIMULTANEOUS-DOCUMENTATION HANDLING
-- ---------------------------------------------------------------------------
--   Oxygen-flow measurements:
--     When more than one record exists for the same
--     (subject_id, charttime, merged itemid), one record is retained by:
--
--       1. latest storetime; then
--       2. highest valuenum when storetime is tied.
--
--   This second tie-breaker is present in the current MIT-LCP implementation
--   and makes the result deterministic when O2 flow and BiPAP O2 flow are
--   documented together at the same charttime/storetime.
--
--   Oxygen-delivery devices:
--     MIMIC-IV can contain several device records at the same charttime.
--     The upstream concept retains up to four device values. Their row order is
--     determined by:
--
--       1. latest storetime; then
--       2. descending device value when storetime is tied.
--
--   The resulting values are pivoted into:
--     o2_delivery_device_1
--     o2_delivery_device_2
--     o2_delivery_device_3
--     o2_delivery_device_4
--
--   The numerical suffixes therefore represent the deterministic pivot order
--   used by the source concept; they must not be interpreted as clinical
--   severity ranks.
--
-- ---------------------------------------------------------------------------
-- OUTPUT GRANULARITY
-- ---------------------------------------------------------------------------
--   The final table contains one row per:
--
--       subject_id + charttime
--
--   `stay_id` is retained using MAX(stay_id), exactly as in the MIT-LCP
--   concept. This table should therefore be understood as a timestamped
--   derived measurement concept, not as an admission-level patient feature.
--
-- ---------------------------------------------------------------------------
-- TEMPORAL USE IN THE THESIS
-- ---------------------------------------------------------------------------
--   This table contains oxygen-delivery measurements across the available ICU
--   record. It does NOT itself enforce a case-study prediction point.
--
--   Any downstream feature derived from this table must be restricted to
--   measurements available on or before the applicable decision point/prefix.
--   Temporal leakage control therefore belongs in the chapter-specific query
--   that consumes this table, not in this reusable derived concept.
--
-- ---------------------------------------------------------------------------
-- REVISION FROM THE PREVIOUS LOCAL COPY
-- ---------------------------------------------------------------------------
--   The previous local SQL reflected an older MIT-LCP implementation.
--   It has been updated to match the current upstream deterministic ordering:
--
--     * oxygen-flow deduplication:
--         OLD: ORDER BY storetime DESC
--         NEW: ORDER BY storetime DESC, valuenum DESC
--
--     * oxygen-device ordering:
--         OLD: ORDER BY value
--         NEW: ORDER BY storetime DESC NULLS LAST, value DESC NULLS LAST
--
--   No thesis-specific clinical rule has been introduced by these changes.
--   They synchronise the local materialised concept with the current upstream
--   MIMIC-IV concept.
--
-- OUTPUT
--   subject_id
--   stay_id
--   charttime
--   o2_flow
--   o2_flow_additional
--   o2_delivery_device_1
--   o2_delivery_device_2
--   o2_delivery_device_3
--   o2_delivery_device_4
-- ============================================================================

CREATE OR REPLACE TABLE
  `mimic-iv-412215.hosp.derived_oxygen_delivery` AS

WITH ce_stg1 AS (
    SELECT
        ce.subject_id,
        ce.stay_id,
        ce.charttime,
        CASE
            -- Merge standard O2 flow and BiPAP O2 flow into one concept.
            WHEN itemid IN (223834, 227582) THEN 223834
            ELSE itemid
        END AS itemid,
        value,
        valuenum,
        valueuom,
        storetime
    FROM `mimic-iv-412215.icu.chartevents` ce
    WHERE ce.value IS NOT NULL
      AND ce.itemid IN (
          223834,  -- O2 flow
          227582,  -- BiPAP O2 flow
          -- 224691 is Flow Rate (L), not O2 flow; intentionally excluded.
          227287   -- additional O2 flow
      )
),

ce_stg2 AS (
    SELECT
        ce.subject_id,
        ce.stay_id,
        ce.charttime,
        itemid,
        value,
        valuenum,
        valueuom,

        -- Retain one flow value per subject/charttime/itemid.
        -- Prefer the latest documentation; when storetime ties, retain the
        -- highest numerical value to ensure deterministic output.
        ROW_NUMBER() OVER (
            PARTITION BY subject_id, charttime, itemid
            ORDER BY storetime DESC, valuenum DESC
        ) AS rn
    FROM ce_stg1 ce
),

o2 AS (
    -- O2 Delivery Device(s) may contain multiple valid records at one
    -- charttime. The upstream concept retains up to four devices.
    SELECT
        subject_id,
        stay_id,
        charttime,
        itemid,
        value AS o2_device,

        -- Deterministic ordering of simultaneously documented device records.
        ROW_NUMBER() OVER (
            PARTITION BY subject_id, charttime, itemid
            ORDER BY storetime DESC NULLS LAST, value DESC NULLS LAST
        ) AS rn
    FROM `mimic-iv-412215.icu.chartevents`
    WHERE itemid = 226732  -- O2 Delivery Device(s)
),

stg AS (
    SELECT
        COALESCE(ce.subject_id, o2.subject_id) AS subject_id,
        COALESCE(ce.stay_id, o2.stay_id) AS stay_id,
        COALESCE(ce.charttime, o2.charttime) AS charttime,
        COALESCE(ce.itemid, o2.itemid) AS itemid,
        ce.value,
        ce.valuenum,
        o2.o2_device,
        o2.rn
    FROM ce_stg2 ce
    FULL OUTER JOIN o2
      ON ce.subject_id = o2.subject_id
     AND ce.charttime = o2.charttime

    -- Preserve the current MIT-LCP concept logic: one row per
    -- subject/charttime/itemid from the flow staging data.
    WHERE ce.rn = 1
)

SELECT
    subject_id,
    MAX(stay_id) AS stay_id,
    charttime,

    MAX(
        CASE WHEN itemid = 223834 THEN valuenum ELSE NULL END
    ) AS o2_flow,

    MAX(
        CASE WHEN itemid = 227287 THEN valuenum ELSE NULL END
    ) AS o2_flow_additional,

    -- Retain up to four oxygen-delivery devices for the charted time.
    MAX(CASE WHEN rn = 1 THEN o2_device ELSE NULL END)
        AS o2_delivery_device_1,
    MAX(CASE WHEN rn = 2 THEN o2_device ELSE NULL END)
        AS o2_delivery_device_2,
    MAX(CASE WHEN rn = 3 THEN o2_device ELSE NULL END)
        AS o2_delivery_device_3,
    MAX(CASE WHEN rn = 4 THEN o2_device ELSE NULL END)
        AS o2_delivery_device_4

FROM stg
GROUP BY subject_id, charttime;
