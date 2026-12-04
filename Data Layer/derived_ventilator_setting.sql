-- ============================================================================
-- DERIVED VENTILATOR SETTINGS
-- MIMIC-IV / BigQuery
-- Adapted from the MIT-LCP MIMIC-IV ventilator_setting concept
-- ============================================================================
-- PURPOSE
--   Materialises a reusable timestamp-level concept containing documented
--   ventilator settings from ICU chartevents, including respiratory rates,
--   minute volume, tidal volumes, plateau pressure, PEEP, FiO2, flow rate,
--   ventilator mode and ventilator type.
--
-- OFFICIAL UPSTREAM SOURCE
--   MIT Laboratory for Computational Physiology (MIT-LCP), mimic-code:
--     MIMIC-IV / concepts / measurement / ventilator_setting.sql
--   Repository:
--     https://github.com/MIT-LCP/mimic-code
--
-- PROVENANCE VERIFICATION
--   The executable logic was re-checked against the current upstream
--   ventilator_setting concept in August 2026. Item IDs, FiO2 cleaning, PEEP
--   cleaning and aggregation logic match the upstream implementation.
--
-- LOCAL ADAPTATIONS
--   Only environment/materialisation changes are made:
--     * source chartevents:
--         `mimic-iv-412215.icu.chartevents`
--       instead of the public PhysioNet BigQuery project;
--     * output materialised as:
--         `mimic-iv-412215.hosp.derived_ventilator_setting`.
--
--   No thesis-specific clinical thresholds or item-ID mappings are introduced.
--
-- CLEANING RULES INHERITED FROM MIT-LCP
--   FiO2 (itemid 223835):
--     * values 0.20-1.00 are interpreted as fractions and multiplied by 100;
--     * values >1 and <20 are treated as implausible/mis-entered and set NULL;
--     * values 20-100 are retained as percentages;
--     * all other values are set NULL.
--
--   PEEP (itemids 220339 and 224700):
--     * values <0 or >100 are set NULL;
--     * remaining values are retained.
--
-- OUTPUT GRANULARITY
--   One row per subject_id + charttime, with stay_id retained using MAX(stay_id)
--   as in the upstream concept.
--
-- TEMPORAL USE IN THE THESIS
--   This derived table spans the available ICU record and does not itself
--   enforce any case-study decision point. Downstream chapter-specific queries
--   must restrict measurements to those available on or before the applicable
--   prediction point/prefix to prevent temporal leakage.
--
-- INTERPRETATION
--   This table is an upstream-derived measurement concept, not an admission-
--   level clinical outcome and not a thesis-defined ventilation episode. Any
--   higher-level ventilation status/episode used in a case study must be
--   derived separately and documented in the consuming query.
-- ============================================================================

CREATE OR REPLACE TABLE `mimic-iv-412215.hosp.derived_ventilator_setting` AS

WITH ce AS (
    SELECT
        ce.subject_id
        , ce.stay_id
        , ce.charttime
        , itemid
        , value
        , CASE
            -- begin fio2 cleaning
            WHEN itemid = 223835
                THEN
                CASE
                    WHEN valuenum >= 0.20 AND valuenum <= 1
                        THEN valuenum * 100
                    -- improperly input data - looks like O2 flow in litres
                    WHEN valuenum > 1 AND valuenum < 20
                        THEN null
                    WHEN valuenum >= 20 AND valuenum <= 100
                        THEN valuenum
                    ELSE null END
            -- end of fio2 cleaning
            -- begin peep cleaning
            WHEN itemid IN (220339, 224700)
                THEN
                CASE
                    WHEN valuenum > 100 THEN null
                    WHEN valuenum < 0 THEN null
                    ELSE valuenum END
            -- end peep cleaning
            ELSE valuenum END AS valuenum
        , valueuom
        , storetime
    FROM `mimic-iv-412215.icu.chartevents` ce
    WHERE ce.value IS NOT NULL
        AND ce.stay_id IS NOT NULL
        AND ce.itemid IN
        (
            224688 -- Respiratory Rate (Set)
            , 224689 -- Respiratory Rate (spontaneous)
            , 224690 -- Respiratory Rate (Total)
            , 224687 -- minute volume
            , 224685, 224684, 224686 -- tidal volume
            , 224696 -- PlateauPressure
            , 220339, 224700 -- PEEP
            , 223835 -- fio2
            , 223849 -- vent mode
            , 229314 -- vent mode (Hamilton)
            , 223848 -- vent type
            , 224691 -- Flow Rate (L)
        )
)

SELECT
    subject_id
    , MAX(stay_id) AS stay_id
    , charttime
    , MAX(
        CASE WHEN itemid = 224688 THEN valuenum ELSE null END
    ) AS respiratory_rate_set
    , MAX(
        CASE WHEN itemid = 224690 THEN valuenum ELSE null END
    ) AS respiratory_rate_total
    , MAX(
        CASE WHEN itemid = 224689 THEN valuenum ELSE null END
    ) AS respiratory_rate_spontaneous
    , MAX(
        CASE WHEN itemid = 224687 THEN valuenum ELSE null END
    ) AS minute_volume
    , MAX(
        CASE WHEN itemid = 224684 THEN valuenum ELSE null END
    ) AS tidal_volume_set
    , MAX(
        CASE WHEN itemid = 224685 THEN valuenum ELSE null END
    ) AS tidal_volume_observed
    , MAX(
        CASE WHEN itemid = 224686 THEN valuenum ELSE null END
    ) AS tidal_volume_spontaneous
    , MAX(
        CASE WHEN itemid = 224696 THEN valuenum ELSE null END
    ) AS plateau_pressure
    , MAX(
        CASE WHEN itemid IN (220339, 224700) THEN valuenum ELSE null END
    ) AS peep
    , MAX(CASE WHEN itemid = 223835 THEN valuenum ELSE null END) AS fio2
    , MAX(CASE WHEN itemid = 224691 THEN valuenum ELSE null END) AS flow_rate
    , MAX(CASE WHEN itemid = 223849 THEN value ELSE null END) AS ventilator_mode
    , MAX(
        CASE WHEN itemid = 229314 THEN value ELSE null END
    ) AS ventilator_mode_hamilton
    , MAX(CASE WHEN itemid = 223848 THEN value ELSE null END) AS ventilator_type
FROM ce
GROUP BY subject_id, charttime;

