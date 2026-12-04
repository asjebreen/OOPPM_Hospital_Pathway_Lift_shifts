-- ============================================================================
-- COMMON PATIENT DEMOGRAPHIC FEATURES
-- MIMIC-IV / BigQuery
-- ============================================================================
-- PURPOSE
--   Creates one reusable admission-level table containing demographic
--   attributes used across the thesis case studies:
--
--     * age_group
--     * gender
--     * race
--     * insurance
--     * marital_status
--
-- ROLE IN THE DATA PIPELINE
--   These variables are derived from MIMIC-IV patient/admission attributes and
--   do not depend on a case-study-specific event-log prefix or decision point.
--   The table is therefore generated once and reused by the downstream
--   case-study preparation queries.
--
-- SOURCE TABLES
--   MIMIC-IV hosp.admissions
--   MIMIC-IV hosp.patients
--
-- ---------------------------------------------------------------------------
-- AGE DERIVATION
-- ---------------------------------------------------------------------------
--   MIMIC-IV does not provide an unshifted date of birth. Instead, the patients
--   table provides:
--
--     anchor_age  : the patient's age in the shifted anchor_year
--     anchor_year : the patient's shifted reference year
--
--   Admission age is therefore DERIVED as:
--
--       anchor_age + (calendar year of admittime - anchor_year)
--
--   This is a whole-year approximation based on the information released by
--   MIMIC-IV; it should not be described as an exact age calculated from date
--   of birth.
--
--   MIMIC-IV also applies special de-identification to older patients:
--   if a patient is older than 89 in the anchor year, anchor_age is set to 91
--   regardless of the patient's true age. Exact ages for these patients cannot
--   therefore be recovered. The thesis uses a single terminal age group, 88+,
--   so this top-coding does not require attempting to reconstruct exact ages.
--
-- AGE GROUPS
--   The derived admission age is grouped into the eight categories used in the
--   thesis experiments:
--
--       18-27
--       28-37
--       38-47
--       48-57
--       58-67
--       68-77
--       78-87
--       88+
--
--   Lower bounds are inclusive and upper bounds are exclusive, matching the
--   original pandas pd.cut(..., right=False) implementation.
--
--   Admissions with a derived age below 18 are assigned NULL rather than being
--   incorrectly labelled as 18-27. The thesis cohorts are restricted to adult
--   patients, so such rows should not enter the final experimental cohorts.
--
-- ---------------------------------------------------------------------------
-- GENDER
-- ---------------------------------------------------------------------------
--   The source value is patients.gender and is retained without recoding.
--   The column name "gender" is preserved because that is the MIMIC-IV field
--   name and the variable name used in the thesis implementation. MIMIC-IV
--   documentation describes this source field as genotypical sex.
--
-- ---------------------------------------------------------------------------
-- RACE GROUPING
-- ---------------------------------------------------------------------------
--   admissions.race is an admission-level demographic field and can vary
--   between admissions for the same patient.
--
--   The original detailed MIMIC-IV race values are consolidated using the
--   thesis-defined grouping below:
--
--     ASIAN
--       any value beginning with "ASIAN"
--
--     WHITE
--       any value beginning with "WHITE", plus "PORTUGUESE"
--
--     HISPANIC/LATINO
--       any value beginning with "HISPANIC", plus "SOUTH AMERICAN"
--
--     BLACK/AFRICAN AMERICAN
--       any value beginning with "BLACK"
--
--     OTHER/UNKNOWN
--       all remaining values, including missing/unrecognised values
--
--   These are analytical consolidation rules defined for the thesis. They
--   should not be presented as an official MIMIC-IV, AHRQ, or census race/
--   ethnicity classification.
--
-- ---------------------------------------------------------------------------
-- INSURANCE AND MARITAL STATUS
-- ---------------------------------------------------------------------------
--   admissions.insurance and admissions.marital_status are retained at their
--   MIMIC-IV admission-level granularity. Missing SQL NULL values are replaced
--   by the explicit category "Unknown" so that downstream categorical encoding
--   does not silently discard missing observations.
--
--   These fields can legitimately change between admissions for the same
--   patient because they are recorded for each hospital admission.
--
-- ---------------------------------------------------------------------------
-- TEMPORAL AVAILABILITY
-- ---------------------------------------------------------------------------
--   The selected demographic attributes are treated as admission-level
--   information available at or from the current admission record. Unlike the
--   discharge-coded ICD diagnosis features, this table does not derive values
--   from future admissions or from events occurring after a within-admission
--   decision point.
--
-- OUTPUT
--   One row per hospital admission (hadm_id):
--     patient_id
--     hadm_id
--     age_group
--     gender
--     race
--     insurance
--     marital_status
--
-- NOTE ON TABLE NAME
--   The existing output table name common_patients_demographics is retained to
--   avoid breaking downstream notebook/query references, although the SQL file
--   itself is named common_patient_demographics.sql.
-- ============================================================================

CREATE OR REPLACE TABLE
  `mimic-iv-412215.hosp.common_patient_demographics` AS

WITH base AS (
  SELECT
    a.hadm_id,
    a.subject_id,
    p.anchor_age,
    p.anchor_year,
    EXTRACT(YEAR FROM a.admittime) AS admit_year,
    p.gender,
    a.race,
    a.insurance,
    a.marital_status
  FROM `mimic-iv-412215.hosp.admissions` a
  INNER JOIN `mimic-iv-412215.hosp.patients` p
    ON p.subject_id = a.subject_id
),

with_age AS (
  SELECT
    *,
    -- Derived whole-year age at this admission.
    -- For patients older than 89 in anchor_year, MIMIC-IV sets anchor_age = 91;
    -- consequently exact ages in the oldest group are intentionally unavailable.
    anchor_age + (admit_year - anchor_year) AS age_for_binning
  FROM base
)

SELECT
  subject_id AS patient_id,
  hadm_id,

  -- Eight thesis age groups. Values below 18 are intentionally left NULL
  -- rather than being misclassified into the first adult group.
  CASE
    WHEN age_for_binning < 18 THEN NULL
    WHEN age_for_binning < 28 THEN '18-27'
    WHEN age_for_binning < 38 THEN '28-37'
    WHEN age_for_binning < 48 THEN '38-47'
    WHEN age_for_binning < 58 THEN '48-57'
    WHEN age_for_binning < 68 THEN '58-67'
    WHEN age_for_binning < 78 THEN '68-77'
    WHEN age_for_binning < 88 THEN '78-87'
    ELSE '88+'
  END AS age_group,

  -- Retained directly from MIMIC-IV patients.gender.
  gender,

  -- Thesis-defined consolidation of detailed MIMIC-IV race values.
  CASE
    WHEN STARTS_WITH(race, 'ASIAN')    THEN 'ASIAN'
    WHEN STARTS_WITH(race, 'WHITE')    THEN 'WHITE'
    WHEN race = 'PORTUGUESE'           THEN 'WHITE'
    WHEN STARTS_WITH(race, 'HISPANIC') THEN 'HISPANIC/LATINO'
    WHEN race = 'SOUTH AMERICAN'       THEN 'HISPANIC/LATINO'
    WHEN STARTS_WITH(race, 'BLACK')    THEN 'BLACK/AFRICAN AMERICAN'
    ELSE 'OTHER/UNKNOWN'
  END AS race,

  -- Preserve the original MIMIC-IV categories; make SQL NULL explicit.
  COALESCE(insurance, 'Unknown') AS insurance,
  COALESCE(marital_status, 'Unknown') AS marital_status

FROM with_age;
