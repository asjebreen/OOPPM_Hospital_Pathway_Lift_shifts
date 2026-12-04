-- ============================================================================
-- common_elixhauser.sql
-- Prior-history Elixhauser domains, count and van Walraven score
-- GoogleSQL / BigQuery
-- ============================================================================
-- PURPOSE
--   Create the common diagnosis-history feature table used by Chapters 4, 5
--   and 6. For each target admission, summarise secondary-ranked diagnoses
--   from eligible prior recorded admissions for the same patient. Current-
--   admission diagnoses never contribute to that admission's own features.
--   History is fixed at target admittime, not refreshed at later decision points.
--
-- OUTPUT CONTRACT
--   Table: mimic-iv-412215.hosp.common_elixhauser
--   Grain/key: exactly one row per admissions.hadm_id.
--   Columns, in order: hadm_id, subject_id, 30 final binary comorbidity domains,
--   elixhauser_count, elixhauser_vanwalraven. All 34 columns are INT64.
--   subject_id must match admissions; all output keys/features are non-null.
--   Domain values are 0/1. The count is their unweighted sum. The score is a
--   signed weighted sum: negative scores are legitimate and must not be clipped.
--   All admissions remain targets, including those with no eligible history.
--
-- SOURCE DEPENDENCIES
--   mimic-iv-412215.hosp.admissions
--   mimic-iv-412215.hosp.diagnoses_icd
--   admissions requires unique, non-null hadm_id and non-null subject_id and
--   admittime. Null discharges and negative intervals are handled below, not
--   repaired. The embedded ICD mappings and weights are the supplied project
--   specification; this query does not create or read an AHRQ refined lookup.
--
-- TEMPORAL ELIGIBILITY
--   A source admission qualifies only when:
--     source.subject_id = target.subject_id
--     AND source.hadm_id != target.hadm_id
--     AND source.dischtime IS NOT NULL
--     AND source.dischtime >= source.admittime
--     AND source.dischtime < target.admittime
--   Use exact timestamps. Equal source-discharge/target-admission times are
--   excluded. Zero-length source admissions are allowed when strictly earlier.
--   Invalid negative-interval and null-discharge admissions contribute no
--   historical diagnoses. These are SOURCE exclusions only: the same rows
--   remain output TARGETS and may receive other valid earlier history.
--   Do not swap, clip or impute source timestamps. Case-study cohorts are not
--   changed. Use all eligible recorded history, without a lookback limit.
--
-- DIAGNOSIS SELECTION
--   Retain seq_num != 1 within each historical source admission. The SQL
--   predicate also excludes NULL seq_num values. Do not relabel the source
--   diagnosis priorities after combining admissions, or apply this filter to
--   the target's own diagnoses instead. A code excluded as first-ranked in
--   one source can still contribute when secondary-ranked in another eligible
--   source. Priority is an operational ranking, not proof of principal-diagnosis
--   or present-on-admission status. DRG and POA exclusions are not implemented.
--   Only ICD-9/ICD-10 codes matching the embedded rules set a domain flag;
--   null, unsupported-version and unmapped codes set no flag.
--
-- MAPPING AND HISTORY AGGREGATION
--   Retain the supplied Quan-compatible 30-domain specification and all embedded
--   ICD-9/ICD-10 rules. This is not the AHRQ Elixhauser Refined algorithm.
--   Raw domain flags use MAX(CASE) across all eligible historical diagnoses.
--   Repetition within or across source admissions cannot inflate a binary flag.
--   Uncomplicated/complicated hypertension are merged into hypertension.
--   Apply these hierarchies AFTER pooling history, even when the codes occur
--   in different prior admissions:
--     diabetes_complicated = 1 -> diabetes_uncomplicated = 0;
--     metastatic_cancer = 1 -> solid_tumor = 0.
--   Sum the final 30 indicators for elixhauser_count. Apply the supplied van
--   Walraven weights once to those final indicators for elixhauser_vanwalraven.
--   Do not sum/average/max source-admission scores or final domain counts.
--
-- INTERPRETATION / AVAILABILITY
--   Prior discharge is the operational proxy for historical code availability;
--   actual code-finalisation timestamps are not observed or tested here.
--   A positive domain represents qualifying recorded historical evidence, not
--   proof that the condition is active or present on the target admission.
--   An all-zero row means no qualifying evidence after eligibility, ranking,
--   mapping and hierarchy rules. It does not prove absence of disease or of
--   healthcare history outside the available records. A missing output row is
--   an integrity failure, not a zero-history state.
--   A zero weighted score alone need not mean zero domains: some weights are
--   zero and positive/negative contributions can cancel. Negative weights are
--   not causal protective effects. The historical score is a study feature,
--   not a calibrated outcome probability for these case studies.
--
-- METHODOLOGICAL REFERENCES RETAINED FROM THE PROJECT SPECIFICATION
--   Quan H, Sundararajan V, Halfon P, et al. Coding algorithms for defining
--   comorbidities in ICD-9-CM and ICD-10 administrative data.
--   Medical Care. 2005;43(11):1130-1139.
--   van Walraven C, Austin PC, Jennings A, Quan H, Forster AJ. A modification
--   of the Elixhauser comorbidity measures into a point system for hospital
--   death using administrative data. Medical Care. 2009;47(6):626-633.
--
-- EXECUTION / VALIDATION
--   Run this creation query, then common_elixhauser_validation.sql as a complete
--   BigQuery script against unchanged source/output tables. The validator
--   reconstructs all 30 final flags and both summary features from raw data.
--   Raw excluded intervals are descriptive diagnostics, not zero-count failures.
--   Invalidate dependent query, matrix and model caches after rebuilding.
-- ============================================================================

CREATE OR REPLACE TABLE `mimic-iv-412215.hosp.common_elixhauser` AS

WITH admission_dates AS (
  SELECT hadm_id, subject_id, admittime, dischtime
  FROM `mimic-iv-412215.hosp.admissions`
),

-- Filter historical contributions only; keep all admissions as output targets.
prior_admission_map AS (
  SELECT
    target.hadm_id AS target_hadm_id,
    prior.hadm_id  AS source_hadm_id
  FROM admission_dates target
  JOIN admission_dates prior
    ON  prior.subject_id = target.subject_id
    AND prior.hadm_id    != target.hadm_id
    AND prior.dischtime IS NOT NULL
    AND prior.dischtime >= prior.admittime
    AND prior.dischtime  < target.admittime
),

-- Apply diagnosis priority within EACH source admission before pooling history.
-- SQL seq_num != 1 also excludes NULL priorities; that convention is preserved.
diag_by_source AS (
  SELECT
    hadm_id AS source_hadm_id,
    seq_num,
    CASE WHEN icd_version = 9 THEN icd_code END AS icd9_code,
    CASE WHEN icd_version = 10 THEN icd_code END AS icd10_code
  FROM `mimic-iv-412215.hosp.diagnoses_icd`
  WHERE seq_num != 1  -- operationally retain secondary-ranked diagnoses only; see header
),

-- Repeated source codes are allowed: MAX(CASE) below records domain presence.
diag AS (
  SELECT
    m.target_hadm_id AS hadm_id,
    d.icd9_code,
    d.icd10_code
  FROM prior_admission_map m
  JOIN diag_by_source d
    ON d.source_hadm_id = m.source_hadm_id
),

-- Pool raw domain flags across all eligible history before applying hierarchies.
eliflg AS (
  SELECT
    adm.hadm_id,

    -- Congestive heart failure
    MAX(CASE
      WHEN icd9_code IN ('39891','40201','40211','40291','40401','40403','40411','40413','40491','40493') THEN 1
      WHEN SUBSTR(icd9_code, 1, 4) IN ('4254','4255','4256','4257','4258','4259') THEN 1
      WHEN SUBSTR(icd9_code, 1, 3) = '428' THEN 1
      WHEN SUBSTR(icd10_code, 1, 4) IN ('I099','I110','I130','I132','I255','I420','I425','I426','I427','I428','I429','P290') THEN 1
      WHEN SUBSTR(icd10_code, 1, 3) IN ('I43','I50') THEN 1
      ELSE 0 END) AS chf,

    -- Cardiac arrhythmias
    MAX(CASE
      WHEN icd9_code IN ('42613','42610','42612','99601','99604') THEN 1
      WHEN SUBSTR(icd9_code, 1, 4) IN ('4260','4267','4269','4270','4271','4272','4273','4274','4276','4277','4278','4279','7850','V450','V533') THEN 1
      WHEN SUBSTR(icd10_code, 1, 4) IN ('I441','I442','I443','I456','I459','R000','R001','R008','T821','Z450','Z950') THEN 1
      WHEN SUBSTR(icd10_code, 1, 3) IN ('I47','I48','I49') THEN 1
      ELSE 0 END) AS arrhy,

    -- Valvular disease
    MAX(CASE
      WHEN SUBSTR(icd9_code, 1, 4) IN ('0932','7463','7464','7465','7466','V422','V433') THEN 1
      WHEN SUBSTR(icd9_code, 1, 3) IN ('394','395','396','397','424') THEN 1
      WHEN SUBSTR(icd10_code, 1, 4) IN ('A520','I091','I098','Q230','Q231','Q232','Q233','Z952','Z953','Z954') THEN 1
      WHEN SUBSTR(icd10_code, 1, 3) IN ('I05','I06','I07','I08','I34','I35','I36','I37','I38','I39') THEN 1
      ELSE 0 END) AS valve,

    -- Pulmonary circulation disorder
    MAX(CASE
      WHEN SUBSTR(icd9_code, 1, 4) IN ('4150','4151','4170','4178','4179') THEN 1
      WHEN SUBSTR(icd9_code, 1, 3) = '416' THEN 1
      WHEN SUBSTR(icd10_code, 1, 4) IN ('I280','I288','I289') THEN 1
      WHEN SUBSTR(icd10_code, 1, 3) IN ('I26','I27') THEN 1
      ELSE 0 END) AS pulmcirc,

    -- Peripheral vascular disorder
    MAX(CASE
      WHEN SUBSTR(icd9_code, 1, 4) IN ('0930','4373','4431','4432','4433','4434','4435','4436','4437','4438','4439','4471','5571','5579','V434') THEN 1
      WHEN SUBSTR(icd9_code, 1, 3) IN ('440','441') THEN 1
      WHEN SUBSTR(icd10_code, 1, 4) IN ('I731','I738','I739','I771','I790','I792','K551','K558','K559','Z958','Z959') THEN 1
      WHEN SUBSTR(icd10_code, 1, 3) IN ('I70','I71') THEN 1
      ELSE 0 END) AS perivasc,

    -- Hypertension (uncomplicated + complicated merged into one category)
    MAX(CASE
      WHEN SUBSTR(icd9_code, 1, 3) IN ('401','402','403','404','405') THEN 1
      WHEN SUBSTR(icd10_code, 1, 3) IN ('I10','I11','I12','I13','I15') THEN 1
      ELSE 0 END) AS htn,

    -- Paralysis
    MAX(CASE
      WHEN SUBSTR(icd9_code, 1, 4) IN ('3341','3440','3441','3442','3443','3444','3445','3446','3449') THEN 1
      WHEN SUBSTR(icd9_code, 1, 3) IN ('342','343') THEN 1
      WHEN SUBSTR(icd10_code, 1, 4) IN ('G041','G114','G801','G802','G830','G831','G832','G833','G834','G839') THEN 1
      WHEN SUBSTR(icd10_code, 1, 3) IN ('G81','G82') THEN 1
      ELSE 0 END) AS para,

    -- Other neurological disorders
    MAX(CASE
      WHEN icd9_code = '33392' THEN 1
      WHEN SUBSTR(icd9_code, 1, 4) IN ('3319','3320','3321','3334','3335','3362','3481','3483','7803','7843') THEN 1
      WHEN SUBSTR(icd9_code, 1, 3) IN ('334','335','340','341','345') THEN 1
      WHEN SUBSTR(icd10_code, 1, 4) IN ('G254','G255','G312','G318','G319','G931','G934','R470') THEN 1
      WHEN SUBSTR(icd10_code, 1, 3) IN ('G10','G11','G12','G13','G20','G21','G22','G32','G35','G36','G37','G40','G41') THEN 1
      WHEN SUBSTR(icd10_code, 1, 3) = 'R56' THEN 1
      ELSE 0 END) AS neuro,

    -- Chronic pulmonary disease
    MAX(CASE
      WHEN SUBSTR(icd9_code, 1, 4) IN ('4168','4169','5064','5081','5088') THEN 1
      WHEN SUBSTR(icd9_code, 1, 3) IN ('490','491','492','493','494','495','496','497','498','499','500','501','502','503','504','505') THEN 1
      WHEN SUBSTR(icd10_code, 1, 4) IN ('I278','I279','J684','J701','J703') THEN 1
      WHEN SUBSTR(icd10_code, 1, 3) IN ('J40','J41','J42','J43','J44','J45','J46','J47','J60','J61','J62','J63','J64','J65','J66','J67') THEN 1
      ELSE 0 END) AS chrnlung,

    -- Diabetes w/o chronic complications
    MAX(CASE
      WHEN SUBSTR(icd9_code, 1, 4) IN ('2500','2501','2502','2503') THEN 1
      WHEN SUBSTR(icd10_code, 1, 4) IN ('E100','E101','E109','E110','E111','E119','E120','E121','E129','E130','E131','E139','E140','E141','E149') THEN 1
      ELSE 0 END) AS dm,

    -- Diabetes w/ chronic complications
    MAX(CASE
      WHEN SUBSTR(icd9_code, 1, 4) IN ('2504','2505','2506','2507','2508','2509') THEN 1
      WHEN SUBSTR(icd10_code, 1, 4) IN ('E102','E103','E104','E105','E106','E107','E108','E112','E113','E114','E115','E116','E117','E118',
                                          'E122','E123','E124','E125','E126','E127','E128','E132','E133','E134','E135','E136','E137','E138',
                                          'E142','E143','E144','E145','E146','E147','E148') THEN 1
      ELSE 0 END) AS dmcx,

    -- Hypothyroidism
    MAX(CASE
      WHEN SUBSTR(icd9_code, 1, 4) IN ('2409','2461','2468') THEN 1
      WHEN SUBSTR(icd9_code, 1, 3) IN ('243','244') THEN 1
      WHEN SUBSTR(icd10_code, 1, 4) = 'E890' THEN 1
      WHEN SUBSTR(icd10_code, 1, 3) IN ('E00','E01','E02','E03') THEN 1
      ELSE 0 END) AS hypothy,

    -- Renal failure
    MAX(CASE
      WHEN icd9_code IN ('40301','40311','40391','40402','40403','40412','40413','40492','40493') THEN 1
      WHEN SUBSTR(icd9_code, 1, 4) IN ('5880','V420','V451') THEN 1
      WHEN SUBSTR(icd9_code, 1, 3) IN ('585','586','V56') THEN 1
      WHEN SUBSTR(icd10_code, 1, 4) IN ('I120','I131','N250','Z490','Z491','Z492','Z940','Z992') THEN 1
      WHEN SUBSTR(icd10_code, 1, 3) IN ('N18','N19') THEN 1
      ELSE 0 END) AS renlfail,

    -- Liver disease
    MAX(CASE
      WHEN icd9_code IN ('07022','07023','07032','07033','07044','07054') THEN 1
      WHEN SUBSTR(icd9_code, 1, 4) IN ('0706','0709','4560','4561','4562','5722','5723','5724','5725','5726','5727','5728','5733','5734','5738','5739','V427') THEN 1
      WHEN SUBSTR(icd9_code, 1, 3) IN ('570','571') THEN 1
      WHEN SUBSTR(icd10_code, 1, 4) IN ('I864','I982','K711','K713','K714','K715','K717','K760','K762','K763','K764','K765','K766','K767','K768','K769','Z944') THEN 1
      WHEN SUBSTR(icd10_code, 1, 3) IN ('B18','I85','K70','K72','K73','K74') THEN 1
      ELSE 0 END) AS liver,

    -- Peptic ulcer disease (excluding bleeding)
    MAX(CASE
      WHEN SUBSTR(icd9_code, 1, 4) IN ('5317','5319','5327','5329','5337','5339','5347','5349') THEN 1
      WHEN SUBSTR(icd10_code, 1, 4) IN ('K257','K259','K267','K269','K277','K279','K287','K289') THEN 1
      ELSE 0 END) AS ulcer,

    -- HIV/AIDS
    MAX(CASE
      WHEN SUBSTR(icd9_code, 1, 3) IN ('042','043','044') THEN 1
      WHEN SUBSTR(icd10_code, 1, 3) IN ('B20','B21','B22','B24') THEN 1
      ELSE 0 END) AS aids,

    -- Lymphoma
    MAX(CASE
      WHEN SUBSTR(icd9_code, 1, 4) IN ('2030','2386') THEN 1
      WHEN SUBSTR(icd9_code, 1, 3) IN ('200','201','202') THEN 1
      WHEN SUBSTR(icd10_code, 1, 4) IN ('C900','C902') THEN 1
      WHEN SUBSTR(icd10_code, 1, 3) IN ('C81','C82','C83','C84','C85','C88','C96') THEN 1
      ELSE 0 END) AS lymph,

    -- Metastatic cancer
    MAX(CASE
      WHEN SUBSTR(icd9_code, 1, 3) IN ('196','197','198','199') THEN 1
      WHEN SUBSTR(icd10_code, 1, 3) IN ('C77','C78','C79','C80') THEN 1
      ELSE 0 END) AS mets,

    -- Solid tumour without metastasis
    MAX(CASE
      WHEN SUBSTR(icd9_code, 1, 3) IN ('140','141','142','143','144','145','146','147','148','149','150','151','152','153','154','155',
                                          '156','157','158','159','160','161','162','163','164','165','166','167','168','169','170','171',
                                          '172','174','175','176','177','178','179','180','181','182','183','184','185','186','187','188',
                                          '189','190','191','192','193','194','195') THEN 1
      WHEN SUBSTR(icd10_code, 1, 3) IN ('C00','C01','C02','C03','C04','C05','C06','C07','C08','C09','C10','C11','C12','C13','C14','C15',
                                          'C16','C17','C18','C19','C20','C21','C22','C23','C24','C25','C26','C30','C31','C32','C33','C34',
                                          'C37','C38','C39','C40','C41','C43','C45','C46','C47','C48','C49','C50','C51','C52','C53','C54',
                                          'C55','C56','C57','C58','C60','C61','C62','C63','C64','C65','C66','C67','C68','C69','C70','C71',
                                          'C72','C73','C74','C75','C76','C97') THEN 1
      ELSE 0 END) AS tumor,

    -- Rheumatoid arthritis / collagen vascular disease
    MAX(CASE
      WHEN icd9_code IN ('72889','72930') THEN 1
      WHEN SUBSTR(icd9_code, 1, 4) IN ('7010','7100','7101','7102','7103','7104','7108','7109','7112','7193','7285') THEN 1
      WHEN SUBSTR(icd9_code, 1, 3) IN ('446','714','720','725') THEN 1
      WHEN SUBSTR(icd10_code, 1, 4) IN ('L940','L941','L943','M120','M123','M310','M311','M312','M313','M461','M468','M469') THEN 1
      WHEN SUBSTR(icd10_code, 1, 3) IN ('M05','M06','M08','M30','M32','M33','M34','M35','M45') THEN 1
      ELSE 0 END) AS arth,

    -- Coagulopathy
    MAX(CASE
      WHEN SUBSTR(icd9_code, 1, 4) IN ('2871','2873','2874','2875') THEN 1
      WHEN SUBSTR(icd9_code, 1, 3) = '286' THEN 1
      WHEN SUBSTR(icd10_code, 1, 4) IN ('D691','D693','D694','D695','D696') THEN 1
      WHEN SUBSTR(icd10_code, 1, 3) IN ('D65','D66','D67','D68') THEN 1
      ELSE 0 END) AS coag,

    -- Obesity
    MAX(CASE
      WHEN SUBSTR(icd9_code, 1, 4) = '2780' THEN 1
      WHEN SUBSTR(icd10_code, 1, 3) = 'E66' THEN 1
      ELSE 0 END) AS obese,

    -- Weight loss
    MAX(CASE
      WHEN SUBSTR(icd9_code, 1, 4) IN ('7832','7994') THEN 1
      WHEN SUBSTR(icd9_code, 1, 3) IN ('260','261','262','263') THEN 1
      WHEN SUBSTR(icd10_code, 1, 4) = 'R634' THEN 1
      WHEN SUBSTR(icd10_code, 1, 3) = 'R64' THEN 1
      WHEN SUBSTR(icd10_code, 1, 3) IN ('E40','E41','E42','E43','E44','E45','E46') THEN 1
      ELSE 0 END) AS wghtloss,

    -- Fluid and electrolyte disorders
    MAX(CASE
      WHEN SUBSTR(icd9_code, 1, 4) = '2536' THEN 1
      WHEN SUBSTR(icd9_code, 1, 3) = '276' THEN 1
      WHEN SUBSTR(icd10_code, 1, 4) = 'E222' THEN 1
      WHEN SUBSTR(icd10_code, 1, 3) IN ('E86','E87') THEN 1
      ELSE 0 END) AS lytes,

    -- Blood loss anemia
    MAX(CASE
      WHEN SUBSTR(icd9_code, 1, 4) = '2800' THEN 1
      WHEN SUBSTR(icd10_code, 1, 4) = 'D500' THEN 1
      ELSE 0 END) AS bldloss,

    -- Deficiency anemias
    MAX(CASE
      WHEN SUBSTR(icd9_code, 1, 4) IN ('2801','2802','2803','2804','2805','2806','2807','2808','2809') THEN 1
      WHEN SUBSTR(icd9_code, 1, 3) = '281' THEN 1
      WHEN SUBSTR(icd10_code, 1, 4) IN ('D508','D509') THEN 1
      WHEN SUBSTR(icd10_code, 1, 3) IN ('D51','D52','D53') THEN 1
      ELSE 0 END) AS anemdef,

    -- Alcohol abuse
    MAX(CASE
      WHEN SUBSTR(icd9_code, 1, 4) IN ('2652','2911','2912','2913','2915','2916','2917','2918','2919','3030','3039','3050','3575','4255','5353','5710','5711','5712','5713','V113') THEN 1
      WHEN SUBSTR(icd9_code, 1, 3) = '980' THEN 1
      WHEN SUBSTR(icd10_code, 1, 4) IN ('G621','I426','K292','K700','K703','K709','Z502','Z714','Z721') THEN 1
      WHEN SUBSTR(icd10_code, 1, 3) IN ('F10','E52','T51') THEN 1
      ELSE 0 END) AS alcohol,

    -- Drug abuse
    MAX(CASE
      WHEN icd9_code = 'V6542' THEN 1
      WHEN SUBSTR(icd9_code, 1, 4) IN ('3052','3053','3054','3055','3056','3057','3058','3059') THEN 1
      WHEN SUBSTR(icd9_code, 1, 3) IN ('292','304') THEN 1
      WHEN SUBSTR(icd10_code, 1, 4) IN ('Z715','Z722') THEN 1
      WHEN SUBSTR(icd10_code, 1, 3) IN ('F11','F12','F13','F14','F15','F16','F18','F19') THEN 1
      ELSE 0 END) AS drug,

    -- Psychoses
    MAX(CASE
      WHEN icd9_code IN ('29604','29614','29644','29654') THEN 1
      WHEN SUBSTR(icd9_code, 1, 4) = '2938' THEN 1
      WHEN SUBSTR(icd9_code, 1, 3) IN ('295','297','298') THEN 1
      WHEN SUBSTR(icd10_code, 1, 4) IN ('F302','F312','F315') THEN 1
      WHEN SUBSTR(icd10_code, 1, 3) IN ('F20','F22','F23','F24','F25','F28','F29') THEN 1
      ELSE 0 END) AS psych,

    -- Depression
    MAX(CASE
      WHEN SUBSTR(icd9_code, 1, 4) IN ('2962','2963','2965','3004') THEN 1
      WHEN SUBSTR(icd9_code, 1, 3) IN ('309','311') THEN 1
      WHEN SUBSTR(icd10_code, 1, 4) IN ('F204','F313','F314','F315','F341','F412','F432') THEN 1
      WHEN SUBSTR(icd10_code, 1, 3) IN ('F32','F33') THEN 1
      ELSE 0 END) AS depress

  FROM `mimic-iv-412215.hosp.admissions` adm
  LEFT JOIN diag
    ON adm.hadm_id = diag.hadm_id
  GROUP BY adm.hadm_id
)

SELECT
  adm.hadm_id,
  adm.subject_id,

  chf       AS congestive_heart_failure,
  arrhy     AS cardiac_arrhythmias,
  valve     AS valvular_disease,
  pulmcirc  AS pulmonary_circulation,
  perivasc  AS peripheral_vascular,
  htn       AS hypertension,
  para      AS paralysis,
  neuro     AS other_neurological,
  chrnlung  AS chronic_pulmonary,
  CASE WHEN dmcx = 1 THEN 0 ELSE dm END AS diabetes_uncomplicated,
  dmcx      AS diabetes_complicated,
  hypothy   AS hypothyroidism,
  renlfail  AS renal_failure,
  liver     AS liver_disease,
  ulcer     AS peptic_ulcer,
  aids      AS aids,
  lymph     AS lymphoma,
  mets      AS metastatic_cancer,
  CASE WHEN mets = 1 THEN 0 ELSE tumor END AS solid_tumor,
  arth      AS rheumatoid_arthritis,
  coag      AS coagulopathy,
  obese     AS obesity,
  wghtloss  AS weight_loss,
  lytes     AS fluid_electrolyte,
  bldloss   AS blood_loss_anemia,
  anemdef   AS deficiency_anemias,
  alcohol   AS alcohol_abuse,
  drug      AS drug_abuse,
  psych     AS psychoses,
  depress   AS depression,

  -- Unweighted count
  (chf + arrhy + valve + pulmcirc + perivasc + htn + para + neuro + chrnlung
   + (CASE WHEN dmcx = 1 THEN 0 ELSE dm END) + dmcx + hypothy + renlfail + liver + ulcer
   + aids + lymph + mets + (CASE WHEN mets = 1 THEN 0 ELSE tumor END) + arth + coag
   + obese + wghtloss + lytes + bldloss + anemdef + alcohol + drug + psych + depress
  ) AS elixhauser_count,

  -- van Walraven (2009) weighted score
  (7   * chf
   + 5   * arrhy
   + (-1) * valve
   + 4   * pulmcirc
   + 2   * perivasc
   + 0   * htn
   + 7   * para
   + 6   * neuro
   + 3   * chrnlung
   + 0   * (CASE WHEN dmcx = 1 THEN 0 ELSE dm END)
   + 0   * dmcx
   + 0   * hypothy
   + 5   * renlfail
   + 11  * liver
   + 0   * ulcer
   + 0   * aids
   + 9   * lymph
   + 12  * mets
   + 4   * (CASE WHEN mets = 1 THEN 0 ELSE tumor END)
   + 0   * arth
   + 3   * coag
   + (-4) * obese
   + 6   * wghtloss
   + 5   * lytes
   + (-2) * bldloss
   + (-2) * anemdef
   + 0   * alcohol
   + (-7) * drug
   + 0   * psych
   + (-3) * depress
  ) AS elixhauser_vanwalraven

FROM `mimic-iv-412215.hosp.admissions` adm
LEFT JOIN eliflg eli
  ON adm.hadm_id = eli.hadm_id;