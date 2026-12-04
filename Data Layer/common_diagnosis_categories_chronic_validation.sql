-- ============================================================================
-- common_diagnosis_categories_chronic_validation.sql
-- Independent validation for common_diagnosis_categories_chronic
-- GoogleSQL / BigQuery
-- ============================================================================
-- VALIDATION CONTRACT
--   Vxx = validation / violation checks; all violation counts must be zero.
--   Dxx = descriptive diagnostics; their ordinary counts/statistics need not be zero.
--   ASSERT = executable invariants, evaluated after all diagnostic result sets.
--
-- EXECUTION
--   Run common_diagnosis_categories_chronic.sql first, then run this ENTIRE file
--   as one GoogleSQL multi-statement script in the same BigQuery location.
--   Keep admissions, diagnoses_icd, both chronic lookups and the feature table
--   unchanged during creation and validation. Only temporary tables are written.
--   Every emitted SELECT includes result_set. A final ASSERT failure means that
--   the materialised table or a required source precondition is not acceptable.
--   Inspect Vxx results before rebuilding dependent features/notebook caches.
--   A missing table or incompatible required column can instead cause a SQL
--   execution error; that is a failure, not a passed validation. The schema
--   contract is also checked explicitly against INFORMATION_SCHEMA.COLUMNS.
--
-- FROZEN METHOD
--   One row per admissions.hadm_id; 18 distinct versioned-code category counts
--   and one distinct prefixed chronic-category count. Eligible sources belong
--   to the same patient, differ from the target hadm_id, have a non-null
--   dischtime >= their own admittime, and have dischtime strictly before target
--   admittime. Negative-interval and null-discharge admissions are excluded as
--   history SOURCES only; all admissions remain output TARGETS.
--   Zero means no qualifying evidence in the available prior recorded history.
--   Prior discharge is an availability proxy, not a code-finalisation timestamp.
--   No current-admission diagnoses or post-admission updates to history are used.
--
-- INDEPENDENT RECONSTRUCTION
--   Production categorises source-admission codes, remaps eligible admissions,
--   then deduplicates within each target. This validator instead first finds
--   each patient's earliest VALID completed-admission discharge for every
--   versioned code. Invalid intervals are excluded BEFORE MIN(dischtime), so
--   an invalid early observation cannot mask a later valid observation of the
--   same code. A code is eligible exactly when its earliest valid completion
--   is before target admittime. Code identity is unique BEFORE mapping.
--   A valid source cannot self-match: its dischtime >= its own admittime is
--   incompatible with completion strictly before that same admission starts.
--   This is equivalent for the complete-history, no-lookback-limit definition.
--   Broad and chronic expected values are rebuilt from diagnoses/lookups,
--   not from stored features. Target admissions are not interval-filtered.
--   The approved clinical mappings are retained; lookup content is an upstream
--   dependency and this script does not externally revalidate that content.
--
-- CHECKS
--   V01  Output grain, feature domain and schema.
--   V02  Admission membership and completeness.
--   V03  All 19 features: full-population expected-versus-actual comparison.
--   V04  Strict temporal eligibility and targeted exclusion checks.
--   V05  Required admission keys, eligible-source integrity and reference keys.
--   V06  All zero-history targets and all targets with repeated historical codes.
--   D01  Per-feature distributions.
--   D02  History availability and exclusion-check coverage.
--   D03  Up to 50 deterministically ordered reconstruction mismatches, if any.
--   D04  Raw interval exclusions and retained target coverage; counts may be nonzero.
--   ASSERT section: fail on any Vxx violation, never on descriptive prevalence.
--
-- INTERPRETATION
--   Null feature values are retained in the long-form comparison. A missing
--   row, extra row or null value cannot silently become an expected zero.
--   The output has no source-lineage columns. Temporal validation therefore
--   tests equality to a strictly historical reconstruction, not an inferred
--   record of which source rows were used to build an otherwise equal value.
--   Exact-boundary/overlap/repetition cohorts may legitimately be empty; D02
--   reports their coverage. V03 always compares every admission and feature.
--   Raw negative-interval counts belong to D04, not to a zero-count assertion.
--   V04 additionally compares targets exposed to excluded-source candidates;
--   V05 requires that no invalid source enters the reference reconstruction.
--   Output equality cannot prove source lineage when two paths yield the same
--   counts; no claim of stored row-level provenance is made.
--   No historical means, maxima or cohort counts are hard-coded as invariants.
-- ============================================================================

-- ============================================================================
-- Shared inputs and expected schema
-- ============================================================================
CREATE OR REPLACE TEMP TABLE v_admissions AS
SELECT hadm_id, subject_id, admittime, dischtime
FROM `mimic-iv-412215.hosp.admissions`;

CREATE OR REPLACE TEMP TABLE v_diagnoses AS
SELECT DISTINCT hadm_id, icd_version, icd_code
FROM `mimic-iv-412215.hosp.diagnoses_icd`
WHERE icd_code IS NOT NULL;

CREATE OR REPLACE TEMP TABLE v_lookup AS
SELECT 9 AS icd_version, ICD_Code AS icd_code,
       CONCAT('ICD9_CCS:', Category) AS clinical_category
FROM `mimic-iv-412215.hosp.lookup_AHRQ_diagnosis_chronic_icd9`
UNION ALL
SELECT 10 AS icd_version, ICD_Code AS icd_code,
       CONCAT('ICD10_CCSR:', Category) AS clinical_category
FROM `mimic-iv-412215.hosp.lookup_AHRQ_diagnosis_chronic_icd10`;

CREATE OR REPLACE TEMP TABLE v_expected_schema AS
SELECT 1 AS ordinal_position, 'hadm_id' AS column_name, 'INT64' AS data_type
UNION ALL
SELECT 2, 'infectious', 'INT64'
UNION ALL
SELECT 3, 'neoplasms', 'INT64'
UNION ALL
SELECT 4, 'endocrine', 'INT64'
UNION ALL
SELECT 5, 'blood', 'INT64'
UNION ALL
SELECT 6, 'mental', 'INT64'
UNION ALL
SELECT 7, 'nervous', 'INT64'
UNION ALL
SELECT 8, 'circulatory', 'INT64'
UNION ALL
SELECT 9, 'respiratory', 'INT64'
UNION ALL
SELECT 10, 'digestive', 'INT64'
UNION ALL
SELECT 11, 'genitourinary', 'INT64'
UNION ALL
SELECT 12, 'pregnancy', 'INT64'
UNION ALL
SELECT 13, 'skin', 'INT64'
UNION ALL
SELECT 14, 'muscular', 'INT64'
UNION ALL
SELECT 15, 'congenital', 'INT64'
UNION ALL
SELECT 16, 'prenatal', 'INT64'
UNION ALL
SELECT 17, 'misc1', 'INT64'
UNION ALL
SELECT 18, 'injury', 'INT64'
UNION ALL
SELECT 19, 'misc2', 'INT64'
UNION ALL
SELECT 20, 'chronic_count', 'INT64';

CREATE OR REPLACE TEMP TABLE v_actual_schema AS
SELECT column_name, ordinal_position, data_type
FROM `mimic-iv-412215.hosp.INFORMATION_SCHEMA.COLUMNS`
WHERE table_name = 'common_diagnosis_categories_chronic';

CREATE OR REPLACE TEMP TABLE v_schema_comparison AS
SELECT e.column_name AS expected_column, a.column_name AS actual_column,
       e.data_type AS expected_type, a.data_type AS actual_type,
       e.ordinal_position AS expected_position,
       a.ordinal_position AS actual_position
FROM v_expected_schema e
FULL OUTER JOIN v_actual_schema a
  ON a.column_name = e.column_name;

CREATE OR REPLACE TEMP TABLE v_actual AS
SELECT *
FROM `mimic-iv-412215.hosp.common_diagnosis_categories_chronic`;

-- INCLUDE NULLS is essential: a null cell must remain visible to the checks.
CREATE OR REPLACE TEMP TABLE v_actual_long AS
SELECT hadm_id, feature_name, actual_value, TRUE AS actual_present
FROM v_actual
UNPIVOT INCLUDE NULLS (
  actual_value FOR feature_name IN (
    infectious, neoplasms, endocrine, blood,
    mental, nervous, circulatory, respiratory,
    digestive, genitourinary, pregnancy, skin,
    muscular, congenital, prenatal, misc1,
    injury, misc2, chronic_count
  )
);

-- ============================================================================
-- Independent reference: historical code identity before category assignment
-- ============================================================================
-- Filter only the history-source pool. v_admissions remains the complete
-- target population. Zero-length completed intervals are intentionally allowed.
CREATE OR REPLACE TEMP TABLE v_history_sources AS
SELECT hadm_id, subject_id, admittime, dischtime
FROM v_admissions
WHERE dischtime IS NOT NULL
  AND dischtime >= admittime;

-- One record per valid completed source-admission/versioned-code combination.
-- Keep source time/key fields for explicit reference-source integrity checks.
CREATE OR REPLACE TEMP TABLE v_code_observations AS
SELECT DISTINCT a.subject_id, a.hadm_id AS source_hadm_id,
                a.admittime AS source_admittime, a.dischtime,
                d.icd_version, d.icd_code
FROM v_history_sources a
JOIN v_diagnoses d
  ON d.hadm_id = a.hadm_id
WHERE d.icd_version IN (9, 10);

CREATE OR REPLACE TEMP TABLE v_first_code_completion AS
SELECT subject_id, icd_version, icd_code,
       MIN(dischtime) AS first_completed_at
FROM v_code_observations
GROUP BY subject_id, icd_version, icd_code;

CREATE OR REPLACE TEMP TABLE v_target_codes AS
SELECT t.hadm_id, t.admittime AS target_admittime,
       d.icd_version, d.icd_code, d.first_completed_at
FROM v_admissions t
JOIN v_first_code_completion d
  ON d.subject_id = t.subject_id
 AND d.first_completed_at < t.admittime;

-- The same approved CASE mappings, applied to the already-unique history codes.
CREATE OR REPLACE TEMP TABLE v_categorized_codes AS
SELECT d.hadm_id, d.icd_version, d.icd_code,
  CASE
    WHEN d.icd_version = 9 THEN CASE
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
    END
    WHEN d.icd_version = 10 THEN CASE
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
    END
    ELSE NULL
  END AS category
FROM v_target_codes d;

CREATE OR REPLACE TEMP TABLE v_expected_chronic_categories AS
SELECT DISTINCT d.hadm_id, l.clinical_category
FROM v_target_codes d
JOIN v_lookup l
  ON l.icd_version = d.icd_version
 AND l.icd_code = d.icd_code
WHERE l.clinical_category IS NOT NULL;

CREATE OR REPLACE TEMP TABLE v_expected_nonzero AS
SELECT hadm_id, category AS feature_name, COUNT(*) AS expected_value
FROM v_categorized_codes
WHERE category IS NOT NULL
GROUP BY hadm_id, category
UNION ALL
SELECT hadm_id, 'chronic_count' AS feature_name, COUNT(*) AS expected_value
FROM v_expected_chronic_categories
GROUP BY hadm_id;

-- Densify independently; do not infer absence from the materialised table.
CREATE OR REPLACE TEMP TABLE v_expected_long AS
SELECT a.hadm_id, s.column_name AS feature_name,
       COALESCE(n.expected_value, 0) AS expected_value,
       TRUE AS expected_present
FROM v_admissions a
CROSS JOIN v_expected_schema s
LEFT JOIN v_expected_nonzero n
  ON n.hadm_id = a.hadm_id
 AND n.feature_name = s.column_name
WHERE s.column_name != 'hadm_id';

CREATE OR REPLACE TEMP TABLE v_comparison AS
SELECT COALESCE(e.hadm_id, a.hadm_id) AS hadm_id,
       COALESCE(e.feature_name, a.feature_name) AS feature_name,
       e.expected_value, a.actual_value,
       e.expected_present, a.actual_present,
       (e.expected_present IS NULL OR a.actual_present IS NULL
        OR e.expected_value IS DISTINCT FROM a.actual_value) AS is_mismatch
FROM v_expected_long e
FULL OUTER JOIN v_actual_long a
  ON a.hadm_id = e.hadm_id
 AND a.feature_name = e.feature_name;

-- ============================================================================
-- Target groups for temporal, zero-history and repeated-code checks
-- ============================================================================
-- NOT EXISTS implements the full eligibility rule, including later admissions
-- whose earlier-starting admissions have not yet completed.
CREATE OR REPLACE TEMP TABLE v_zero_history_targets AS
SELECT t.hadm_id
FROM v_admissions t
WHERE NOT EXISTS (
  SELECT 1
  FROM v_history_sources s
  WHERE s.subject_id = t.subject_id
    AND s.hadm_id != t.hadm_id
    AND s.dischtime < t.admittime
);

-- Current-only codes may share a broad category with historical codes.
-- Compare the complete expected counts for these targets, not category presence.
CREATE OR REPLACE TEMP TABLE v_current_only_targets AS
SELECT DISTINCT t.hadm_id
FROM v_admissions t
JOIN v_diagnoses d
  ON d.hadm_id = t.hadm_id
LEFT JOIN v_target_codes h
  ON h.hadm_id = t.hadm_id
 AND h.icd_version = d.icd_version
 AND h.icd_code = d.icd_code
WHERE d.icd_version IN (9, 10)
  AND h.hadm_id IS NULL;

CREATE OR REPLACE TEMP TABLE v_boundary_targets AS
SELECT DISTINCT t.hadm_id
FROM v_admissions t
JOIN v_history_sources s
  ON s.subject_id = t.subject_id
 AND s.hadm_id != t.hadm_id
 AND s.dischtime = t.admittime;

CREATE OR REPLACE TEMP TABLE v_overlap_targets AS
SELECT DISTINCT t.hadm_id
FROM v_admissions t
JOIN v_admissions s
  ON s.subject_id = t.subject_id
 AND s.hadm_id != t.hadm_id
 AND s.admittime < t.admittime
 AND (s.dischtime > t.admittime OR s.dischtime IS NULL);

-- Targets whose patient's excluded negative-interval admissions have a
-- recorded discharge before target start. Include self candidates deliberately:
-- a malformed target interval must never admit its own diagnoses as history.
-- These are comparison targets, not eligible source-target pairs.
CREATE OR REPLACE TEMP TABLE v_invalid_source_targets AS
SELECT DISTINCT t.hadm_id
FROM v_admissions t
JOIN v_admissions s
  ON s.subject_id = t.subject_id
 AND s.dischtime < s.admittime
 AND s.dischtime < t.admittime;

-- The second valid completed source admission carrying a code identifies when that
-- code has occurred in at least two eligible sources. Repeated rows within a
-- single source admission do not create a second occurrence here.
CREATE OR REPLACE TEMP TABLE v_second_code_completion AS
SELECT subject_id, icd_version, icd_code, dischtime AS second_completed_at
FROM (
  SELECT subject_id, icd_version, icd_code, dischtime,
         ROW_NUMBER() OVER (
           PARTITION BY subject_id, icd_version, icd_code
           ORDER BY dischtime, source_hadm_id
         ) AS occurrence_number
  FROM v_code_observations
)
WHERE occurrence_number = 2;

CREATE OR REPLACE TEMP TABLE v_repeated_code_targets AS
SELECT DISTINCT t.hadm_id
FROM v_admissions t
JOIN v_second_code_completion s
  ON s.subject_id = t.subject_id
 AND s.second_completed_at < t.admittime;

-- ============================================================================
-- V01: output grain, required values, domain and schema
-- Expected: every reported violation count = 0.
-- ============================================================================
CREATE OR REPLACE TEMP TABLE v01 AS
SELECT
  (SELECT COUNT(*) FROM v_actual WHERE hadm_id IS NULL) AS null_hadm_rows,
  (SELECT COALESCE(SUM(n - 1), 0) FROM (
     SELECT hadm_id, COUNT(*) AS n FROM v_actual
     WHERE hadm_id IS NOT NULL GROUP BY hadm_id HAVING COUNT(*) > 1
   )) AS duplicate_hadm_rows,
  (SELECT COUNT(*) FROM v_actual_long WHERE actual_value IS NULL)
    AS null_feature_values,
  (SELECT COUNT(*) FROM v_actual_long WHERE actual_value < 0)
    AS negative_feature_values,
  (SELECT COUNT(*) FROM v_schema_comparison WHERE actual_column IS NULL)
    AS missing_columns,
  (SELECT COUNT(*) FROM v_schema_comparison WHERE expected_column IS NULL)
    AS unexpected_columns,
  (SELECT COUNT(*) FROM v_schema_comparison
   WHERE expected_column IS NOT NULL AND actual_column IS NOT NULL
     AND expected_type IS DISTINCT FROM actual_type) AS wrong_type_columns,
  (SELECT COUNT(*) FROM v_schema_comparison
   WHERE expected_column IS NOT NULL AND actual_column IS NOT NULL
     AND expected_position IS DISTINCT FROM actual_position)
    AS wrong_position_columns;

SELECT 'V01_table_integrity_and_schema' AS result_set, v01.* FROM v01;

-- ============================================================================
-- V02: full admission membership and completeness
-- Expected: all counts = 0. Feature rows outside admissions include null keys.
-- ============================================================================
CREATE OR REPLACE TEMP TABLE v02 AS
SELECT
  ABS((SELECT COUNT(*) FROM v_actual) - (SELECT COUNT(*) FROM v_admissions))
    AS absolute_row_count_difference,
  (SELECT COUNT(*) FROM v_admissions s WHERE NOT EXISTS (
     SELECT 1 FROM v_actual a WHERE a.hadm_id = s.hadm_id
   )) AS missing_admission_rows,
  (SELECT COUNT(*) FROM v_actual a WHERE NOT EXISTS (
     SELECT 1 FROM v_admissions s WHERE s.hadm_id = a.hadm_id
   )) AS extra_feature_rows;

SELECT 'V02_admission_coverage' AS result_set, v02.* FROM v02;

-- ============================================================================
-- V03: independent full-population reconstruction, including chronic_count
-- Expected: 19 rows; every mismatch/missing/extra count = 0.
-- Duplicate output keys are checked separately in V01 even if values agree.
-- ============================================================================
CREATE OR REPLACE TEMP TABLE v03 AS
SELECT feature_name,
       COUNTIF(is_mismatch) AS mismatched_feature_rows,
       COUNTIF(actual_present IS NULL) AS missing_feature_rows,
       COUNTIF(expected_present IS NULL) AS extra_feature_rows
FROM v_comparison
GROUP BY feature_name;

SELECT 'V03_independent_reconstruction' AS result_set, v03.*
FROM v03 ORDER BY feature_name;

-- ============================================================================
-- V04: temporal validity and exclusion checks
-- Expected: all counts = 0. A target count is not a code-contribution count.
-- Materialised values must match the full historical reference, including
-- targets with current-only codes, equal-time discharges, overlapping stays
-- or excluded negative-interval source candidates.
-- ============================================================================
CREATE OR REPLACE TEMP TABLE v04 AS
SELECT
  (SELECT COUNT(*) FROM v_target_codes
   WHERE first_completed_at IS NULL OR target_admittime IS NULL
      OR first_completed_at >= target_admittime)
    AS nonhistorical_reference_code_rows,
  (SELECT COUNT(DISTINCT c.hadm_id) FROM v_comparison c
   JOIN v_current_only_targets t ON t.hadm_id = c.hadm_id
   WHERE c.is_mismatch) AS current_only_targets_with_mismatches,
  (SELECT COUNT(DISTINCT c.hadm_id) FROM v_comparison c
   JOIN v_boundary_targets t ON t.hadm_id = c.hadm_id
   WHERE c.is_mismatch) AS exact_boundary_targets_with_mismatches,
  (SELECT COUNT(DISTINCT c.hadm_id) FROM v_comparison c
   JOIN v_overlap_targets t ON t.hadm_id = c.hadm_id
   WHERE c.is_mismatch) AS overlap_targets_with_mismatches,
  (SELECT COUNT(DISTINCT c.hadm_id) FROM v_comparison c
   JOIN v_invalid_source_targets t ON t.hadm_id = c.hadm_id
   WHERE c.is_mismatch) AS invalid_source_targets_with_mismatches;

SELECT 'V04_temporal_validity' AS result_set, v04.* FROM v04;

-- ============================================================================
-- V05: admission preconditions, eligible sources and reference-key integrity
-- Expected: all counts = 0. Null discharge and negative intervals in RAW
-- admissions are permitted only as excluded history sources (see D04).
-- The actual eligible pool/reference must contain no such source. Admission
-- identity/start-time failures remain fatal because every admission is a target.
-- Duplicated diagnosis rows and multi-category ICD-10 lookup mappings are
-- allowed; uniqueness is enforced at the correct feature grain.
-- ============================================================================
CREATE OR REPLACE TEMP TABLE v05 AS
SELECT
  (SELECT COUNT(*) FROM v_admissions WHERE hadm_id IS NULL)
    AS source_null_hadm_rows,
  (SELECT COALESCE(SUM(n - 1), 0) FROM (
     SELECT hadm_id, COUNT(*) AS n FROM v_admissions
     WHERE hadm_id IS NOT NULL GROUP BY hadm_id HAVING COUNT(*) > 1
   )) AS source_duplicate_hadm_rows,
  (SELECT COUNT(*) FROM v_admissions WHERE subject_id IS NULL)
    AS source_null_subject_rows,
  (SELECT COUNT(*) FROM v_admissions WHERE admittime IS NULL)
    AS source_null_admittime_rows,
  (SELECT COUNT(*) FROM v_history_sources
   WHERE hadm_id IS NULL OR subject_id IS NULL OR admittime IS NULL
      OR dischtime IS NULL OR dischtime < admittime)
    AS invalid_eligible_history_source_rows,
  (SELECT COUNT(*) FROM v_code_observations o
   LEFT JOIN v_history_sources s ON s.hadm_id = o.source_hadm_id
   WHERE s.hadm_id IS NULL
      OR o.subject_id IS DISTINCT FROM s.subject_id
      OR o.source_admittime IS DISTINCT FROM s.admittime
      OR o.dischtime IS DISTINCT FROM s.dischtime
      OR o.dischtime IS NULL OR o.source_admittime IS NULL
      OR o.dischtime < o.source_admittime)
    AS invalid_reference_source_rows,
  (SELECT COALESCE(SUM(n - 1), 0) FROM (
     SELECT hadm_id, icd_version, icd_code, COUNT(*) AS n
     FROM v_target_codes GROUP BY hadm_id, icd_version, icd_code
     HAVING COUNT(*) > 1
   )) AS duplicate_reference_code_rows,
  (SELECT COALESCE(SUM(n - 1), 0) FROM (
     SELECT hadm_id, clinical_category, COUNT(*) AS n
     FROM v_expected_chronic_categories GROUP BY hadm_id, clinical_category
     HAVING COUNT(*) > 1
   )) AS duplicate_reference_chronic_category_rows;

SELECT 'V05_source_and_reference_integrity' AS result_set, v05.* FROM v05;

-- ============================================================================
-- V06: zero-history semantics and repeated-code correctness
-- Expected: all counts = 0. Every feature is checked separately, so nulls or
-- offsetting positive/negative values cannot disappear in a summed-value test.
-- Repetition targets require TWO qualifying source admissions before the target.
-- ============================================================================
CREATE OR REPLACE TEMP TABLE v06 AS
SELECT
  (SELECT COUNT(*) FROM v_comparison c
   JOIN v_zero_history_targets t ON t.hadm_id = c.hadm_id
   WHERE c.actual_present IS NULL OR c.actual_value IS DISTINCT FROM 0)
    AS invalid_zero_history_feature_values,
  (SELECT COUNT(*) FROM v_comparison c
   JOIN v_repeated_code_targets t ON t.hadm_id = c.hadm_id
   WHERE c.is_mismatch AND c.feature_name != 'chronic_count')
    AS repeated_code_broad_feature_mismatches,
  (SELECT COUNT(*) FROM v_comparison c
   JOIN v_repeated_code_targets t ON t.hadm_id = c.hadm_id
   WHERE c.is_mismatch AND c.feature_name = 'chronic_count')
    AS repeated_code_chronic_feature_mismatches;

SELECT 'V06_history_semantics' AS result_set, v06.* FROM v06;

-- ============================================================================
-- D01: feature distributions (descriptive; no fixed expected mean/max/prevalence)
-- ============================================================================
SELECT 'D01_feature_distribution' AS result_set, feature_name,
       COUNT(*) AS feature_rows,
       COUNTIF(actual_value = 0) AS zero_values,
       COUNTIF(actual_value > 0) AS positive_values,
       COUNTIF(actual_value IS NULL) AS null_values,
       MIN(actual_value) AS minimum_value,
       AVG(actual_value) AS mean_value,
       MAX(actual_value) AS maximum_value
FROM v_actual_long
GROUP BY feature_name
ORDER BY feature_name;

-- ============================================================================
-- D02: coverage of history states and targeted temporal/repetition checks
-- Values describe this build; none is a required zero or a historical benchmark.
-- ============================================================================
SELECT 'D02_history_and_check_coverage' AS result_set,
  (SELECT COUNT(*) FROM v_admissions) AS source_admissions,
  (SELECT COUNT(*) FROM v_actual) AS feature_rows,
  (SELECT COUNT(*) FROM v_zero_history_targets) AS targets_without_eligible_history,
  (SELECT COUNT(*) FROM v_admissions) -
    (SELECT COUNT(*) FROM v_zero_history_targets) AS targets_with_eligible_history,
  (SELECT COUNT(DISTINCT hadm_id) FROM v_target_codes)
    AS targets_with_eligible_versioned_codes,
  (SELECT COUNT(*) FROM v_current_only_targets) AS targets_with_current_only_codes,
  (SELECT COUNT(*) FROM v_boundary_targets) AS targets_with_equal_time_discharge,
  (SELECT COUNT(*) FROM v_overlap_targets) AS targets_with_overlapping_prior_start,
  (SELECT COUNT(*) FROM v_repeated_code_targets) AS targets_with_repeated_prior_codes,
  (SELECT COUNT(*) FROM v_admissions WHERE dischtime IS NULL)
    AS source_admissions_with_null_discharge;

-- ============================================================================
-- D03: reconstruction failure examples; empty when V03 passes
-- LIMIT affects this display only. V03 and the assertions test all rows.
-- ============================================================================
SELECT 'D03_reconstruction_mismatch_examples' AS result_set,
       hadm_id, feature_name, expected_value, actual_value,
       expected_present, actual_present
FROM v_comparison
WHERE is_mismatch
ORDER BY hadm_id, feature_name, expected_value, actual_value
LIMIT 50;

-- ============================================================================
-- D04: raw interval exclusions (descriptive; do not assert these counts are zero)
-- Exclusion is from history contributions only. V02 still requires every target.
-- No source timestamps are changed and no fixed number of anomalies is assumed.
-- ============================================================================
SELECT 'D04_excluded_history_source_intervals' AS result_set,
  (SELECT COUNT(*) FROM v_admissions WHERE dischtime < admittime)
    AS source_negative_interval_rows,
  (SELECT COUNT(*) FROM v_admissions WHERE dischtime IS NULL)
    AS source_null_discharge_rows,
  (SELECT COUNT(*) FROM v_history_sources) AS eligible_history_source_admissions,
  (SELECT COUNT(*) FROM v_admissions s
   WHERE s.dischtime < s.admittime AND EXISTS (
     SELECT 1 FROM v_diagnoses d WHERE d.hadm_id = s.hadm_id
   )) AS negative_interval_admissions_with_diagnoses,
  (SELECT COUNT(*) FROM v_actual a
   JOIN v_admissions s ON s.hadm_id = a.hadm_id
   WHERE s.dischtime < s.admittime) AS negative_interval_targets_retained,
  (SELECT COUNT(*) FROM v_invalid_source_targets)
    AS targets_with_excluded_negative_interval_candidates;

-- ============================================================================
-- ASSERT: executable structural, temporal and reconstruction invariants
-- ============================================================================
ASSERT (
  (SELECT null_hadm_rows = 0
          AND duplicate_hadm_rows = 0
          AND null_feature_values = 0
          AND negative_feature_values = 0
          AND missing_columns = 0
          AND unexpected_columns = 0
          AND wrong_type_columns = 0
          AND wrong_position_columns = 0
   FROM v01)
) AS 'V01 failed: output keys, required values, feature domain or schema.';

ASSERT (
  (SELECT absolute_row_count_difference = 0
          AND missing_admission_rows = 0
          AND extra_feature_rows = 0
   FROM v02)
) AS 'V02 failed: feature table must cover exactly the admissions table.';

ASSERT (
  (SELECT COUNT(*) FROM v03) = 19
  AND NOT EXISTS (
    SELECT 1 FROM v03
    WHERE mismatched_feature_rows != 0
       OR missing_feature_rows != 0 OR extra_feature_rows != 0
  )
) AS 'V03 failed: at least one feature differs from the independent reconstruction.';

ASSERT (
  (SELECT nonhistorical_reference_code_rows = 0
          AND current_only_targets_with_mismatches = 0
          AND exact_boundary_targets_with_mismatches = 0
          AND overlap_targets_with_mismatches = 0
          AND invalid_source_targets_with_mismatches = 0
   FROM v04)
) AS 'V04 failed: historical eligibility or targeted temporal comparison.';

ASSERT (
  (SELECT source_null_hadm_rows = 0
          AND source_duplicate_hadm_rows = 0
          AND source_null_subject_rows = 0
          AND source_null_admittime_rows = 0
          AND invalid_eligible_history_source_rows = 0
          AND invalid_reference_source_rows = 0
          AND duplicate_reference_code_rows = 0
          AND duplicate_reference_chronic_category_rows = 0
   FROM v05)
) AS 'V05 failed: admission keys, eligible history sources or reference-key integrity.';

ASSERT (
  (SELECT invalid_zero_history_feature_values = 0
          AND repeated_code_broad_feature_mismatches = 0
          AND repeated_code_chronic_feature_mismatches = 0
   FROM v06)
) AS 'V06 failed: zero-history or repeated-code/category semantics.';
