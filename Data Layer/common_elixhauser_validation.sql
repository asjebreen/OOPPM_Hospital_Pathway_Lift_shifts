-- ============================================================================
-- common_elixhauser_validation.sql
-- Independent validation of prior-history Elixhauser features
-- GoogleSQL / BigQuery
-- ============================================================================
-- VALIDATION CONTRACT
--   Vxx = violations: every reported violation count must be zero.
--   Dxx = descriptive diagnostics: ordinary counts/statistics need not be zero.
--   ASSERT = executable invariants after all result sets have been emitted.
--
-- EXECUTION
--   Run common_elixhauser.sql first. Run this ENTIRE file as one BigQuery
--   multi-statement script in the same location, with admissions, diagnoses_icd
--   and common_elixhauser unchanged throughout creation and validation.
--   Only temporary tables are written. Every result SELECT includes result_set.
--   A missing required table/column or incompatible type can raise a SQL error
--   before the assertions: it is not a passed validation. Never suppress errors.
--
-- FROZEN METHOD
--   One row per admission; subject_id matches admissions. Thirty binary final
--   domains plus their unweighted count and signed weighted score. Historical
--   sources belong to the same patient, differ from the target, have non-null
--   dischtime >= their own admittime, and end strictly before target admittime.
--   Retain all admissions as TARGETS; exclude negative/null intervals as SOURCES
--   only. Apply seq_num != 1 to each source diagnosis BEFORE forming history.
--   NULL priorities are excluded by that SQL predicate. Invalid/unmapped codes
--   cannot set flags. Pool presence, then apply the diabetes/cancer hierarchies,
--   then calculate the summaries. Negative scores are allowed.
--
-- INDEPENDENT RECONSTRUCTION
--   Production remaps source diagnosis rows to each target and evaluates MAX
--   of the embedded domain predicates. This reference instead builds distinct
--   valid source/versioned-code observations AFTER the diagnosis-rank filter,
--   finds each patient's earliest valid completion for each qualifying code,
--   and establishes target eligibility before joining a distinct code-to-domain
--   relation. Domain presence is pooled as a set; hierarchies and both summaries
--   are reconstructed independently of the stored feature values.
--   Invalid source intervals and excluded ranks are removed BEFORE MIN(dischtime):
--   an invalid or first-ranked early observation cannot mask a later eligible
--   secondary-ranked observation of the same versioned code.
--   Earliest completion is equivalent for the complete-history/no-lookback rule.
--   Valid source intervals cannot self-match under a strict pre-admission cutoff.
--   The supplied clinical predicates and weights are intentionally preserved;
--   this script checks their implementation, not external clinical validity.
--
-- CHECKS
--   V01 Output keys, required values, domains and frozen schema.
--   V02 Admission coverage and subject_id agreement.
--   V03 Full-population reconstruction of all 32 features.
--   V04 Temporal and diagnosis-rank exclusion comparisons.
--   V05 Source keys, eligible-source/rank integrity and reference uniqueness.
--   V06 Zero-history/no-secondary-code and repeated-code semantics.
--   V07 Hierarchies, count-equals-sum and signed score-equals-weighted-sum.
--   D01 Feature distributions; no historical mean/range targets.
--   D02 Coverage of temporal, ranking and repetition checks.
--   D03 Up to 50 ordered reconstruction mismatches; no sampling in validation.
--   D04 Excluded raw intervals/diagnosis ranks and retained target coverage.
--
-- INTERPRETATION
--   All features, including NULL values, enter the comparison. Missing rows and
--   NULL cells cannot become expected zeros. Empty targeted cohorts are allowed;
--   D02 reports coverage and V03 still checks every admission and every feature.
--   Equality to a historical reference does not prove row-level source lineage
--   when several paths produce identical flags. No such lineage claim is made.
--   Raw negative-interval counts are reported in D04, not required to be zero.
--   No fixed cohort count, source-anomaly count, score minimum or mean is asserted.
-- ============================================================================

-- ============================================================================
-- Shared inputs, frozen domains/weights and output schema
-- ============================================================================
CREATE OR REPLACE TEMP TABLE v_admissions AS
SELECT hadm_id, subject_id, admittime, dischtime
FROM `mimic-iv-412215.hosp.admissions`;

CREATE OR REPLACE TEMP TABLE v_diagnoses AS
SELECT hadm_id, seq_num, icd_version, icd_code
FROM `mimic-iv-412215.hosp.diagnoses_icd`;

CREATE OR REPLACE TEMP TABLE v_domains AS
SELECT 3 AS ordinal_position, 'congestive_heart_failure' AS feature_name, 'chf' AS raw_domain, 7 AS score_weight
UNION ALL
SELECT 4, 'cardiac_arrhythmias', 'arrhy', 5
UNION ALL
SELECT 5, 'valvular_disease', 'valve', -1
UNION ALL
SELECT 6, 'pulmonary_circulation', 'pulmcirc', 4
UNION ALL
SELECT 7, 'peripheral_vascular', 'perivasc', 2
UNION ALL
SELECT 8, 'hypertension', 'htn', 0
UNION ALL
SELECT 9, 'paralysis', 'para', 7
UNION ALL
SELECT 10, 'other_neurological', 'neuro', 6
UNION ALL
SELECT 11, 'chronic_pulmonary', 'chrnlung', 3
UNION ALL
SELECT 12, 'diabetes_uncomplicated', 'dm', 0
UNION ALL
SELECT 13, 'diabetes_complicated', 'dmcx', 0
UNION ALL
SELECT 14, 'hypothyroidism', 'hypothy', 0
UNION ALL
SELECT 15, 'renal_failure', 'renlfail', 5
UNION ALL
SELECT 16, 'liver_disease', 'liver', 11
UNION ALL
SELECT 17, 'peptic_ulcer', 'ulcer', 0
UNION ALL
SELECT 18, 'aids', 'aids', 0
UNION ALL
SELECT 19, 'lymphoma', 'lymph', 9
UNION ALL
SELECT 20, 'metastatic_cancer', 'mets', 12
UNION ALL
SELECT 21, 'solid_tumor', 'tumor', 4
UNION ALL
SELECT 22, 'rheumatoid_arthritis', 'arth', 0
UNION ALL
SELECT 23, 'coagulopathy', 'coag', 3
UNION ALL
SELECT 24, 'obesity', 'obese', -4
UNION ALL
SELECT 25, 'weight_loss', 'wghtloss', 6
UNION ALL
SELECT 26, 'fluid_electrolyte', 'lytes', 5
UNION ALL
SELECT 27, 'blood_loss_anemia', 'bldloss', -2
UNION ALL
SELECT 28, 'deficiency_anemias', 'anemdef', -2
UNION ALL
SELECT 29, 'alcohol_abuse', 'alcohol', 0
UNION ALL
SELECT 30, 'drug_abuse', 'drug', -7
UNION ALL
SELECT 31, 'psychoses', 'psych', 0
UNION ALL
SELECT 32, 'depression', 'depress', -3;

CREATE OR REPLACE TEMP TABLE v_expected_schema AS
SELECT 1 AS ordinal_position, 'hadm_id' AS column_name, 'INT64' AS data_type
UNION ALL
SELECT 2, 'subject_id', 'INT64'
UNION ALL
SELECT 3, 'congestive_heart_failure', 'INT64'
UNION ALL
SELECT 4, 'cardiac_arrhythmias', 'INT64'
UNION ALL
SELECT 5, 'valvular_disease', 'INT64'
UNION ALL
SELECT 6, 'pulmonary_circulation', 'INT64'
UNION ALL
SELECT 7, 'peripheral_vascular', 'INT64'
UNION ALL
SELECT 8, 'hypertension', 'INT64'
UNION ALL
SELECT 9, 'paralysis', 'INT64'
UNION ALL
SELECT 10, 'other_neurological', 'INT64'
UNION ALL
SELECT 11, 'chronic_pulmonary', 'INT64'
UNION ALL
SELECT 12, 'diabetes_uncomplicated', 'INT64'
UNION ALL
SELECT 13, 'diabetes_complicated', 'INT64'
UNION ALL
SELECT 14, 'hypothyroidism', 'INT64'
UNION ALL
SELECT 15, 'renal_failure', 'INT64'
UNION ALL
SELECT 16, 'liver_disease', 'INT64'
UNION ALL
SELECT 17, 'peptic_ulcer', 'INT64'
UNION ALL
SELECT 18, 'aids', 'INT64'
UNION ALL
SELECT 19, 'lymphoma', 'INT64'
UNION ALL
SELECT 20, 'metastatic_cancer', 'INT64'
UNION ALL
SELECT 21, 'solid_tumor', 'INT64'
UNION ALL
SELECT 22, 'rheumatoid_arthritis', 'INT64'
UNION ALL
SELECT 23, 'coagulopathy', 'INT64'
UNION ALL
SELECT 24, 'obesity', 'INT64'
UNION ALL
SELECT 25, 'weight_loss', 'INT64'
UNION ALL
SELECT 26, 'fluid_electrolyte', 'INT64'
UNION ALL
SELECT 27, 'blood_loss_anemia', 'INT64'
UNION ALL
SELECT 28, 'deficiency_anemias', 'INT64'
UNION ALL
SELECT 29, 'alcohol_abuse', 'INT64'
UNION ALL
SELECT 30, 'drug_abuse', 'INT64'
UNION ALL
SELECT 31, 'psychoses', 'INT64'
UNION ALL
SELECT 32, 'depression', 'INT64'
UNION ALL
SELECT 33, 'elixhauser_count', 'INT64'
UNION ALL
SELECT 34, 'elixhauser_vanwalraven', 'INT64';

CREATE OR REPLACE TEMP TABLE v_actual_schema AS
SELECT column_name, ordinal_position, data_type
FROM `mimic-iv-412215.hosp.INFORMATION_SCHEMA.COLUMNS`
WHERE table_name = 'common_elixhauser';

CREATE OR REPLACE TEMP TABLE v_schema_comparison AS
SELECT e.column_name AS expected_column, a.column_name AS actual_column,
       e.data_type AS expected_type, a.data_type AS actual_type,
       e.ordinal_position AS expected_position, a.ordinal_position AS actual_position
FROM v_expected_schema e
FULL OUTER JOIN v_actual_schema a ON a.column_name = e.column_name;

CREATE OR REPLACE TEMP TABLE v_actual AS
SELECT * FROM `mimic-iv-412215.hosp.common_elixhauser`;

-- INCLUDE NULLS prevents a missing feature value from disappearing from checks.
CREATE OR REPLACE TEMP TABLE v_actual_long AS
SELECT hadm_id, feature_name, actual_value, TRUE AS actual_present
FROM v_actual
UNPIVOT INCLUDE NULLS (
  actual_value FOR feature_name IN (
    congestive_heart_failure, cardiac_arrhythmias, valvular_disease,
    pulmonary_circulation, peripheral_vascular, hypertension,
    paralysis, other_neurological, chronic_pulmonary,
    diabetes_uncomplicated, diabetes_complicated, hypothyroidism,
    renal_failure, liver_disease, peptic_ulcer,
    aids, lymphoma, metastatic_cancer,
    solid_tumor, rheumatoid_arthritis, coagulopathy,
    obesity, weight_loss, fluid_electrolyte,
    blood_loss_anemia, deficiency_anemias, alcohol_abuse,
    drug_abuse, psychoses, depression,
    elixhauser_count, elixhauser_vanwalraven
  )
);

-- ============================================================================
-- Valid historical secondary-ranked code observations
-- ============================================================================
CREATE OR REPLACE TEMP TABLE v_history_sources AS
SELECT hadm_id, subject_id, admittime, dischtime
FROM v_admissions
WHERE dischtime IS NOT NULL AND dischtime >= admittime;

-- Retain ranks here so selection can be checked, then deduplicate code identity.
CREATE OR REPLACE TEMP TABLE v_secondary_diagnoses AS
SELECT DISTINCT hadm_id, seq_num, icd_version, icd_code
FROM v_diagnoses
WHERE seq_num != 1 AND icd_code IS NOT NULL AND icd_version IN (9, 10);

CREATE OR REPLACE TEMP TABLE v_secondary_codes AS
SELECT DISTINCT hadm_id, icd_version, icd_code FROM v_secondary_diagnoses;

CREATE OR REPLACE TEMP TABLE v_code_observations AS
SELECT DISTINCT a.subject_id, a.hadm_id AS source_hadm_id,
       a.admittime AS source_admittime, a.dischtime, d.icd_version, d.icd_code
FROM v_history_sources a
JOIN v_secondary_codes d ON d.hadm_id = a.hadm_id;

CREATE OR REPLACE TEMP TABLE v_first_code_completion AS
SELECT subject_id, icd_version, icd_code, MIN(dischtime) AS first_completed_at
FROM v_code_observations
GROUP BY subject_id, icd_version, icd_code;

CREATE OR REPLACE TEMP TABLE v_target_codes AS
SELECT t.hadm_id, t.admittime AS target_admittime,
       d.icd_version, d.icd_code, d.first_completed_at
FROM v_admissions t
JOIN v_first_code_completion d
  ON d.subject_id = t.subject_id AND d.first_completed_at < t.admittime;

-- Evaluate each versioned code once, independently of target-level aggregation.
CREATE OR REPLACE TEMP TABLE v_code_universe AS
SELECT DISTINCT icd_version, icd_code,
       CASE WHEN icd_version = 9 THEN icd_code END AS icd9_code,
       CASE WHEN icd_version = 10 THEN icd_code END AS icd10_code
FROM v_first_code_completion;

CREATE OR REPLACE TEMP TABLE v_code_flags AS
SELECT icd_version, icd_code,
  CASE
      WHEN icd9_code IN ('39891','40201','40211','40291','40401','40403','40411','40413','40491','40493') THEN 1
      WHEN SUBSTR(icd9_code, 1, 4) IN ('4254','4255','4256','4257','4258','4259') THEN 1
      WHEN SUBSTR(icd9_code, 1, 3) = '428' THEN 1
      WHEN SUBSTR(icd10_code, 1, 4) IN ('I099','I110','I130','I132','I255','I420','I425','I426','I427','I428','I429','P290') THEN 1
      WHEN SUBSTR(icd10_code, 1, 3) IN ('I43','I50') THEN 1
      ELSE 0 END AS chf,

  CASE
      WHEN icd9_code IN ('42613','42610','42612','99601','99604') THEN 1
      WHEN SUBSTR(icd9_code, 1, 4) IN ('4260','4267','4269','4270','4271','4272','4273','4274','4276','4277','4278','4279','7850','V450','V533') THEN 1
      WHEN SUBSTR(icd10_code, 1, 4) IN ('I441','I442','I443','I456','I459','R000','R001','R008','T821','Z450','Z950') THEN 1
      WHEN SUBSTR(icd10_code, 1, 3) IN ('I47','I48','I49') THEN 1
      ELSE 0 END AS arrhy,

  CASE
      WHEN SUBSTR(icd9_code, 1, 4) IN ('0932','7463','7464','7465','7466','V422','V433') THEN 1
      WHEN SUBSTR(icd9_code, 1, 3) IN ('394','395','396','397','424') THEN 1
      WHEN SUBSTR(icd10_code, 1, 4) IN ('A520','I091','I098','Q230','Q231','Q232','Q233','Z952','Z953','Z954') THEN 1
      WHEN SUBSTR(icd10_code, 1, 3) IN ('I05','I06','I07','I08','I34','I35','I36','I37','I38','I39') THEN 1
      ELSE 0 END AS valve,

  CASE
      WHEN SUBSTR(icd9_code, 1, 4) IN ('4150','4151','4170','4178','4179') THEN 1
      WHEN SUBSTR(icd9_code, 1, 3) = '416' THEN 1
      WHEN SUBSTR(icd10_code, 1, 4) IN ('I280','I288','I289') THEN 1
      WHEN SUBSTR(icd10_code, 1, 3) IN ('I26','I27') THEN 1
      ELSE 0 END AS pulmcirc,

  CASE
      WHEN SUBSTR(icd9_code, 1, 4) IN ('0930','4373','4431','4432','4433','4434','4435','4436','4437','4438','4439','4471','5571','5579','V434') THEN 1
      WHEN SUBSTR(icd9_code, 1, 3) IN ('440','441') THEN 1
      WHEN SUBSTR(icd10_code, 1, 4) IN ('I731','I738','I739','I771','I790','I792','K551','K558','K559','Z958','Z959') THEN 1
      WHEN SUBSTR(icd10_code, 1, 3) IN ('I70','I71') THEN 1
      ELSE 0 END AS perivasc,

  CASE
      WHEN SUBSTR(icd9_code, 1, 3) IN ('401','402','403','404','405') THEN 1
      WHEN SUBSTR(icd10_code, 1, 3) IN ('I10','I11','I12','I13','I15') THEN 1
      ELSE 0 END AS htn,

  CASE
      WHEN SUBSTR(icd9_code, 1, 4) IN ('3341','3440','3441','3442','3443','3444','3445','3446','3449') THEN 1
      WHEN SUBSTR(icd9_code, 1, 3) IN ('342','343') THEN 1
      WHEN SUBSTR(icd10_code, 1, 4) IN ('G041','G114','G801','G802','G830','G831','G832','G833','G834','G839') THEN 1
      WHEN SUBSTR(icd10_code, 1, 3) IN ('G81','G82') THEN 1
      ELSE 0 END AS para,

  CASE
      WHEN icd9_code = '33392' THEN 1
      WHEN SUBSTR(icd9_code, 1, 4) IN ('3319','3320','3321','3334','3335','3362','3481','3483','7803','7843') THEN 1
      WHEN SUBSTR(icd9_code, 1, 3) IN ('334','335','340','341','345') THEN 1
      WHEN SUBSTR(icd10_code, 1, 4) IN ('G254','G255','G312','G318','G319','G931','G934','R470') THEN 1
      WHEN SUBSTR(icd10_code, 1, 3) IN ('G10','G11','G12','G13','G20','G21','G22','G32','G35','G36','G37','G40','G41') THEN 1
      WHEN SUBSTR(icd10_code, 1, 3) = 'R56' THEN 1
      ELSE 0 END AS neuro,

  CASE
      WHEN SUBSTR(icd9_code, 1, 4) IN ('4168','4169','5064','5081','5088') THEN 1
      WHEN SUBSTR(icd9_code, 1, 3) IN ('490','491','492','493','494','495','496','497','498','499','500','501','502','503','504','505') THEN 1
      WHEN SUBSTR(icd10_code, 1, 4) IN ('I278','I279','J684','J701','J703') THEN 1
      WHEN SUBSTR(icd10_code, 1, 3) IN ('J40','J41','J42','J43','J44','J45','J46','J47','J60','J61','J62','J63','J64','J65','J66','J67') THEN 1
      ELSE 0 END AS chrnlung,

  CASE
      WHEN SUBSTR(icd9_code, 1, 4) IN ('2500','2501','2502','2503') THEN 1
      WHEN SUBSTR(icd10_code, 1, 4) IN ('E100','E101','E109','E110','E111','E119','E120','E121','E129','E130','E131','E139','E140','E141','E149') THEN 1
      ELSE 0 END AS dm,

  CASE
      WHEN SUBSTR(icd9_code, 1, 4) IN ('2504','2505','2506','2507','2508','2509') THEN 1
      WHEN SUBSTR(icd10_code, 1, 4) IN ('E102','E103','E104','E105','E106','E107','E108','E112','E113','E114','E115','E116','E117','E118',
                                          'E122','E123','E124','E125','E126','E127','E128','E132','E133','E134','E135','E136','E137','E138',
                                          'E142','E143','E144','E145','E146','E147','E148') THEN 1
      ELSE 0 END AS dmcx,

  CASE
      WHEN SUBSTR(icd9_code, 1, 4) IN ('2409','2461','2468') THEN 1
      WHEN SUBSTR(icd9_code, 1, 3) IN ('243','244') THEN 1
      WHEN SUBSTR(icd10_code, 1, 4) = 'E890' THEN 1
      WHEN SUBSTR(icd10_code, 1, 3) IN ('E00','E01','E02','E03') THEN 1
      ELSE 0 END AS hypothy,

  CASE
      WHEN icd9_code IN ('40301','40311','40391','40402','40403','40412','40413','40492','40493') THEN 1
      WHEN SUBSTR(icd9_code, 1, 4) IN ('5880','V420','V451') THEN 1
      WHEN SUBSTR(icd9_code, 1, 3) IN ('585','586','V56') THEN 1
      WHEN SUBSTR(icd10_code, 1, 4) IN ('I120','I131','N250','Z490','Z491','Z492','Z940','Z992') THEN 1
      WHEN SUBSTR(icd10_code, 1, 3) IN ('N18','N19') THEN 1
      ELSE 0 END AS renlfail,

  CASE
      WHEN icd9_code IN ('07022','07023','07032','07033','07044','07054') THEN 1
      WHEN SUBSTR(icd9_code, 1, 4) IN ('0706','0709','4560','4561','4562','5722','5723','5724','5725','5726','5727','5728','5733','5734','5738','5739','V427') THEN 1
      WHEN SUBSTR(icd9_code, 1, 3) IN ('570','571') THEN 1
      WHEN SUBSTR(icd10_code, 1, 4) IN ('I864','I982','K711','K713','K714','K715','K717','K760','K762','K763','K764','K765','K766','K767','K768','K769','Z944') THEN 1
      WHEN SUBSTR(icd10_code, 1, 3) IN ('B18','I85','K70','K72','K73','K74') THEN 1
      ELSE 0 END AS liver,

  CASE
      WHEN SUBSTR(icd9_code, 1, 4) IN ('5317','5319','5327','5329','5337','5339','5347','5349') THEN 1
      WHEN SUBSTR(icd10_code, 1, 4) IN ('K257','K259','K267','K269','K277','K279','K287','K289') THEN 1
      ELSE 0 END AS ulcer,

  CASE
      WHEN SUBSTR(icd9_code, 1, 3) IN ('042','043','044') THEN 1
      WHEN SUBSTR(icd10_code, 1, 3) IN ('B20','B21','B22','B24') THEN 1
      ELSE 0 END AS aids,

  CASE
      WHEN SUBSTR(icd9_code, 1, 4) IN ('2030','2386') THEN 1
      WHEN SUBSTR(icd9_code, 1, 3) IN ('200','201','202') THEN 1
      WHEN SUBSTR(icd10_code, 1, 4) IN ('C900','C902') THEN 1
      WHEN SUBSTR(icd10_code, 1, 3) IN ('C81','C82','C83','C84','C85','C88','C96') THEN 1
      ELSE 0 END AS lymph,

  CASE
      WHEN SUBSTR(icd9_code, 1, 3) IN ('196','197','198','199') THEN 1
      WHEN SUBSTR(icd10_code, 1, 3) IN ('C77','C78','C79','C80') THEN 1
      ELSE 0 END AS mets,

  CASE
      WHEN SUBSTR(icd9_code, 1, 3) IN ('140','141','142','143','144','145','146','147','148','149','150','151','152','153','154','155',
                                          '156','157','158','159','160','161','162','163','164','165','166','167','168','169','170','171',
                                          '172','174','175','176','177','178','179','180','181','182','183','184','185','186','187','188',
                                          '189','190','191','192','193','194','195') THEN 1
      WHEN SUBSTR(icd10_code, 1, 3) IN ('C00','C01','C02','C03','C04','C05','C06','C07','C08','C09','C10','C11','C12','C13','C14','C15',
                                          'C16','C17','C18','C19','C20','C21','C22','C23','C24','C25','C26','C30','C31','C32','C33','C34',
                                          'C37','C38','C39','C40','C41','C43','C45','C46','C47','C48','C49','C50','C51','C52','C53','C54',
                                          'C55','C56','C57','C58','C60','C61','C62','C63','C64','C65','C66','C67','C68','C69','C70','C71',
                                          'C72','C73','C74','C75','C76','C97') THEN 1
      ELSE 0 END AS tumor,

  CASE
      WHEN icd9_code IN ('72889','72930') THEN 1
      WHEN SUBSTR(icd9_code, 1, 4) IN ('7010','7100','7101','7102','7103','7104','7108','7109','7112','7193','7285') THEN 1
      WHEN SUBSTR(icd9_code, 1, 3) IN ('446','714','720','725') THEN 1
      WHEN SUBSTR(icd10_code, 1, 4) IN ('L940','L941','L943','M120','M123','M310','M311','M312','M313','M461','M468','M469') THEN 1
      WHEN SUBSTR(icd10_code, 1, 3) IN ('M05','M06','M08','M30','M32','M33','M34','M35','M45') THEN 1
      ELSE 0 END AS arth,

  CASE
      WHEN SUBSTR(icd9_code, 1, 4) IN ('2871','2873','2874','2875') THEN 1
      WHEN SUBSTR(icd9_code, 1, 3) = '286' THEN 1
      WHEN SUBSTR(icd10_code, 1, 4) IN ('D691','D693','D694','D695','D696') THEN 1
      WHEN SUBSTR(icd10_code, 1, 3) IN ('D65','D66','D67','D68') THEN 1
      ELSE 0 END AS coag,

  CASE
      WHEN SUBSTR(icd9_code, 1, 4) = '2780' THEN 1
      WHEN SUBSTR(icd10_code, 1, 3) = 'E66' THEN 1
      ELSE 0 END AS obese,

  CASE
      WHEN SUBSTR(icd9_code, 1, 4) IN ('7832','7994') THEN 1
      WHEN SUBSTR(icd9_code, 1, 3) IN ('260','261','262','263') THEN 1
      WHEN SUBSTR(icd10_code, 1, 4) = 'R634' THEN 1
      WHEN SUBSTR(icd10_code, 1, 3) = 'R64' THEN 1
      WHEN SUBSTR(icd10_code, 1, 3) IN ('E40','E41','E42','E43','E44','E45','E46') THEN 1
      ELSE 0 END AS wghtloss,

  CASE
      WHEN SUBSTR(icd9_code, 1, 4) = '2536' THEN 1
      WHEN SUBSTR(icd9_code, 1, 3) = '276' THEN 1
      WHEN SUBSTR(icd10_code, 1, 4) = 'E222' THEN 1
      WHEN SUBSTR(icd10_code, 1, 3) IN ('E86','E87') THEN 1
      ELSE 0 END AS lytes,

  CASE
      WHEN SUBSTR(icd9_code, 1, 4) = '2800' THEN 1
      WHEN SUBSTR(icd10_code, 1, 4) = 'D500' THEN 1
      ELSE 0 END AS bldloss,

  CASE
      WHEN SUBSTR(icd9_code, 1, 4) IN ('2801','2802','2803','2804','2805','2806','2807','2808','2809') THEN 1
      WHEN SUBSTR(icd9_code, 1, 3) = '281' THEN 1
      WHEN SUBSTR(icd10_code, 1, 4) IN ('D508','D509') THEN 1
      WHEN SUBSTR(icd10_code, 1, 3) IN ('D51','D52','D53') THEN 1
      ELSE 0 END AS anemdef,

  CASE
      WHEN SUBSTR(icd9_code, 1, 4) IN ('2652','2911','2912','2913','2915','2916','2917','2918','2919','3030','3039','3050','3575','4255','5353','5710','5711','5712','5713','V113') THEN 1
      WHEN SUBSTR(icd9_code, 1, 3) = '980' THEN 1
      WHEN SUBSTR(icd10_code, 1, 4) IN ('G621','I426','K292','K700','K703','K709','Z502','Z714','Z721') THEN 1
      WHEN SUBSTR(icd10_code, 1, 3) IN ('F10','E52','T51') THEN 1
      ELSE 0 END AS alcohol,

  CASE
      WHEN icd9_code = 'V6542' THEN 1
      WHEN SUBSTR(icd9_code, 1, 4) IN ('3052','3053','3054','3055','3056','3057','3058','3059') THEN 1
      WHEN SUBSTR(icd9_code, 1, 3) IN ('292','304') THEN 1
      WHEN SUBSTR(icd10_code, 1, 4) IN ('Z715','Z722') THEN 1
      WHEN SUBSTR(icd10_code, 1, 3) IN ('F11','F12','F13','F14','F15','F16','F18','F19') THEN 1
      ELSE 0 END AS drug,

  CASE
      WHEN icd9_code IN ('29604','29614','29644','29654') THEN 1
      WHEN SUBSTR(icd9_code, 1, 4) = '2938' THEN 1
      WHEN SUBSTR(icd9_code, 1, 3) IN ('295','297','298') THEN 1
      WHEN SUBSTR(icd10_code, 1, 4) IN ('F302','F312','F315') THEN 1
      WHEN SUBSTR(icd10_code, 1, 3) IN ('F20','F22','F23','F24','F25','F28','F29') THEN 1
      ELSE 0 END AS psych,

  CASE
      WHEN SUBSTR(icd9_code, 1, 4) IN ('2962','2963','2965','3004') THEN 1
      WHEN SUBSTR(icd9_code, 1, 3) IN ('309','311') THEN 1
      WHEN SUBSTR(icd10_code, 1, 4) IN ('F204','F313','F314','F315','F341','F412','F432') THEN 1
      WHEN SUBSTR(icd10_code, 1, 3) IN ('F32','F33') THEN 1
      ELSE 0 END AS depress
FROM v_code_universe;

CREATE OR REPLACE TEMP TABLE v_code_domain_presence AS
SELECT icd_version, icd_code, raw_domain
FROM v_code_flags
UNPIVOT INCLUDE NULLS (
  raw_value FOR raw_domain IN (
    chf, arrhy, valve,
    pulmcirc, perivasc, htn,
    para, neuro, chrnlung,
    dm, dmcx, hypothy,
    renlfail, liver, ulcer,
    aids, lymph, mets,
    tumor, arth, coag,
    obese, wghtloss, lytes,
    bldloss, anemdef, alcohol,
    drug, psych, depress
  )
)
WHERE raw_value = 1;

CREATE OR REPLACE TEMP TABLE v_history_domain_presence AS
SELECT DISTINCT t.hadm_id, d.raw_domain
FROM v_target_codes t
JOIN v_code_domain_presence d
  ON d.icd_version = t.icd_version AND d.icd_code = t.icd_code;

-- Severity overrides apply across the complete eligible history, not per source.
CREATE OR REPLACE TEMP TABLE v_history_hierarchies AS
SELECT hadm_id,
       MAX(CASE WHEN raw_domain = 'dmcx' THEN 1 ELSE 0 END) AS has_complicated_diabetes,
       MAX(CASE WHEN raw_domain = 'mets' THEN 1 ELSE 0 END) AS has_metastatic_cancer
FROM v_history_domain_presence
GROUP BY hadm_id;

CREATE OR REPLACE TEMP TABLE v_expected_domains AS
SELECT a.hadm_id, d.feature_name,
       CASE
         WHEN p.raw_domain IS NULL THEN 0
         WHEN d.raw_domain = 'dm' AND COALESCE(h.has_complicated_diabetes, 0) = 1 THEN 0
         WHEN d.raw_domain = 'tumor' AND COALESCE(h.has_metastatic_cancer, 0) = 1 THEN 0
         ELSE 1
       END AS expected_value
FROM v_admissions a
CROSS JOIN v_domains d
LEFT JOIN v_history_domain_presence p
  ON p.hadm_id = a.hadm_id AND p.raw_domain = d.raw_domain
LEFT JOIN v_history_hierarchies h ON h.hadm_id = a.hadm_id;

CREATE OR REPLACE TEMP TABLE v_expected_long AS
SELECT hadm_id, feature_name, expected_value, TRUE AS expected_present
FROM v_expected_domains
UNION ALL
SELECT hadm_id, 'elixhauser_count', SUM(expected_value), TRUE
FROM v_expected_domains GROUP BY hadm_id
UNION ALL
SELECT e.hadm_id, 'elixhauser_vanwalraven', SUM(e.expected_value * d.score_weight), TRUE
FROM v_expected_domains e
JOIN v_domains d ON d.feature_name = e.feature_name
GROUP BY e.hadm_id;

CREATE OR REPLACE TEMP TABLE v_comparison AS
SELECT COALESCE(e.hadm_id, a.hadm_id) AS hadm_id,
       COALESCE(e.feature_name, a.feature_name) AS feature_name,
       e.expected_value, a.actual_value, e.expected_present, a.actual_present,
       (e.expected_present IS NULL OR a.actual_present IS NULL
        OR e.expected_value IS DISTINCT FROM a.actual_value) AS is_mismatch
FROM v_expected_long e
FULL OUTER JOIN v_actual_long a
  ON a.hadm_id = e.hadm_id AND a.feature_name = e.feature_name;

-- ============================================================================
-- Target sets for history, temporal, diagnosis-rank and repetition checks
-- ============================================================================
CREATE OR REPLACE TEMP TABLE v_zero_history_targets AS
SELECT t.hadm_id FROM v_admissions t
WHERE NOT EXISTS (
  SELECT 1 FROM v_history_sources s
  WHERE s.subject_id = t.subject_id AND s.hadm_id != t.hadm_id
    AND s.dischtime < t.admittime
);

CREATE OR REPLACE TEMP TABLE v_no_secondary_code_targets AS
SELECT t.hadm_id FROM v_admissions t
WHERE NOT EXISTS (SELECT 1 FROM v_target_codes c WHERE c.hadm_id = t.hadm_id);

CREATE OR REPLACE TEMP TABLE v_current_only_targets AS
SELECT DISTINCT t.hadm_id
FROM v_admissions t
JOIN v_diagnoses d ON d.hadm_id = t.hadm_id
LEFT JOIN v_target_codes h
  ON h.hadm_id = t.hadm_id AND h.icd_version = d.icd_version AND h.icd_code = d.icd_code
WHERE d.icd_code IS NOT NULL AND d.icd_version IN (9, 10) AND h.hadm_id IS NULL;

-- Eligibility here deliberately starts with FIRST-ranked source observations.
-- Select targets where that code has no eligible secondary-ranked evidence.
CREATE OR REPLACE TEMP TABLE v_first_ranked_completion AS
SELECT a.subject_id, d.icd_version, d.icd_code, MIN(a.dischtime) AS first_completed_at
FROM v_history_sources a
JOIN v_diagnoses d ON d.hadm_id = a.hadm_id
WHERE d.seq_num = 1 AND d.icd_code IS NOT NULL AND d.icd_version IN (9, 10)
GROUP BY a.subject_id, d.icd_version, d.icd_code;

CREATE OR REPLACE TEMP TABLE v_first_ranked_only_targets AS
SELECT DISTINCT t.hadm_id
FROM v_admissions t
JOIN v_first_ranked_completion d
  ON d.subject_id = t.subject_id AND d.first_completed_at < t.admittime
LEFT JOIN v_target_codes h
  ON h.hadm_id = t.hadm_id AND h.icd_version = d.icd_version AND h.icd_code = d.icd_code
WHERE h.hadm_id IS NULL;

CREATE OR REPLACE TEMP TABLE v_boundary_targets AS
SELECT DISTINCT t.hadm_id
FROM v_admissions t JOIN v_history_sources s
  ON s.subject_id = t.subject_id AND s.hadm_id != t.hadm_id
 AND s.dischtime = t.admittime;

CREATE OR REPLACE TEMP TABLE v_overlap_targets AS
SELECT DISTINCT t.hadm_id
FROM v_admissions t JOIN v_admissions s
  ON s.subject_id = t.subject_id AND s.hadm_id != t.hadm_id
 AND s.admittime < t.admittime
 AND (s.dischtime > t.admittime OR s.dischtime IS NULL);

-- Include potential self-matches from malformed intervals, as well as later
-- targets to which the old unchecked discharge comparison would admit the row.
CREATE OR REPLACE TEMP TABLE v_excluded_interval_targets AS
SELECT DISTINCT t.hadm_id
FROM v_admissions t JOIN v_admissions s
  ON s.subject_id = t.subject_id AND s.dischtime < s.admittime
 AND s.dischtime < t.admittime;

-- One observation per source/versioned code: duplicates within a source do not
-- become a second source admission. Rank eligibility was enforced upstream.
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
FROM v_admissions t JOIN v_second_code_completion s
  ON s.subject_id = t.subject_id AND s.second_completed_at < t.admittime;

-- ============================================================================
-- V01: output keys, required values, feature domain and schema
-- Expected: every count = 0. Signed scores are not constrained to be nonnegative.
-- ============================================================================
CREATE OR REPLACE TEMP TABLE v01 AS
SELECT
  (SELECT COUNT(*) FROM v_actual WHERE hadm_id IS NULL) AS null_hadm_rows,
  (SELECT COUNT(*) FROM v_actual WHERE subject_id IS NULL) AS null_subject_rows,
  (SELECT COALESCE(SUM(n - 1), 0) FROM (
     SELECT hadm_id, COUNT(*) AS n FROM v_actual WHERE hadm_id IS NOT NULL
     GROUP BY hadm_id HAVING COUNT(*) > 1
   )) AS duplicate_hadm_rows,
  (SELECT COUNT(*) FROM v_actual_long WHERE actual_value IS NULL) AS null_feature_values,
  (SELECT COUNT(*) FROM v_actual_long a JOIN v_domains d ON d.feature_name = a.feature_name
   WHERE a.actual_value IS NOT NULL AND a.actual_value NOT IN (0, 1)) AS nonbinary_domain_values,
  (SELECT COUNT(*) FROM v_actual WHERE elixhauser_count < 0 OR elixhauser_count > 30)
    AS out_of_range_count_rows,
  (SELECT COUNT(*) FROM v_schema_comparison WHERE actual_column IS NULL) AS missing_columns,
  (SELECT COUNT(*) FROM v_schema_comparison WHERE expected_column IS NULL) AS unexpected_columns,
  (SELECT COUNT(*) FROM v_schema_comparison
   WHERE expected_column IS NOT NULL AND actual_column IS NOT NULL
     AND expected_type IS DISTINCT FROM actual_type) AS wrong_type_columns,
  (SELECT COUNT(*) FROM v_schema_comparison
   WHERE expected_column IS NOT NULL AND actual_column IS NOT NULL
     AND expected_position IS DISTINCT FROM actual_position) AS wrong_position_columns;

SELECT 'V01_table_integrity_and_schema' AS result_set, v01.* FROM v01;

-- ============================================================================
-- V02: coverage and patient-identity agreement. Expected: every count = 0.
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
   )) AS extra_feature_rows,
  (SELECT COUNT(*) FROM v_actual a JOIN v_admissions s ON s.hadm_id = a.hadm_id
   WHERE a.subject_id IS DISTINCT FROM s.subject_id) AS subject_id_mismatch_rows;

SELECT 'V02_admission_coverage_and_identity' AS result_set, v02.* FROM v02;

-- ============================================================================
-- V03: all 32 features for every target. Expected: 32 rows; all counts = 0.
-- Duplicate output keys remain a V01 violation even when feature values agree.
-- ============================================================================
CREATE OR REPLACE TEMP TABLE v03 AS
SELECT feature_name, COUNTIF(is_mismatch) AS mismatched_feature_rows,
       COUNTIF(actual_present IS NULL) AS missing_feature_rows,
       COUNTIF(expected_present IS NULL) AS extra_feature_rows
FROM v_comparison GROUP BY feature_name;

SELECT 'V03_independent_reconstruction' AS result_set, v03.* FROM v03 ORDER BY feature_name;

-- ============================================================================
-- V04: temporal and excluded-diagnosis-rank targets. Expected: all counts = 0.
-- Category overlap can conceal an individual code's contribution; comparisons
-- test the full expected output, not a claim that a specific code was used.
-- ============================================================================
CREATE OR REPLACE TEMP TABLE v04 AS
SELECT
  (SELECT COUNT(*) FROM v_target_codes WHERE first_completed_at IS NULL
     OR target_admittime IS NULL OR first_completed_at >= target_admittime)
    AS nonhistorical_reference_code_rows,
  (SELECT COUNT(DISTINCT c.hadm_id) FROM v_comparison c
   JOIN v_current_only_targets t ON t.hadm_id = c.hadm_id WHERE c.is_mismatch)
    AS current_only_targets_with_mismatches,
  (SELECT COUNT(DISTINCT c.hadm_id) FROM v_comparison c
   JOIN v_first_ranked_only_targets t ON t.hadm_id = c.hadm_id WHERE c.is_mismatch)
    AS first_ranked_only_targets_with_mismatches,
  (SELECT COUNT(DISTINCT c.hadm_id) FROM v_comparison c
   JOIN v_boundary_targets t ON t.hadm_id = c.hadm_id WHERE c.is_mismatch)
    AS exact_boundary_targets_with_mismatches,
  (SELECT COUNT(DISTINCT c.hadm_id) FROM v_comparison c
   JOIN v_overlap_targets t ON t.hadm_id = c.hadm_id WHERE c.is_mismatch)
    AS overlap_targets_with_mismatches,
  (SELECT COUNT(DISTINCT c.hadm_id) FROM v_comparison c
   JOIN v_excluded_interval_targets t ON t.hadm_id = c.hadm_id WHERE c.is_mismatch)
    AS excluded_interval_targets_with_mismatches;

SELECT 'V04_temporal_and_rank_validity' AS result_set, v04.* FROM v04;

-- ============================================================================
-- V05: required keys and eligible reference integrity. Expected: all counts = 0.
-- Raw negative/null-discharge counts belong in D04, not this failure condition.
-- ============================================================================
CREATE OR REPLACE TEMP TABLE v05 AS
SELECT
  (SELECT COUNT(*) FROM v_admissions WHERE hadm_id IS NULL) AS source_null_hadm_rows,
  (SELECT COALESCE(SUM(n - 1), 0) FROM (
     SELECT hadm_id, COUNT(*) AS n FROM v_admissions WHERE hadm_id IS NOT NULL
     GROUP BY hadm_id HAVING COUNT(*) > 1
   )) AS source_duplicate_hadm_rows,
  (SELECT COUNT(*) FROM v_admissions WHERE subject_id IS NULL) AS source_null_subject_rows,
  (SELECT COUNT(*) FROM v_admissions WHERE admittime IS NULL) AS source_null_admittime_rows,
  (SELECT COUNT(*) FROM v_history_sources WHERE dischtime IS NULL
     OR admittime IS NULL OR dischtime < admittime) AS invalid_eligible_history_source_rows,
  (SELECT COUNT(*) FROM v_code_observations WHERE source_hadm_id IS NULL
     OR subject_id IS NULL OR source_admittime IS NULL OR dischtime IS NULL
     OR dischtime < source_admittime) AS invalid_reference_source_rows,
  (SELECT COUNT(*) FROM v_secondary_diagnoses WHERE seq_num IS NULL OR seq_num = 1
     OR icd_code IS NULL OR icd_version IS NULL OR icd_version NOT IN (9, 10))
    AS invalid_secondary_diagnosis_rows,
  (SELECT COUNT(*) FROM v_code_observations o WHERE NOT EXISTS (
     SELECT 1 FROM v_secondary_codes d WHERE d.hadm_id = o.source_hadm_id
       AND d.icd_version = o.icd_version AND d.icd_code = o.icd_code
   )) AS reference_codes_without_secondary_source,
  (SELECT COALESCE(SUM(n - 1), 0) FROM (
     SELECT hadm_id, icd_version, icd_code, COUNT(*) AS n FROM v_target_codes
     GROUP BY hadm_id, icd_version, icd_code HAVING COUNT(*) > 1
   )) AS duplicate_reference_code_rows,
  (SELECT COALESCE(SUM(n - 1), 0) FROM (
     SELECT hadm_id, feature_name, COUNT(*) AS n FROM v_expected_long
     GROUP BY hadm_id, feature_name HAVING COUNT(*) > 1
   )) AS duplicate_reference_feature_rows;

SELECT 'V05_source_and_reference_integrity' AS result_set, v05.* FROM v05;

-- ============================================================================
-- V06: zero history, no eligible secondary codes and repetition.
-- Expected: all counts = 0. Check every feature, not a possibly cancelling sum.
-- ============================================================================
CREATE OR REPLACE TEMP TABLE v06 AS
SELECT
  (SELECT COUNT(*) FROM v_comparison c JOIN v_zero_history_targets t ON t.hadm_id = c.hadm_id
   WHERE c.actual_present IS NULL OR c.actual_value IS DISTINCT FROM 0)
    AS invalid_zero_history_feature_values,
  (SELECT COUNT(*) FROM v_comparison c JOIN v_no_secondary_code_targets t ON t.hadm_id = c.hadm_id
   WHERE c.actual_present IS NULL OR c.actual_value IS DISTINCT FROM 0)
    AS invalid_no_secondary_code_feature_values,
  (SELECT COUNT(*) FROM v_comparison c JOIN v_repeated_code_targets t ON t.hadm_id = c.hadm_id
   WHERE c.is_mismatch) AS repeated_code_feature_mismatches;

SELECT 'V06_history_semantics' AS result_set, v06.* FROM v06;

-- ============================================================================
-- V07: internal arithmetic and hierarchies, independently of historical matching.
-- Expected: every count = 0. Recompute from final flags, not raw source scores.
-- ============================================================================
CREATE OR REPLACE TEMP TABLE v_actual_arithmetic AS
SELECT hadm_id, elixhauser_count, elixhauser_vanwalraven,
       (congestive_heart_failure
        + cardiac_arrhythmias
        + valvular_disease
        + pulmonary_circulation
        + peripheral_vascular
        + hypertension
        + paralysis
        + other_neurological
        + chronic_pulmonary
        + diabetes_uncomplicated
        + diabetes_complicated
        + hypothyroidism
        + renal_failure
        + liver_disease
        + peptic_ulcer
        + aids
        + lymphoma
        + metastatic_cancer
        + solid_tumor
        + rheumatoid_arthritis
        + coagulopathy
        + obesity
        + weight_loss
        + fluid_electrolyte
        + blood_loss_anemia
        + deficiency_anemias
        + alcohol_abuse
        + drug_abuse
        + psychoses
        + depression) AS recomputed_count,
       ((7) * congestive_heart_failure
        + (5) * cardiac_arrhythmias
        + (-1) * valvular_disease
        + (4) * pulmonary_circulation
        + (2) * peripheral_vascular
        + (0) * hypertension
        + (7) * paralysis
        + (6) * other_neurological
        + (3) * chronic_pulmonary
        + (0) * diabetes_uncomplicated
        + (0) * diabetes_complicated
        + (0) * hypothyroidism
        + (5) * renal_failure
        + (11) * liver_disease
        + (0) * peptic_ulcer
        + (0) * aids
        + (9) * lymphoma
        + (12) * metastatic_cancer
        + (4) * solid_tumor
        + (0) * rheumatoid_arthritis
        + (3) * coagulopathy
        + (-4) * obesity
        + (6) * weight_loss
        + (5) * fluid_electrolyte
        + (-2) * blood_loss_anemia
        + (-2) * deficiency_anemias
        + (0) * alcohol_abuse
        + (-7) * drug_abuse
        + (0) * psychoses
        + (-3) * depression) AS recomputed_score
FROM v_actual;

CREATE OR REPLACE TEMP TABLE v07 AS
SELECT
  (SELECT COUNT(*) FROM v_actual WHERE diabetes_uncomplicated = 1 AND diabetes_complicated = 1)
    AS diabetes_hierarchy_violation_rows,
  (SELECT COUNT(*) FROM v_actual WHERE solid_tumor = 1 AND metastatic_cancer = 1)
    AS cancer_hierarchy_violation_rows,
  (SELECT COUNT(*) FROM v_actual_arithmetic WHERE elixhauser_count IS DISTINCT FROM recomputed_count)
    AS count_mismatch_rows,
  (SELECT COUNT(*) FROM v_actual_arithmetic WHERE elixhauser_vanwalraven IS DISTINCT FROM recomputed_score)
    AS weighted_score_mismatch_rows;

SELECT 'V07_hierarchy_and_arithmetic' AS result_set, v07.* FROM v07;

-- ============================================================================
-- D01: distributions. Negative/zero scores and changes from past builds are valid.
-- No assertion that historical burden or score must be lower than current burden.
-- ============================================================================
SELECT 'D01_feature_distribution' AS result_set, feature_name, COUNT(*) AS feature_rows,
       COUNTIF(actual_value IS NULL) AS null_values,
       COUNTIF(actual_value < 0) AS negative_values,
       COUNTIF(actual_value = 0) AS zero_values,
       COUNTIF(actual_value > 0) AS positive_values,
       MIN(actual_value) AS minimum_value, AVG(actual_value) AS mean_value,
       MAX(actual_value) AS maximum_value
FROM v_actual_long GROUP BY feature_name ORDER BY feature_name;

-- ============================================================================
-- D02: descriptive coverage; an empty targeted cohort is not an automatic failure.
-- ============================================================================
SELECT 'D02_history_and_check_coverage' AS result_set,
  (SELECT COUNT(*) FROM v_admissions) AS source_admissions,
  (SELECT COUNT(*) FROM v_actual) AS feature_rows,
  (SELECT COUNT(*) FROM v_zero_history_targets) AS targets_without_eligible_history,
  (SELECT COUNT(*) FROM v_no_secondary_code_targets) AS targets_without_eligible_secondary_codes,
  (SELECT COUNT(DISTINCT hadm_id) FROM v_target_codes) AS targets_with_eligible_secondary_codes,
  (SELECT COUNT(*) FROM v_current_only_targets) AS targets_with_current_only_codes,
  (SELECT COUNT(*) FROM v_first_ranked_only_targets) AS targets_with_excluded_first_ranked_codes,
  (SELECT COUNT(*) FROM v_boundary_targets) AS targets_with_equal_time_discharge,
  (SELECT COUNT(*) FROM v_overlap_targets) AS targets_with_overlapping_prior_start,
  (SELECT COUNT(*) FROM v_excluded_interval_targets) AS targets_with_excluded_interval_candidates,
  (SELECT COUNT(*) FROM v_repeated_code_targets) AS targets_with_repeated_prior_secondary_codes,
  (SELECT COUNT(*) FROM v_history_hierarchies WHERE has_complicated_diabetes = 1)
    AS targets_with_diabetes_hierarchy_trigger,
  (SELECT COUNT(*) FROM v_history_hierarchies WHERE has_metastatic_cancer = 1)
    AS targets_with_cancer_hierarchy_trigger;

-- ============================================================================
-- D03: mismatch examples only; V03 and ASSERT check every admission and feature.
-- ============================================================================
SELECT 'D03_reconstruction_mismatch_examples' AS result_set,
       hadm_id, feature_name, expected_value, actual_value, expected_present, actual_present
FROM v_comparison WHERE is_mismatch
ORDER BY hadm_id, feature_name, expected_value, actual_value LIMIT 50;

-- ============================================================================
-- D04: excluded raw sources and retained targets. Counts may legitimately be >0.
-- No raw admission rows are deleted or repaired. Diagnosis counts are descriptive
-- source rows, not unique code counts or estimates of missing clinical evidence.
-- ============================================================================
SELECT 'D04_excluded_sources_and_retained_targets' AS result_set,
  (SELECT COUNT(*) FROM v_admissions WHERE dischtime < admittime) AS source_negative_interval_rows,
  (SELECT COUNT(*) FROM v_admissions WHERE dischtime IS NULL) AS source_null_discharge_rows,
  (SELECT COUNT(*) FROM v_history_sources WHERE dischtime = admittime) AS eligible_zero_length_source_rows,
  (SELECT COUNT(DISTINCT s.hadm_id) FROM v_admissions s JOIN v_actual a ON a.hadm_id = s.hadm_id
   WHERE s.dischtime < s.admittime) AS negative_interval_targets_retained,
  (SELECT COUNT(DISTINCT s.hadm_id) FROM v_admissions s JOIN v_actual a ON a.hadm_id = s.hadm_id
   WHERE s.dischtime IS NULL) AS null_discharge_targets_retained,
  (SELECT COUNT(*) FROM v_diagnoses WHERE seq_num = 1) AS excluded_first_ranked_diagnosis_rows,
  (SELECT COUNT(*) FROM v_diagnoses WHERE seq_num IS NULL) AS excluded_null_priority_rows,
  (SELECT COUNT(*) FROM v_diagnoses WHERE seq_num != 1 AND icd_code IS NULL)
    AS noncontributing_secondary_null_code_rows,
  (SELECT COUNT(*) FROM v_diagnoses WHERE seq_num != 1
     AND (icd_version IS NULL OR icd_version NOT IN (9, 10)))
    AS noncontributing_secondary_version_rows,
  (SELECT COUNT(*) FROM v_actual WHERE elixhauser_vanwalraven < 0) AS negative_score_targets,
  (SELECT COUNT(*) FROM v_actual WHERE elixhauser_vanwalraven = 0 AND elixhauser_count > 0)
    AS zero_score_targets_with_nonzero_domain_count;

-- ============================================================================
-- ASSERT: all Vxx invariants; diagnostics are not acceptance thresholds.
-- ============================================================================
ASSERT (
  (SELECT null_hadm_rows = 0
          AND null_subject_rows = 0
          AND duplicate_hadm_rows = 0
          AND null_feature_values = 0
          AND nonbinary_domain_values = 0
          AND out_of_range_count_rows = 0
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
          AND subject_id_mismatch_rows = 0
   FROM v02)
) AS 'V02 failed: admission coverage or subject identity.';

ASSERT (
  (SELECT COUNT(*) FROM v03) = 32
  AND NOT EXISTS (
    SELECT 1 FROM v03 WHERE mismatched_feature_rows != 0
       OR missing_feature_rows != 0 OR extra_feature_rows != 0
  )
) AS 'V03 failed: at least one historical flag, count or score differs from reconstruction.';

ASSERT (
  (SELECT nonhistorical_reference_code_rows = 0
          AND current_only_targets_with_mismatches = 0
          AND first_ranked_only_targets_with_mismatches = 0
          AND exact_boundary_targets_with_mismatches = 0
          AND overlap_targets_with_mismatches = 0
          AND excluded_interval_targets_with_mismatches = 0
   FROM v04)
) AS 'V04 failed: temporal or diagnosis-rank exclusion comparison.';

ASSERT (
  (SELECT source_null_hadm_rows = 0
          AND source_duplicate_hadm_rows = 0
          AND source_null_subject_rows = 0
          AND source_null_admittime_rows = 0
          AND invalid_eligible_history_source_rows = 0
          AND invalid_reference_source_rows = 0
          AND invalid_secondary_diagnosis_rows = 0
          AND reference_codes_without_secondary_source = 0
          AND duplicate_reference_code_rows = 0
          AND duplicate_reference_feature_rows = 0
   FROM v05)
) AS 'V05 failed: source keys, eligible-source/rank integrity or reference uniqueness.';

ASSERT (
  (SELECT invalid_zero_history_feature_values = 0
          AND invalid_no_secondary_code_feature_values = 0
          AND repeated_code_feature_mismatches = 0
   FROM v06)
) AS 'V06 failed: zero-history, no-secondary-code or repeated-code semantics.';

ASSERT (
  (SELECT diabetes_hierarchy_violation_rows = 0
          AND cancer_hierarchy_violation_rows = 0
          AND count_mismatch_rows = 0
          AND weighted_score_mismatch_rows = 0
   FROM v07)
) AS 'V07 failed: domain hierarchy, count arithmetic or weighted-score arithmetic.';

