-- ============================================================================
-- common_patient_history_validation.sql
-- Validation for `mimic-iv-412215.hosp.common_patient_history`
-- ============================================================================
-- This validation reflects the final intended semantics:
--   * admission grouping identical to ch4_cohort.sql;
--   * each admission is classified as a UHR relative only to its immediate
--     previous completed discharge;
--   * UHR interval is exactly 0 < interval <= 30 days;
--   * historical counts contain distinct earlier UHR admission episodes only;
--   * the current admission cannot count itself.
-- ============================================================================

-- 1. Cardinality and basic range checks.
SELECT
  (SELECT COUNT(*) FROM `mimic-iv-412215.hosp.admissions`) AS admissions_rows,
  COUNT(*) AS feature_rows,
  COUNT(DISTINCT hadm_id) AS distinct_hadm_ids,
  COUNTIF(unplanned_readmissions_count < 0) AS negative_readmission_counts,
  COUNTIF(days_since_last_discharge < 0 AND days_since_last_discharge != -1.0)
    AS invalid_negative_days
FROM `mimic-iv-412215.hosp.common_patient_history`;

-- 2. Exactly one first admission per patient.
SELECT COUNT(*) AS patients_without_exactly_one_first_admission
FROM (
  SELECT patient_id
  FROM `mimic-iv-412215.hosp.common_patient_history`
  GROUP BY patient_id
  HAVING SUM(first_admission_flag) != 1
);

-- 3. Reconstruct the intended UHR episodes independently from source admissions
--    and compare the stored historical count with the expected count.
WITH admissions_typed AS (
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
    END AS admission_group
  FROM `mimic-iv-412215.hosp.admissions`
),
previous_completed AS (
  SELECT
    cur.hadm_id,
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
uhr_admissions AS (
  SELECT
    cur.hadm_id,
    cur.subject_id,
    cur.admittime,
    CASE
      WHEN cur.admission_group = 'EMERGENCY'
       AND p.previous_dischtime IS NOT NULL
       AND cur.admittime > p.previous_dischtime
       AND cur.admittime <= TIMESTAMP_ADD(p.previous_dischtime, INTERVAL 30 DAY)
      THEN 1 ELSE 0
    END AS is_uhr
  FROM admissions_typed cur
  LEFT JOIN previous_completed p USING (hadm_id)
),
expected_history AS (
  SELECT
    cur.hadm_id,
    COUNTIF(prior.is_uhr = 1) AS expected_previous_uhrs
  FROM admissions_typed cur
  LEFT JOIN uhr_admissions prior
    ON prior.subject_id = cur.subject_id
   AND prior.hadm_id != cur.hadm_id
   AND prior.admittime < cur.admittime
  GROUP BY cur.hadm_id
)
SELECT
  COUNT(*) AS history_count_mismatch_rows
FROM `mimic-iv-412215.hosp.common_patient_history` h
JOIN expected_history e USING (hadm_id)
WHERE h.unplanned_readmissions_count != e.expected_previous_uhrs;

-- 4. Verify that no admission is classified as UHR using an equal-time or
--    overlapping previous discharge under the strict lower boundary.
WITH admissions_typed AS (
  SELECT
    hadm_id, subject_id, admittime, dischtime,
    CASE
      WHEN admission_type IN ('ELECTIVE', 'SURGICAL SAME DAY ADMISSION')
        THEN 'ELECTIVE'
      WHEN admission_type IN (
             'EU OBSERVATION','DIRECT OBSERVATION','EW EMER.','DIRECT EMER.',
             'AMBULATORY OBSERVATION','OBSERVATION ADMIT','URGENT'
           )
        THEN 'EMERGENCY'
      ELSE admission_type
    END AS admission_group
  FROM `mimic-iv-412215.hosp.admissions`
),
previous_completed AS (
  SELECT
    cur.hadm_id,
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
)
SELECT
  COUNT(*) AS invalid_previous_discharge_boundaries
FROM admissions_typed cur
JOIN previous_completed p USING (hadm_id)
WHERE p.previous_dischtime >= cur.admittime;

-- 5. Distribution and reproducibility reference values.
SELECT
  COUNTIF(first_admission_flag = 1) AS first_admissions,
  COUNTIF(days_since_last_discharge = -1.0) AS no_prior_completed_discharge,
  AVG(IF(days_since_last_discharge >= 0, days_since_last_discharge, NULL))
    AS mean_days_since_last_discharge,
  MAX(unplanned_readmissions_count) AS max_previous_uhrs,
  AVG(unplanned_readmissions_count) AS mean_previous_uhrs
FROM `mimic-iv-412215.hosp.common_patient_history`;

-- 6. Count the distinct admissions that qualify as UHR episodes under the
--    intended historical definition. This is not the same as the number of
--    positive Chapter 4 index admissions.
WITH admissions_typed AS (
  SELECT
    hadm_id, subject_id, admittime, dischtime,
    CASE
      WHEN admission_type IN ('ELECTIVE', 'SURGICAL SAME DAY ADMISSION')
        THEN 'ELECTIVE'
      WHEN admission_type IN (
             'EU OBSERVATION','DIRECT OBSERVATION','EW EMER.','DIRECT EMER.',
             'AMBULATORY OBSERVATION','OBSERVATION ADMIT','URGENT'
           )
        THEN 'EMERGENCY'
      ELSE admission_type
    END AS admission_group
  FROM `mimic-iv-412215.hosp.admissions`
),
previous_completed AS (
  SELECT
    cur.hadm_id,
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
)
SELECT
  COUNTIF(
    cur.admission_group = 'EMERGENCY'
    AND p.previous_dischtime IS NOT NULL
    AND cur.admittime > p.previous_dischtime
    AND cur.admittime <= TIMESTAMP_ADD(p.previous_dischtime, INTERVAL 30 DAY)
  ) AS distinct_uhr_admission_episodes
FROM admissions_typed cur
LEFT JOIN previous_completed p USING (hadm_id);
