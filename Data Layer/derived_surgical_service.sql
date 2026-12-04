-- ============================================================================
-- DERIVED SURGICAL SERVICE — TIMESTAMP-LEVEL SERVICE CLASSIFICATION
-- MIMIC-IV / BigQuery
-- ============================================================================
-- PURPOSE
--   Classifies each MIMIC-IV hospital-service transfer record as surgical or
--   non-surgical for reuse in decision-point-bounded OASIS calculations.
--   This table does not combine the service with admission_type and applies no
--   ICU or prediction-time window.
--
-- PROVENANCE
--   The classification reproduces the service rule used by the MIT-LCP
--   MIMIC-IV OASIS concept: a current service containing `surg` (case
--   insensitive) or exactly equal to `ORTHO` is surgical.
--
-- SOURCE
--   `mimic-iv-412215.hosp.services`
--
-- OUTPUT GRAIN
--   Source service-transfer grain. The intended logical key is
--   (`hadm_id`, `transfertime`, `curr_service`); validation checks whether this
--   is unique in the source extract.
--
-- OUTPUT
--   hadm_id, transfertime, curr_service, is_surgical_service.
-- ============================================================================

CREATE OR REPLACE TABLE `mimic-iv-412215.hosp.derived_surgical_service` AS

SELECT
  hadm_id,
  transfertime,
  curr_service,
  CASE
    WHEN LOWER(curr_service) LIKE '%surg%' THEN 1
    WHEN UPPER(curr_service) = 'ORTHO' THEN 1
    ELSE 0
  END AS is_surgical_service
FROM `mimic-iv-412215.hosp.services`;
