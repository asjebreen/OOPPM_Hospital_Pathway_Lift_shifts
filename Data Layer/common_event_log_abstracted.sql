-- ============================================================================
-- COMMON ABSTRACTED EVENT LOG — EIGHT-ACTIVITY SCHEME
-- MIMIC-IV / BigQuery
-- ============================================================================
-- PURPOSE
--   Creates the reusable process-mining event log in which detailed
--   MIMIC-IV care units are mapped to the eight thesis activities:
--   Emergency, ICU, Surgery, Recovery, Stepdown, Admission, Ward, Discharged.
--
-- ACTIVITY ABSTRACTION
--   This care-unit grouping is thesis-defined, not an official MIMIC-IV
--   classification. Surgery denotes location in designated surgical care units,
--   not necessarily a coded surgical procedure or reoperation. PACU is Recovery.
--   Cardiology Surgery Intermediate and Medicine/Cardiology Intermediate are
--   Stepdown. General ward units map to Admission when eventtype='admit' and
--   Ward thereafter. Any unmapped careunit is retained as `UNMAPPED: <careunit>`
--   so coverage can be explicitly validated.
--
-- SOURCE
--   MIMIC-IV hosp.transfers
--   MIMIC-IV hosp.admissions
--
-- EVENT SELECTION
--   * transfer rows require non-null hadm_id and careunit;
--   * careunit = 'Unknown' is excluded;
--   * source rows with eventtype = 'discharge' are excluded because one
--     synthetic terminal `Discharged` event is constructed per completed
--     admission.
--
-- ---------------------------------------------------------------------------
-- POST-DISCHARGE TRANSFER ANOMALY
-- ---------------------------------------------------------------------------
--   Source-level validation identified 2,769 admissions containing at least
--   one retained-careunit transfer whose intime occurs after the recorded
--   admissions.dischtime. Under the previous 168-hour check:
--
--     * 2,751 admissions had all post-discharge transfer starts within 7 days;
--     * 18 admissions had at least one start beyond 7 days;
--     * 3,131 post-discharge transfer events were within the 7-day window;
--     * 18 post-discharge transfer events were beyond it.
--
--   Inspection of representative traces showed that the near-discharge events
--   form a distinct group from the month/year-scale anomalies. The thesis
--   therefore uses a study-specific event-log repair rule:
--
--     * transfer starts after dischtime but no later than 7 days are retained
--       as plausible continuation of the same recorded hospital episode;
--     * transfer starts later than 7 days after dischtime are removed.
--
--   This revision implements the boundary directly as:
--
--       intime <= dischtime + INTERVAL 7 DAY
--
--   rather than using integer-hour TIMESTAMP_DIFF. This makes "7 days" an
--   exact 168-hour boundary rather than potentially admitting part of the
--   following hour.
--
--   This 7-day continuation rule is an empirical study-specific cleaning rule,
--   not an official MIMIC-IV definition.
--
-- ---------------------------------------------------------------------------
-- VALIDATION OF transfers.outtime
-- ---------------------------------------------------------------------------
--   MIMIC-IV defines transfers.outtime as the time the patient left the current
--   physical location. It should therefore be temporally compatible with the
--   hospital episode represented by hadm_id.
--
--   Validation exposed two different phenomena:
--
--     1. Genuine long care-unit stays within genuinely long admissions
--        (particularly Psychiatry and Haematology/Oncology). These are retained.
--
--     2. A small set of inconsistent transfer outtimes extending far beyond the
--        admission boundary. Examples included an Admission event extending
--        approximately six years beyond a one-day admission and a Cardiac
--        Surgery continuation whose outtime was approximately 319 days after
--        the recorded discharge.
--
--   Among the 3,131 previously accepted post-discharge events, 26 source
--   outtimes extended beyond the 7-day continuation window.
--
--   Long durations are therefore NOT truncated using an arbitrary duration
--   threshold. Instead, source outtime is retained only when it satisfies the
--   temporal boundary of the reconstructed case.
--
-- ---------------------------------------------------------------------------
-- EFFECTIVE DISCHARGE BOUNDARY
-- ---------------------------------------------------------------------------
--   For admissions without an accepted post-discharge continuation:
--
--       effective_dischtime = admissions.dischtime
--
--   For admissions with one or more accepted continuation events:
--
--       * a continuation event's source outtime can contribute to the
--         continuation end only when:
--             outtime >= intime
--         AND outtime <= recorded dischtime + 7 days;
--       * otherwise its intime is used as the latest defensible timestamp for
--         that event;
--       * effective_dischtime is the latest valid continuation endpoint, never
--         later than recorded dischtime + 7 days.
--
--   The synthetic `Discharged` event is placed at effective_dischtime.
--
--   This preserves exactly one terminal discharge event while preventing an
--   anomalous source outtime from moving the case endpoint months or years
--   forward.
--
-- ---------------------------------------------------------------------------
-- FINAL EVENT outtime
-- ---------------------------------------------------------------------------
--   After effective_dischtime has been established, a source transfer outtime
--   is retained only when:
--
--       raw_outtime >= event timestamp
--       AND
--       raw_outtime <= effective_dischtime
--
--   If the source outtime is null or violates that case boundary, the next
--   retained event's timestamp is used. If no later event exists, the event's
--   own timestamp is used as a defensive zero-duration fallback.
--
--   This rule removes only temporally inconsistent source endpoints. It does
--   not cap genuine long stays that remain within a long hospital admission.
--
-- EVENT ORDER
--   Events are ordered by timestamp, eventtype priority and transfer_id.
--   Admission rows receive priority 0, transfer rows priority 1 and the
--   synthetic discharge priority 2. transfer_id is a deterministic tie-breaker.
--
-- TEMPORAL USE IN PREDICTIVE MODELLING
--   This table represents the full reconstructed case. It does not enforce a
--   prediction point. Case-study-specific prefix extraction must occur before
--   predictive encoding so that future events do not enter model features.
--
-- OUTPUT
--   hadm_id, subject_id, activity, timestamp, outtime, eventtype, seq.
-- ============================================================================


CREATE OR REPLACE TABLE `mimic-iv-412215.hosp.common_event_log_abstracted` AS

WITH activity_mapping AS (
  SELECT 'Emergency Department' AS careunit, 'Emergency' AS activity_bucket UNION ALL
  SELECT 'Emergency Department Observation', 'Emergency' UNION ALL
  SELECT 'Medical Intensive Care Unit (MICU)', 'ICU' UNION ALL
  SELECT 'Medical/Surgical Intensive Care Unit (MICU/SICU)', 'ICU' UNION ALL
  SELECT 'Neuro Surgical Intensive Care Unit (Neuro SICU)', 'ICU' UNION ALL
  SELECT 'Surgical Intensive Care Unit (SICU)', 'ICU' UNION ALL
  SELECT 'Trauma SICU (TSICU)', 'ICU' UNION ALL
  SELECT 'Cardiac Vascular Intensive Care Unit (CVICU)', 'ICU' UNION ALL
  SELECT 'Coronary Care Unit (CCU)', 'ICU' UNION ALL
  SELECT 'Neuro Intermediate', 'ICU' UNION ALL
  SELECT 'Neuro Stepdown', 'ICU' UNION ALL
  SELECT 'Surgery', 'Surgery' UNION ALL
  SELECT 'Surgery/Pancreatic/Biliary/Bariatric', 'Surgery' UNION ALL
  SELECT 'Surgery/Trauma', 'Surgery' UNION ALL
  SELECT 'Thoracic Surgery', 'Surgery' UNION ALL
  SELECT 'Cardiac Surgery', 'Surgery' UNION ALL
  SELECT 'Transplant', 'Surgery' UNION ALL
  SELECT 'Vascular', 'Surgery' UNION ALL
  SELECT 'PACU', 'Recovery' UNION ALL
  SELECT 'Cardiology Surgery Intermediate', 'Stepdown' UNION ALL
  SELECT 'Medicine/Cardiology Intermediate', 'Stepdown' UNION ALL
  SELECT 'Medicine', 'WardGroup' UNION ALL
  SELECT 'Medicine/Cardiology', 'WardGroup' UNION ALL
  SELECT 'Neurology', 'WardGroup' UNION ALL
  SELECT 'Med/Surg', 'WardGroup' UNION ALL
  SELECT 'Med/Surg/GYN', 'WardGroup' UNION ALL
  SELECT 'Med/Surg/Trauma', 'WardGroup' UNION ALL
  SELECT 'Hematology/Oncology', 'WardGroup' UNION ALL
  SELECT 'Hematology/Oncology Intermediate', 'WardGroup' UNION ALL
  SELECT 'Medical/Surgical (Gynecology)', 'WardGroup' UNION ALL
  SELECT 'Observation', 'WardGroup' UNION ALL
  SELECT 'Discharge Lounge', 'WardGroup' UNION ALL
  SELECT 'Obstetrics Antepartum', 'WardGroup' UNION ALL
  SELECT 'Obstetrics Postpartum', 'WardGroup' UNION ALL
  SELECT 'Obstetrics (Postpartum & Antepartum)', 'WardGroup' UNION ALL
  SELECT 'Labor & Delivery', 'WardGroup' UNION ALL
  SELECT 'Cardiology', 'WardGroup' UNION ALL
  SELECT 'Psychiatry', 'WardGroup'
),
transfer_events AS (
  SELECT
    t.hadm_id AS hadm_id,
    t.subject_id,
    CASE
      WHEN am.activity_bucket = 'WardGroup' AND t.eventtype = 'admit' THEN 'Admission'
      WHEN am.activity_bucket = 'WardGroup' THEN 'Ward'
      WHEN am.activity_bucket IS NULL THEN CONCAT('UNMAPPED: ', t.careunit)
      ELSE am.activity_bucket
    END AS activity,
    t.intime AS timestamp,
    t.outtime AS raw_outtime,
    t.eventtype,
    t.transfer_id,
    CASE WHEN t.eventtype = 'admit' THEN 0 ELSE 1 END AS eventtype_priority
  FROM `mimic-iv-412215.hosp.transfers` t
  LEFT JOIN activity_mapping am
    ON t.careunit = am.careunit
  WHERE t.careunit IS NOT NULL
    AND t.careunit != 'Unknown'
    AND t.eventtype != 'discharge'
    AND t.hadm_id IS NOT NULL
),

recorded_discharge AS (
  SELECT
    a.hadm_id AS hadm_id,
    a.subject_id,
    a.dischtime AS recorded_dischtime
  FROM `mimic-iv-412215.hosp.admissions` a
  WHERE a.dischtime IS NOT NULL
),

-- Retain ordinary in-admission transfers plus only those post-discharge starts
-- that fall within the exact 7-day continuation window.
transfer_events_clean AS (
  SELECT
    te.*,
    rd.recorded_dischtime
  FROM transfer_events te
  INNER JOIN recorded_discharge rd
    ON te.hadm_id = rd.hadm_id
  WHERE te.timestamp <= rd.recorded_dischtime
     OR te.timestamp <= TIMESTAMP_ADD(rd.recorded_dischtime, INTERVAL 7 DAY)
),

-- For accepted post-discharge events, determine the latest defensible endpoint.
-- An outtime beyond the 7-day continuation boundary cannot extend the case.
continuation_end AS (
  SELECT
    hadm_id,
    MAX(
      CASE
        WHEN raw_outtime IS NOT NULL
         AND raw_outtime >= timestamp
         AND raw_outtime <= TIMESTAMP_ADD(recorded_dischtime, INTERVAL 7 DAY)
          THEN raw_outtime
        ELSE timestamp
      END
    ) AS continuation_endtime
  FROM transfer_events_clean
  WHERE timestamp > recorded_dischtime
  GROUP BY hadm_id
),

effective_discharge AS (
  SELECT
    rd.hadm_id,
    rd.subject_id,
    COALESCE(
      GREATEST(rd.recorded_dischtime, ce.continuation_endtime),
      rd.recorded_dischtime
    ) AS effective_dischtime
  FROM recorded_discharge rd
  LEFT JOIN continuation_end ce
    ON rd.hadm_id = ce.hadm_id
),

-- Validate every source outtime against the final reconstructed case boundary.
transfer_events_validated AS (
  SELECT
    te.hadm_id,
    te.subject_id,
    te.activity,
    te.timestamp,
    CASE
      WHEN te.raw_outtime IS NOT NULL
       AND te.raw_outtime >= te.timestamp
       AND te.raw_outtime <= ed.effective_dischtime
        THEN te.raw_outtime
      ELSE NULL
    END AS validated_outtime,
    te.eventtype,
    te.transfer_id,
    te.eventtype_priority
  FROM transfer_events_clean te
  INNER JOIN effective_discharge ed
    ON te.hadm_id = ed.hadm_id
),

discharge_events AS (
  SELECT
    hadm_id,
    subject_id,
    'Discharged' AS activity,
    effective_dischtime AS timestamp,
    effective_dischtime AS validated_outtime,
    'discharge' AS eventtype,
    CAST(NULL AS INT64) AS transfer_id,
    2 AS eventtype_priority
  FROM effective_discharge
),

combined AS (
  SELECT
    hadm_id, subject_id, activity, timestamp, validated_outtime,
    eventtype, transfer_id, eventtype_priority
  FROM transfer_events_validated

  UNION ALL

  SELECT
    hadm_id, subject_id, activity, timestamp, validated_outtime,
    eventtype, transfer_id, eventtype_priority
  FROM discharge_events
),

combined_with_seq AS (
  SELECT
    *,
    ROW_NUMBER() OVER (
      PARTITION BY hadm_id
      ORDER BY timestamp, eventtype_priority, transfer_id
    ) AS seq
  FROM combined
)

SELECT
  hadm_id,
  subject_id,
  activity,
  timestamp,
  COALESCE(
    validated_outtime,
    LEAD(timestamp) OVER (PARTITION BY hadm_id ORDER BY seq),
    timestamp
  ) AS outtime,
  eventtype,
  seq
FROM combined_with_seq;
