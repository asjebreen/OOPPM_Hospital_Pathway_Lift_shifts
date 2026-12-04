-- ============================================================================
-- COMMON PATIENT HISTORY FEATURES
-- MIMIC-IV / BigQuery
-- ============================================================================
-- PURPOSE
--   Creates one reusable admission-level table containing three inter-case
--   patient-history features:
--
--     1. unplanned_readmissions_count
--        Number of DISTINCT previous UHR admission episodes for the patient.
--
--     2. days_since_last_discharge
--        Time in days from the most recent completed hospital discharge that
--        occurred strictly before the current admission.
--
--     3. first_admission_flag
--        1 when the current admission is the patient's first recorded hospital
--        admission in MIMIC-IV; otherwise 0.
--
-- ---------------------------------------------------------------------------
-- IMPORTANT DISTINCTION: HISTORICAL UHR EPISODE VS CHAPTER 4 TARGET
-- ---------------------------------------------------------------------------
--   The historical feature and the Chapter 4 target use the SAME admission-type
--   classification and the SAME temporal boundary:
--
--       0 < interval <= 30 days
--
--   but they answer different questions.
--
--   HISTORY (this table)
--   --------------------
--   Each admission is classified ONCE as a UHR episode by comparing that
--   admission with its own immediate previous COMPLETED hospital discharge.
--   A later admission therefore contributes at most one historical UHR event.
--
--   Example:
--
--       A discharged
--       B admitted/discharged
--       C = qualifying emergency admission within 30 days of B's discharge
--       D = later admission
--
--   C is one UHR episode relative to B's immediately previous discharge.
--   Therefore D receives one previous UHR, not two.
--
--   CHAPTER 4 TARGET
--   ----------------
--   ch4_cohort.sql asks whether ANY qualifying emergency admission occurs
--   within 30 days after the CURRENT index discharge. It searches the complete
--   follow-up window so that an intervening non-qualifying admission cannot
--   mask a later qualifying target admission.
--
--   Thus target labelling is index-admission based, whereas the historical
--   feature counts distinct UHR admission episodes.
--
-- ---------------------------------------------------------------------------
-- ADMISSION-TYPE CLASSIFICATION
-- ---------------------------------------------------------------------------
--   This classification is intentionally identical to ch4_cohort.sql:
--
--   ELECTIVE:
--       ELECTIVE
--       SURGICAL SAME DAY ADMISSION
--
--   EMERGENCY / UNPLANNED FOR THE THESIS UHR DEFINITION:
--       EU OBSERVATION
--       DIRECT OBSERVATION
--       EW EMER.
--       DIRECT EMER.
--       AMBULATORY OBSERVATION
--       OBSERVATION ADMIT
--       URGENT
--
--   Other source values are preserved but do not qualify as EMERGENCY unless
--   explicitly listed above.
--
-- ---------------------------------------------------------------------------
-- UHR EPISODE DEFINITION
-- ---------------------------------------------------------------------------
--   For each admission X:
--
--     1. find the latest hospital discharge for the same patient satisfying
--
--            previous_dischtime < X.admittime
--
--        This is the immediate previous COMPLETED discharge. Using a completed
--        discharge rather than a simple LAG/previous admission avoids negative
--        intervals when administrative hospital episodes overlap.
--
--     2. classify X as a UHR episode when:
--
--            X.admission_group = 'EMERGENCY'
--            AND X.admittime > previous_dischtime
--            AND X.admittime <= previous_dischtime + 30 days
--
--        Hence the exact interval is:
--
--            0 < interval <= 30 days
--
--   An admission can be classified as at most one UHR episode because it is
--   paired only with its immediate previous completed discharge.
--
-- ---------------------------------------------------------------------------
-- HISTORICAL COUNT
-- ---------------------------------------------------------------------------
--   For each current admission, unplanned_readmissions_count is the number of
--   earlier admissions for the same patient that were themselves classified
--   as UHR episodes.
--
--   Only prior UHR admissions satisfying:
--
--       prior_UHR.admittime < current.admittime
--
--   are counted. The strict inequality is important: if the current admission
--   is itself a UHR, it is NOT counted as part of its own previous history.
--
-- ---------------------------------------------------------------------------
-- first_admission_flag
-- ---------------------------------------------------------------------------
--   The first recorded admission is identified independently using ROW_NUMBER()
--   ordered by (admittime, hadm_id). hadm_id is used as a deterministic
--   tie-breaker.
--
-- ---------------------------------------------------------------------------
-- TEMPORAL AVAILABILITY
-- ---------------------------------------------------------------------------
--   All history features represent information available strictly before the
--   current admission:
--
--     * only UHR episodes admitted before the current admittime are counted;
--     * only discharges completed before the current admittime are used;
--     * the current admission never contributes to its own previous-UHR count.
--
-- OUTPUT-NAME COMPATIBILITY
--   The physical column name `unplanned_readmissions_count` is retained for
--   compatibility with existing downstream SQL/notebooks. In thesis prose it
--   should be described as the "number of previous UHRs" or "number of previous
--   30-day unplanned hospital readmission episodes", according to the Chapter 4
--   operational definition above.
--
-- OUTPUT
--   One row per hadm_id:
--       patient_id
--       hadm_id
--       unplanned_readmissions_count
--       days_since_last_discharge
--       first_admission_flag
-- ============================================================================

CREATE OR REPLACE TABLE
  `mimic-iv-412215.hosp.common_patient_history` AS

WITH

-- ---------------------------------------------------------------------------
-- 1. Apply exactly the same admission-type grouping used by ch4_cohort.sql and
--    assign deterministic within-patient admission order.
-- ---------------------------------------------------------------------------
admissions_typed AS (
  SELECT
    hadm_id,
    subject_id,
    admittime,
    dischtime,
    CASE
      WHEN admission_type IN ('ELECTIVE', 'SURGICAL SAME DAY ADMISSION')
        THEN 'ELECTIVE'
      WHEN admission_type IN (
             'EU OBSERVATION',
             'DIRECT OBSERVATION',
             'EW EMER.',
             'DIRECT EMER.',
             'AMBULATORY OBSERVATION',
             'OBSERVATION ADMIT',
             'URGENT'
           )
        THEN 'EMERGENCY'
      ELSE admission_type
    END AS admission_group,
    ROW_NUMBER() OVER (
      PARTITION BY subject_id
      ORDER BY admittime, hadm_id
    ) AS admission_sequence
  FROM `mimic-iv-412215.hosp.admissions`
),

-- ---------------------------------------------------------------------------
-- 2. For each admission, find its immediate previous COMPLETED discharge.
--    Strictly earlier discharge is required to match the UHR lower boundary:
--          current.admittime > previous.dischtime
-- ---------------------------------------------------------------------------
previous_completed_discharge AS (
  SELECT
    cur.hadm_id,
    prev.hadm_id AS previous_hadm_id,
    prev.dischtime AS previous_dischtime
  FROM admissions_typed cur
  LEFT JOIN admissions_typed prev
    ON prev.subject_id = cur.subject_id
   AND prev.hadm_id != cur.hadm_id
   AND prev.dischtime < cur.admittime
  QUALIFY ROW_NUMBER() OVER (
    PARTITION BY cur.hadm_id
    ORDER BY prev.dischtime DESC, prev.admittime DESC, prev.hadm_id DESC
  ) = 1
),

-- ---------------------------------------------------------------------------
-- 3. Classify each admission itself as a distinct UHR episode relative to its
--    immediate previous completed discharge.
-- ---------------------------------------------------------------------------
uhr_admissions AS (
  SELECT
    cur.hadm_id,
    cur.subject_id,
    cur.admittime,
    CASE
      WHEN cur.admission_group = 'EMERGENCY'
       AND prev.previous_dischtime IS NOT NULL
       AND cur.admittime > prev.previous_dischtime
       AND cur.admittime
             <= TIMESTAMP_ADD(prev.previous_dischtime, INTERVAL 30 DAY)
      THEN 1
      ELSE 0
    END AS is_uhr
  FROM admissions_typed cur
  LEFT JOIN previous_completed_discharge prev
    ON cur.hadm_id = prev.hadm_id
),

-- ---------------------------------------------------------------------------
-- 4. Count DISTINCT UHR admission episodes that occurred strictly before each
--    current admission. The current admission can never count itself.
-- ---------------------------------------------------------------------------
historical_readmission_counts AS (
  SELECT
    cur.hadm_id,
    COUNTIF(prior.is_uhr = 1) AS unplanned_readmissions_count
  FROM admissions_typed cur
  LEFT JOIN uhr_admissions prior
    ON prior.subject_id = cur.subject_id
   AND prior.hadm_id != cur.hadm_id
   AND prior.admittime < cur.admittime
  GROUP BY cur.hadm_id
)

-- ---------------------------------------------------------------------------
-- 5. Materialise one row per hospital admission.
-- ---------------------------------------------------------------------------
SELECT
  cur.subject_id AS patient_id,
  cur.hadm_id,

  COALESCE(hist.unplanned_readmissions_count, 0)
    AS unplanned_readmissions_count,

  CASE
    WHEN prev.previous_dischtime IS NULL THEN -1.0
    ELSE TIMESTAMP_DIFF(
      cur.admittime,
      prev.previous_dischtime,
      MINUTE
    ) / 1440.0
  END AS days_since_last_discharge,

  CASE
    WHEN cur.admission_sequence = 1 THEN 1
    ELSE 0
  END AS first_admission_flag

FROM admissions_typed cur
LEFT JOIN previous_completed_discharge prev
  ON cur.hadm_id = prev.hadm_id
LEFT JOIN historical_readmission_counts hist
  ON cur.hadm_id = hist.hadm_id
ORDER BY cur.subject_id, cur.admittime, cur.hadm_id;
