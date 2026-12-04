-- ============================================================================
-- common_diagnosis_categories_chronic.sql
-- Prior-history diagnosis categories and chronic clinical-category count
-- GoogleSQL / BigQuery
-- ============================================================================
-- PURPOSE
--   Create a shared admission-level feature table for Chapters 4, 5 and 6.
--   Features summarise eligible prior recorded admissions, not diagnoses from
--   the target admission. Values are fixed at the target admission start and
--   are not recalculated from event-log prefixes at later decision points.
--
-- OUTPUT CONTRACT
--   Table: mimic-iv-412215.hosp.common_diagnosis_categories_chronic
--   Grain/key: exactly one row per admissions.hadm_id (the target admission).
--   Columns: hadm_id, 18 broad diagnosis-category counts, and chronic_count.
--   All 19 feature values are non-null, non-negative INT64 counts.
--   All admissions are retained, including those without eligible history.
--
-- SOURCE DEPENDENCIES
--   mimic-iv-412215.hosp.admissions
--   mimic-iv-412215.hosp.diagnoses_icd
--   mimic-iv-412215.hosp.lookup_AHRQ_diagnosis_chronic_icd9
--     Approved chronic ICD-9-CM to CCS associations (CCI/CCS 2015).
--   mimic-iv-412215.hosp.lookup_AHRQ_diagnosis_chronic_icd10
--     Approved chronic ICD-10-CM to CCSR associations (CCIR/CCSR v2026.1).
--   The lookup tables must be built and validated before this query is run.
--   admissions must have unique, non-null hadm_id values and non-null
--   subject_id/admittime. Null discharges and negative source intervals are
--   handled by the history-source eligibility rule below, not repaired.
--
-- TEMPORAL ELIGIBILITY
--   A source admission qualifies only when:
--     source.subject_id = target.subject_id
--     AND source.hadm_id != target.hadm_id
--     AND source.dischtime IS NOT NULL
--     AND source.dischtime >= source.admittime
--     AND source.dischtime < target.admittime
--   The comparison uses exact timestamps; an equal source discharge/target
--   admission time is excluded. A zero-length source admission is allowed when
--   its discharge is strictly before the target starts. The explicit key
--   exclusion prevents the target from acting as its own historical source.
--   Overlapping admissions not yet discharged at the target start and future
--   admissions cannot contribute. All qualifying history in the available data
--   is used; no lookback limit or recency weighting is applied.
--
-- SOURCE-INTERVAL HANDLING
--   A source with dischtime < its own admittime has an invalid completion time
--   and contributes no diagnoses to any target. A null source dischtime also
--   cannot establish prior completion. Do not swap, clip or impute timestamps.
--   These exclusions apply ONLY to historical contributions: all admissions
--   remain target rows in this common table, including negative-interval rows,
--   and may receive valid earlier history. Case-study cohort rules are unchanged.
--   The validator reports raw interval exclusions descriptively and requires
--   the eligible history/reference sets to contain no invalid sources.
--
-- AVAILABILITY ASSUMPTION
--   Prior admission completion is the operational proxy for availability of
--   historical coded diagnoses. Actual diagnosis coding/finalisation times
--   are not checked by this query. The temporal restriction establishes prior
--   completed-admission history, not verified code-level availability times.
--
-- FEATURE DEFINITIONS
--   Broad categories: count distinct (icd_version, icd_code) pairs assigned to
--   each of the 18 thesis-defined categories across eligible prior history.
--   A repeated code contributes once per target even when present in multiple
--   source admissions. Different code versions remain distinct.
--
--   chronic_count: count distinct chronic clinical categories across the same
--   eligible history, not diagnosis codes and not a sum of per-admission counts.
--   Each ICD-9 code contributes its approved CCS category; each ICD-10 code
--   contributes all approved associated CCSR categories. Internal prefixes
--   ICD9_CCS: and ICD10_CCSR: prevent identifier collisions. This does not
--   harmonise equivalent concepts across the two classification systems.
--
-- CATEGORY MAPPING
--   ICD-9-CM: numeric chapter ranges; V-codes map to misc2 except V4985
--   (nervous) and V8551 (endocrine); external-cause E-codes are excluded.
--   ICD-10-CM: chapter letters/ranges; D00-D49 map to neoplasms, D50-D89 to
--   blood; G/H to nervous; S/T to injury; Z to misc2. U and V/W/X/Y are excluded.
--   Unmapped or null codes do not contribute to the broad counts. Chronic
--   lookup membership is evaluated separately from the broad-category mapping.
--
-- ZERO / MISSINGNESS SEMANTICS
--   Zero means no qualifying recorded evidence for that feature. It can arise
--   from no eligible prior recorded admission, no contributing diagnosis, or
--   no applicable chronic lookup category. It does not establish absence of
--   disease or absence of healthcare history outside the available records.
--   A missing output row is an integrity failure, not this zero-history state.
--
-- EXECUTION / VALIDATION
--   Run this creation query, then common_diagnosis_categories_chronic_validation.sql
--   against unchanged source tables and lookups. Rebuild downstream materialised
--   features and invalidate dependent notebook caches when this table is rebuilt.
-- ============================================================================

CREATE OR REPLACE TABLE
  `mimic-iv-412215.hosp.common_diagnosis_categories_chronic` AS

-- Admission identifiers and exact source timestamps.
WITH admission_dates AS (
  SELECT hadm_id, subject_id, admittime, dischtime
  FROM `mimic-iv-412215.hosp.admissions`
),

-- Eligible history is fixed at target admission start. Exclude self-matches
-- and invalid source intervals without filtering the target admission set.
prior_admission_map AS (
  SELECT
    target.hadm_id   AS target_hadm_id,
    prior.hadm_id     AS source_hadm_id
  FROM admission_dates target
  JOIN admission_dates prior
    ON  prior.subject_id = target.subject_id
    AND prior.hadm_id    != target.hadm_id
    AND prior.dischtime IS NOT NULL
    AND prior.dischtime >= prior.admittime
    AND prior.dischtime  < target.admittime
),

-- Remove repeated versioned codes within a source admission.
diagnoses_dedup AS (
  SELECT DISTINCT hadm_id, icd_version, icd_code
  FROM `mimic-iv-412215.hosp.diagnoses_icd`
  WHERE icd_code IS NOT NULL
),

-- Thesis-defined broad categories; retain code identity for history deduplication.
icd9_diag AS (
  SELECT
    d.hadm_id,
    d.icd_code,
    9 AS icd_version,
    CASE
      WHEN d.icd_code = 'V4985' THEN 'nervous'
      WHEN d.icd_code = 'V8551' THEN 'endocrine'
      WHEN STARTS_WITH(d.icd_code, 'V') THEN 'misc2'
      WHEN STARTS_WITH(d.icd_code, 'E') THEN NULL
      WHEN SAFE_CAST(SUBSTR(d.icd_code, 1, 3) AS INT64) BETWEEN 1 AND 139 THEN 'infectious'
      WHEN SAFE_CAST(SUBSTR(d.icd_code, 1, 3) AS INT64) BETWEEN 140 AND 239 THEN 'neoplasms'
      WHEN SAFE_CAST(SUBSTR(d.icd_code, 1, 3) AS INT64) BETWEEN 240 AND 279 THEN 'endocrine'
      WHEN SAFE_CAST(SUBSTR(d.icd_code, 1, 3) AS INT64) BETWEEN 280 AND 289 THEN 'blood'
      WHEN SAFE_CAST(SUBSTR(d.icd_code, 1, 3) AS INT64) BETWEEN 290 AND 319 THEN 'mental'
      WHEN SAFE_CAST(SUBSTR(d.icd_code, 1, 3) AS INT64) BETWEEN 320 AND 389 THEN 'nervous'
      WHEN SAFE_CAST(SUBSTR(d.icd_code, 1, 3) AS INT64) BETWEEN 390 AND 459 THEN 'circulatory'
      WHEN SAFE_CAST(SUBSTR(d.icd_code, 1, 3) AS INT64) BETWEEN 460 AND 519 THEN 'respiratory'
      WHEN SAFE_CAST(SUBSTR(d.icd_code, 1, 3) AS INT64) BETWEEN 520 AND 579 THEN 'digestive'
      WHEN SAFE_CAST(SUBSTR(d.icd_code, 1, 3) AS INT64) BETWEEN 580 AND 629 THEN 'genitourinary'
      WHEN SAFE_CAST(SUBSTR(d.icd_code, 1, 3) AS INT64) BETWEEN 630 AND 679 THEN 'pregnancy'
      WHEN SAFE_CAST(SUBSTR(d.icd_code, 1, 3) AS INT64) BETWEEN 680 AND 709 THEN 'skin'
      WHEN SAFE_CAST(SUBSTR(d.icd_code, 1, 3) AS INT64) BETWEEN 710 AND 739 THEN 'muscular'
      WHEN SAFE_CAST(SUBSTR(d.icd_code, 1, 3) AS INT64) BETWEEN 740 AND 759 THEN 'congenital'
      WHEN SAFE_CAST(SUBSTR(d.icd_code, 1, 3) AS INT64) BETWEEN 760 AND 779 THEN 'prenatal'
      WHEN SAFE_CAST(SUBSTR(d.icd_code, 1, 3) AS INT64) BETWEEN 780 AND 799 THEN 'misc1'
      WHEN SAFE_CAST(SUBSTR(d.icd_code, 1, 3) AS INT64) BETWEEN 800 AND 999 THEN 'injury'
      ELSE NULL
    END AS category
  FROM diagnoses_dedup d
  WHERE d.icd_version = 9
),

icd10_diag AS (
  SELECT
    d.hadm_id,
    d.icd_code,
    10 AS icd_version,
    CASE
      WHEN SUBSTR(d.icd_code, 1, 1) IN ('A', 'B') THEN 'infectious'
      WHEN SUBSTR(d.icd_code, 1, 1) = 'C' THEN 'neoplasms'
      WHEN SUBSTR(d.icd_code, 1, 1) = 'D'
           AND SAFE_CAST(SUBSTR(d.icd_code, 2, 2) AS INT64) BETWEEN 0 AND 49 THEN 'neoplasms'
      WHEN SUBSTR(d.icd_code, 1, 1) = 'D'
           AND SAFE_CAST(SUBSTR(d.icd_code, 2, 2) AS INT64) BETWEEN 50 AND 89 THEN 'blood'
      WHEN SUBSTR(d.icd_code, 1, 1) = 'E' THEN 'endocrine'
      WHEN SUBSTR(d.icd_code, 1, 1) = 'F' THEN 'mental'
      WHEN SUBSTR(d.icd_code, 1, 1) IN ('G', 'H') THEN 'nervous'
      WHEN SUBSTR(d.icd_code, 1, 1) = 'I' THEN 'circulatory'
      WHEN SUBSTR(d.icd_code, 1, 1) = 'J' THEN 'respiratory'
      WHEN SUBSTR(d.icd_code, 1, 1) = 'K' THEN 'digestive'
      WHEN SUBSTR(d.icd_code, 1, 1) = 'N' THEN 'genitourinary'
      WHEN SUBSTR(d.icd_code, 1, 1) = 'O' THEN 'pregnancy'
      WHEN SUBSTR(d.icd_code, 1, 1) = 'L' THEN 'skin'
      WHEN SUBSTR(d.icd_code, 1, 1) = 'M' THEN 'muscular'
      WHEN SUBSTR(d.icd_code, 1, 1) = 'Q' THEN 'congenital'
      WHEN SUBSTR(d.icd_code, 1, 1) = 'P' THEN 'prenatal'
      WHEN SUBSTR(d.icd_code, 1, 1) = 'R' THEN 'misc1'
      WHEN SUBSTR(d.icd_code, 1, 1) IN ('S', 'T') THEN 'injury'
      WHEN SUBSTR(d.icd_code, 1, 1) = 'Z' THEN 'misc2'
      ELSE NULL
    END AS category
  FROM diagnoses_dedup d
  WHERE d.icd_version = 10
),

-- Exclude codes outside the broad-category mapping from these 18 counts only.
all_diag_categorized_by_source AS (
  SELECT hadm_id AS source_hadm_id, icd_code, icd_version, category FROM icd9_diag WHERE category IS NOT NULL
  UNION ALL
  SELECT hadm_id AS source_hadm_id, icd_code, icd_version, category FROM icd10_diag WHERE category IS NOT NULL
),

-- Assign each eligible source admission to its target admissions.
all_diag_categorized_remapped AS (
  SELECT
    m.target_hadm_id AS hadm_id,
    d.icd_code,
    d.icd_version,
    d.category
  FROM prior_admission_map m
  JOIN all_diag_categorized_by_source d
    ON d.source_hadm_id = m.source_hadm_id
),

-- A versioned diagnosis code contributes once per target, across all its history.
all_diag_categorized AS (
  SELECT DISTINCT hadm_id, icd_version, icd_code, category
  FROM all_diag_categorized_remapped
),

-- Count the deduplicated historical codes in each broad category.
category_counts AS (
  SELECT
    hadm_id,
    COUNTIF(category = 'infectious') AS infectious,
    COUNTIF(category = 'neoplasms') AS neoplasms,
    COUNTIF(category = 'endocrine') AS endocrine,
    COUNTIF(category = 'blood') AS blood,
    COUNTIF(category = 'mental') AS mental,
    COUNTIF(category = 'nervous') AS nervous,
    COUNTIF(category = 'circulatory') AS circulatory,
    COUNTIF(category = 'respiratory') AS respiratory,
    COUNTIF(category = 'digestive') AS digestive,
    COUNTIF(category = 'genitourinary') AS genitourinary,
    COUNTIF(category = 'pregnancy') AS pregnancy,
    COUNTIF(category = 'skin') AS skin,
    COUNTIF(category = 'muscular') AS muscular,
    COUNTIF(category = 'congenital') AS congenital,
    COUNTIF(category = 'prenatal') AS prenatal,
    COUNTIF(category = 'misc1') AS misc1,
    COUNTIF(category = 'injury') AS injury,
    COUNTIF(category = 'misc2') AS misc2
  FROM all_diag_categorized
  GROUP BY hadm_id
),

-- Lookups already contain the approved chronic-code/category associations.
-- Namespace the category identifiers; ICD-9 CCS and ICD-10 CCSR are not merged.
chronic_icd9_categories_by_source AS (
  SELECT DISTINCT
    d.hadm_id AS source_hadm_id,
    CONCAT('ICD9_CCS:', c.Category) AS clinical_category
  FROM diagnoses_dedup d
  JOIN `mimic-iv-412215.hosp.lookup_AHRQ_diagnosis_chronic_icd9` c
    ON d.icd_code = c.ICD_Code
  WHERE d.icd_version = 9
),

chronic_icd10_categories_by_source AS (
  SELECT DISTINCT
    d.hadm_id AS source_hadm_id,
    CONCAT('ICD10_CCSR:', c.Category) AS clinical_category
  FROM diagnoses_dedup d
  JOIN `mimic-iv-412215.hosp.lookup_AHRQ_diagnosis_chronic_icd10` c
    ON d.icd_code = c.ICD_Code
  WHERE d.icd_version = 10
),

all_chronic_categories_by_source AS (
  SELECT source_hadm_id, clinical_category FROM chronic_icd9_categories_by_source
  UNION ALL
  SELECT source_hadm_id, clinical_category FROM chronic_icd10_categories_by_source
),

-- Apply the same eligible-history rule to chronic clinical categories.
all_chronic_categories AS (
  SELECT
    m.target_hadm_id AS hadm_id,
    c.clinical_category
  FROM prior_admission_map m
  JOIN all_chronic_categories_by_source c
    ON c.source_hadm_id = m.source_hadm_id
),

-- Count each prefixed category once, regardless of codes or source admissions.
chronic_counts AS (
  SELECT
    hadm_id,
    COUNT(DISTINCT clinical_category) AS chronic_count
  FROM all_chronic_categories
  GROUP BY hadm_id
)

-- Dense output: zero means no qualifying recorded evidence for this feature.
SELECT
  a.hadm_id,
  COALESCE(cc.infectious, 0) AS infectious,
  COALESCE(cc.neoplasms, 0) AS neoplasms,
  COALESCE(cc.endocrine, 0) AS endocrine,
  COALESCE(cc.blood, 0) AS blood,
  COALESCE(cc.mental, 0) AS mental,
  COALESCE(cc.nervous, 0) AS nervous,
  COALESCE(cc.circulatory, 0) AS circulatory,
  COALESCE(cc.respiratory, 0) AS respiratory,
  COALESCE(cc.digestive, 0) AS digestive,
  COALESCE(cc.genitourinary, 0) AS genitourinary,
  COALESCE(cc.pregnancy, 0) AS pregnancy,
  COALESCE(cc.skin, 0) AS skin,
  COALESCE(cc.muscular, 0) AS muscular,
  COALESCE(cc.congenital, 0) AS congenital,
  COALESCE(cc.prenatal, 0) AS prenatal,
  COALESCE(cc.misc1, 0) AS misc1,
  COALESCE(cc.injury, 0) AS injury,
  COALESCE(cc.misc2, 0) AS misc2,
  COALESCE(ch.chronic_count, 0) AS chronic_count
FROM `mimic-iv-412215.hosp.admissions` a
LEFT JOIN category_counts cc
  ON a.hadm_id = cc.hadm_id
LEFT JOIN chronic_counts ch
  ON a.hadm_id = ch.hadm_id;
