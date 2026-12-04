# SQL Creation and Validation Sequence

## Purpose

This directory contains the validation scripts for the SQL tables used in the PhD thesis on outcome-oriented predictive process monitoring (OOPPM) in healthcare.

The table-creation SQL files and the validation SQL files are deliberately kept separate. The recommended reproducibility workflow is:

1. run the authorised table-creation script;
2. run the corresponding `<table_name>_validation.sql` script immediately afterwards;
3. inspect all invariant checks and descriptive diagnostics;
4. only use the table in downstream case-study processing after validation is satisfactory.

Validation scripts use the naming convention:

```text
<table_name>_validation.sql
```

For example:

```text
common_patient_history.sql
common_patient_history_validation.sql
```

The one naming exception in the creation layer is the Elixhauser implementation: the authorised creation script may be named `common_elixhauser_comorbidity.sql`, while the physical output table is `hosp.elixhauser`. In accordance with the validation naming convention, its validation file is therefore `elixhauser_validation.sql`.

---

# Recommended execution order

The sequence below reflects data dependencies and the order recommended for reproducing the thesis data layer.

## 1. AHRQ lookup tables

These tables should be created and validated first because diagnosis-derived common features depend on the chronic-diagnosis lookups, while the major/operating-room procedure lookups are reused in later case-study feature engineering.

### 1.1 ICD-9 chronic diagnosis lookup

Create:

```text
lookup_AHRQ_diagnosis_chronic_icd9.sql
```

Target table:

```text
mimic-iv-412215.hosp.lookup_AHRQ_diagnosis_chronic_icd9
```

Then validate:

```text
lookup_AHRQ_diagnosis_chronic_icd9_validation.sql
```

Source definition used in the thesis:
- AHRQ Chronic Condition Indicator (CCI), 2015;
- chronic ICD-9-CM codes only;
- mapped to single-level CCS 2015 categories.

Reference source count:
- 4,584 rows;
- 4,584 distinct ICD-9-CM codes.

### 1.2 ICD-10 chronic diagnosis lookup

Create:

```text
lookup_AHRQ_diagnosis_chronic_icd10.sql
```

Target table:

```text
mimic-iv-412215.hosp.lookup_AHRQ_diagnosis_chronic_icd10
```

Then validate:

```text
lookup_AHRQ_diagnosis_chronic_icd10_validation.sql
```

Source definition used in the thesis:
- AHRQ Chronic Condition Indicator Refined (CCIR), v2026.1;
- chronic ICD-10-CM codes only;
- mapped to all associated CCSR v2026.1 categories.

Reference source counts:
- 15,346 code-category rows;
- 12,955 distinct ICD-10-CM codes.

Multiple categories per ICD-10-CM code are expected.

### 1.3 ICD-9 major/operating-room procedure lookup

Create:

```text
lookup_AHRQ_procedures_surgery_icd9.sql
```

Target table:

```text
mimic-iv-412215.hosp.lookup_AHRQ_procedures_surgery_icd9
```

Then validate:

```text
lookup_AHRQ_procedures_surgery_icd9_validation.sql
```

Definition used in the thesis:
- AHRQ Procedure Classes 3 and 4;
- major diagnostic or therapeutic procedures expected to require an operating room.

Reference source count:
- 2,539 distinct ICD-9-CM procedure codes.

This lookup must not be described as containing every surgical procedure.

### 1.4 ICD-10 major/operating-room procedure lookup

Create:

```text
lookup_AHRQ_procedures_surgery_icd10.sql
```

Target table:

```text
mimic-iv-412215.hosp.lookup_AHRQ_procedures_surgery_icd10
```

Then validate:

```text
lookup_AHRQ_procedures_surgery_icd10_validation.sql
```

Definition used in the thesis:
- AHRQ Procedure Classes Refined v2026.1, classes 3 and 4;
- major diagnostic or therapeutic procedures expected to require an operating room.

Reference source count:
- 59,926 distinct ICD-10-PCS codes.

---

# 2. Common admission-level feature tables

These tables provide reusable patient/admission features that are not tied to one particular case-study decision point.

## 2.1 Diagnosis categories and chronic-condition burden

Create:

```text
common_diagnosis_categories_chronic.sql
```

Target table:

```text
mimic-iv-412215.hosp.common_diagnosis_categories_chronic
```

Dependencies:
- `lookup_AHRQ_diagnosis_chronic_icd9`
- `lookup_AHRQ_diagnosis_chronic_icd10`
- MIMIC-IV `diagnoses_icd`
- MIMIC-IV `admissions`

Then validate:

```text
common_diagnosis_categories_chronic_validation.sql
```

Important interpretation:
- the 18 broad diagnosis variables are thesis-defined ICD chapter/body-system abstractions;
- `chronic_count` is the number of distinct AHRQ chronic clinical categories recorded for an admission;
- `chronic_count` is not the number of distinct ICD codes and must not be interpreted as the exact number of diseases.

Thesis extraction reference:
- 431,231 admissions;
- mean chronic_count = 5.325322;
- median = 5;
- maximum = 29.

## 2.2 Patient demographics

Create the authorised demographics script.

Target table:

```text
mimic-iv-412215.hosp.common_patient_demographics
```

Then validate:

```text
common_patient_demographics_validation.sql
```

Important interpretation:
- age is reconstructed using the MIMIC-IV anchor-age method;
- ages below 18 are not assigned to the first adult age band;
- the terminal `88+` group accommodates the de-identification treatment of very old patients;
- race groupings are thesis-defined analytical categories, not MIMIC-IV source categories.

Thesis extraction reference:
- 431,231 rows;
- one row per admission;
- no null age groups in the adult cohort.

## 2.3 Patient history

Create:

```text
common_patient_history.sql
```

Target table:

```text
mimic-iv-412215.hosp.common_patient_history
```

Then validate:

```text
common_patient_history_validation.sql
```

Purpose:
- provides inter-case hospital-admission history available before each current admission;
- identifies each previous UHR as a distinct hospital admission episode;
- provides time since the immediately previous completed discharge;
- flags the patient's first recorded hospital admission.

Important interpretation:
- the UHR admission-type grouping is intentionally identical to `ch4_cohort.sql`;
- `ELECTIVE` and `SURGICAL SAME DAY ADMISSION` are classified as elective;
- the following are classified as emergency/unplanned for the thesis UHR definition:
  - `EU OBSERVATION`
  - `DIRECT OBSERVATION`
  - `EW EMER.`
  - `DIRECT EMER.`
  - `AMBULATORY OBSERVATION`
  - `OBSERVATION ADMIT`
  - `URGENT`
- each admission is classified as a UHR by comparing that admission only with its own immediate previous completed hospital discharge;
- the previous completed discharge is the latest `dischtime` strictly before the current admission time, which prevents overlapping admissions from producing invalid negative intervals;
- a qualifying UHR occurs strictly after that previous discharge and no later than 30 days afterwards (`0 < interval <= 30 days`);
- `unplanned_readmissions_count` counts distinct previous UHR admission episodes whose `admittime` is strictly earlier than the current admission;
- the current admission therefore never contributes to its own historical count;
- this differs from the Chapter 4 target construction: Chapter 4 searches the complete 30-day window after the current/index discharge for any qualifying future UHR, whereas this common table counts UHR admissions that have already occurred.

The physical field name `unplanned_readmissions_count` is retained for downstream compatibility. In thesis prose it should be described as the **number of previous UHRs** or **number of previous 30-day unplanned hospital readmission episodes**.

Reference results:
- previous reference statistics from the earlier patient-history implementation are superseded;
- rerun `common_patient_history_validation.sql` after materialising the corrected table and record the new distributional reference values there.

## 2.4 Elixhauser comorbidity

Create:

```text
common_elixhauser_comorbidity.sql
```

Target table:

```text
mimic-iv-412215.hosp.elixhauser
```

Then validate:

```text
elixhauser_validation.sql
```

Implementation:
- Quan-based 30-domain Elixhauser mapping;
- van Walraven weighted score;
- first-ranked diagnosis excluded in accordance with the adopted MIMIC/Quan implementation convention.

The thesis does not use the newer AHRQ 38-measure Elixhauser Refined implementation because several refined measures rely on present-on-admission information that is not available in MIMIC-IV `diagnoses_icd`.

Thesis extraction reference:
- 431,231 rows;
- mean Elixhauser count = 2.695474;
- median = 2;
- maximum = 15;
- mean van Walraven score = 5.795488.

---

# 3. Derived clinical tables

These tables form the reusable clinical-measurement layer. They are materialised independently of any case-study decision point. Temporal windows, eligible ICU stays, episode construction, and final OASIS assembly remain in the consuming chapter-specific SQL.

Recommended execution order within this layer:

1. `derived_ventilator_setting`
2. `derived_oxygen_delivery`
3. `derived_ventilation_status`
4. `derived_gcs`
5. `derived_vitalsign`
6. `derived_urine_output`
7. `derived_surgical_service`

`derived_ventilation_status` depends on the first two tables. The other shared OASIS component tables are decision-point agnostic and are consumed alongside it by chapter-specific OASIS assembly queries.

## 3.1 Ventilator settings

Create:

```text
derived_ventilator_setting.sql
```

Target table:

```text
mimic-iv-412215.hosp.derived_ventilator_setting
```

Then validate:

```text
derived_ventilator_setting_validation.sql
```

Provenance:
- based on the MIT-LCP MIMIC-IV `ventilator_setting` concept;
- materialised locally for reproducible use in the thesis.

Important cleaning inherited from the concept includes FiO2 normalisation and invalid-range handling for FiO2 and PEEP.

Thesis extraction reference:
- 1,006,127 rows;
- no duplicate subject/charttime keys;
- no null stay_id;
- no retained FiO2 or PEEP values outside the implemented valid ranges.

## 3.2 Oxygen delivery

Create:

```text
derived_oxygen_delivery.sql
```

Target table:

```text
mimic-iv-412215.hosp.derived_oxygen_delivery
```

Then validate:

```text
derived_oxygen_delivery_validation.sql
```

Provenance:
- adapted from the MIT-LCP MIMIC-IV `oxygen_delivery` concept;
- locally materialised;
- deterministic ordering retained for repeated observations at the same charttime.

Thesis extraction reference:
- 601,546 rows;
- no duplicate subject/charttime keys;
- no null stay_id.

## 3.3 Ventilation-status classification

Create:

```text
derived_ventilation_status.sql
```

Target table:

```text
mimic-iv-412215.hosp.derived_ventilation_status
```

Dependencies:
- `derived_ventilator_setting`
- `derived_oxygen_delivery`

Then validate:

```text
derived_ventilation_status_validation.sql
```

Purpose:
- provides the single reusable respiratory-support classification used by downstream case studies;
- prevents duplicated device/mode classification logic from drifting across case-study SQL;
- classifies respiratory support at the `stay_id + charttime` grain;
- contains no decision-point logic and does not construct ventilation episodes.

Approved status hierarchy:
1. Tracheostomy
2. InvasiveVent
3. NonInvasiveVent
4. HFNC
5. SupplementalOxygen
6. None

Rows for which no recognised support class can be assigned are retained as unclassified (`ventilation_status IS NULL`, priority 0) and may be excluded by downstream episode construction.

Important implementation detail:
- Bipap/CPAP masks are checked across `o2_delivery_device_1` through `o2_delivery_device_4` for the `NonInvasiveVent` class;
- this closes the secondary-device-slot gap while preserving the previously validated invasive-ventilation logic;
- validation found no eligible records in the current extraction where this secondary-slot correction changed the final NIV classification.

Validated extraction:
- 1,446,086 rows;
- 1,446,086 unique `stay_id + charttime` keys;
- duplicate keys: 0;
- null `stay_id`: 0;
- null `charttime`: 0;
- invalid statuses: 0;
- priority mismatches: 0;
- unclassified rows: 327,746.

Validated status counts:
- Tracheostomy: 38,427
- InvasiveVent: 540,185
- NonInvasiveVent: 16,013
- HFNC: 20,879
- SupplementalOxygen: 500,791
- None: 2,045
- Unclassified: 327,746

## 3.4 Glasgow Coma Scale

Create:

```text
derived_gcs.sql
```

Target table:

```text
mimic-iv-412215.hosp.derived_gcs
```

Then validate:

```text
derived_gcs_validation.sql
```

Purpose:
- provides a reusable timestamp-level GCS total at the `stay_id + charttime` grain;
- implements the adopted MIT-LCP OASIS GCS component logic, including the standard six-hour carry-forward from the immediately preceding observation where required;
- contains no cohort, decision-point, eligible-stay, or final OASIS scoring logic.

Validation should confirm:
- uniqueness at `stay_id + charttime`;
- non-null required keys;
- valid GCS values;
- correct six-hour carry-forward behaviour;
- source-to-output correspondence.

## 3.5 Vital signs

Create:

```text
derived_vitalsign.sql
```

Target table:

```text
mimic-iv-412215.hosp.derived_vitalsign
```

Then validate:

```text
derived_vitalsign_validation.sql
```

Purpose:
- provides reusable timestamp-level heart rate, mean blood pressure, respiratory rate, and temperature;
- applies the cleaning, aggregation, and unit-conversion rules required by the adopted MIT-LCP OASIS component logic;
- uses the `stay_id + charttime` grain;
- contains no decision-point or final OASIS scoring logic.

Validation should confirm:
- uniqueness at `stay_id + charttime`;
- non-null required keys;
- plausible cleaned ranges;
- temperature/unit-conversion correctness;
- source-to-output correspondence.

## 3.6 Urine output

Create:

```text
derived_urine_output.sql
```

Target table:

```text
mimic-iv-412215.hosp.derived_urine_output
```

Then validate:

```text
derived_urine_output_validation.sql
```

Purpose:
- provides reusable timestamp-level urine output for ICU stays;
- applies the GU-irrigant sign correction used by the adopted MIT-LCP OASIS component logic;
- uses the `stay_id + charttime` grain;
- contains no decision-point, rolling-window, or final OASIS scoring logic.

Validation should confirm:
- uniqueness at `stay_id + charttime`;
- non-null required keys;
- correct irrigant sign handling;
- absence of invalid negative quantities except where explicitly explained by the irrigant correction;
- source-to-output correspondence.

## 3.7 Surgical-service classification

Create:

```text
derived_surgical_service.sql
```

Target table:

```text
mimic-iv-412215.hosp.derived_surgical_service
```

Then validate:

```text
derived_surgical_service_validation.sql
```

Source:
- MIMIC-IV `services`.

Purpose:
- classifies each service-transfer record as surgical or non-surgical for reuse by the OASIS elective-surgery component;
- includes the adopted ORTHO handling;
- stores only the timestamped service fact and its classification.

Output grain/fields:
- `hadm_id`
- `transfertime`
- `curr_service`
- `is_surgical_service`

Important separation of responsibilities:
- this shared table does **not** combine service classification with `admission_type`;
- it does **not** apply a prediction-point or OASIS observation window;
- chapter-specific OASIS assembly combines `MAX(is_surgical_service)` over service rows available by `observation_end` with the admission-level `admission_type`.

Validation should confirm:
- no duplicate source-grain rows;
- required identifiers/timestamps are valid;
- correct surgical/non-surgical classification, including ORTHO handling;
- source-to-output row correspondence.

## 3.8 Shared OASIS component architecture

The public `physionet-data.mimiciv_derived.oasis` table is used as a validation reference on fully observable first-day windows; it is not the universal feature source for every prediction point.

Chapter-specific OASIS assembly tables, such as:

```text
ch4_icu_illness_severity.sql
ch5_dp2_icu_severity.sql
```

remain responsible for:
1. identifying ICU stays eligible at that chapter's decision point;
2. setting, for each eligible stay:

```text
observation_end = MIN(
    ICU intime + 24 hours,
    ICU outtime,
    decision point
)
```

3. joining the shared GCS, vital-sign, urine-output, ventilation-status, and surgical-service tables within the permitted observation window;
4. constructing ventilation episodes only after applying the chapter-specific temporal boundary;
5. combining surgical-service history with admission type;
6. applying the fixed OASIS component scoring thresholds;
7. aggregating multiple eligible ICU stays according to the chapter's defined rule.

The shared derived tables must remain decision-point agnostic. This prevents duplicated component logic while preserving temporal validity at each prediction point.

# 4. Event logs

The event logs should be generated only after the common source tables have been checked. They represent full reconstructed hospital traces; decision-point-specific prefixes are extracted later by the individual case studies.

## 4.1 Raw care-unit event log

Create:

```text
common_event_log_raw.sql
```

Target table:

```text
mimic-iv-412215.hosp.common_event_log_raw
```

Then validate:

```text
common_event_log_raw_validation.sql
```

Final thesis extraction:
- 1,560,787 events;
- 431,231 cases;
- no null timestamps/outtimes;
- no negative durations;
- exactly one terminal `Discharged` event per case;
- contiguous sequence numbers;
- no event extends beyond the reconstructed terminal discharge.

### Study-specific post-discharge repair

Source inspection identified 2,769 admissions containing at least one transfer whose start occurs after the recorded `admissions.dischtime`:
- 2,751 admissions have all such starts within seven days;
- 18 contain at least one start beyond seven days;
- 3,131 individual post-discharge starts fall within seven days;
- 18 fall beyond seven days.

The thesis therefore retains transfer starts no later than the exact seven-day boundary as plausible continuations of the recorded episode and excludes later starts.

A source `transfers.outtime` is retained only when temporally compatible with the reconstructed case boundary. This prevents a small number of anomalous outtimes from extending events months or years beyond the relevant admission while preserving genuine long stays.

This is a thesis-specific data-repair rule, not an official MIMIC-IV convention.

## 4.2 Abstracted event log

Create:

```text
common_event_log_abstracted.sql
```

Target table:

```text
mimic-iv-412215.hosp.common_event_log_abstracted
```

Dependency:
- validation assumes the raw event log already exists so their event skeletons can be compared.

Then validate:

```text
common_event_log_abstracted_validation.sql
```

Approved eight-activity vocabulary:
- Emergency
- ICU
- Surgery
- Recovery
- Stepdown
- Admission
- Ward
- Discharged

Final thesis extraction:
- 1,560,787 events;
- 431,231 cases;
- zero unmapped events;
- zero structural mismatches relative to the raw event log.

Important interpretation:
- `Surgery` is a surgical-care location abstraction based on designated care units;
- it does not by itself prove that an operation or reoperation occurred.

---

# 5. Validation philosophy

The validation scripts distinguish between two types of checks.

## Structural invariants

These should normally return zero failures, for example:
- duplicate-key violations;
- negative event durations;
- unexpected activity labels;
- unmapped activities;
- non-contiguous case sequences;
- cases without exactly one terminal discharge;
- raw/abstracted event-skeleton mismatches.

Failure of an invariant should be investigated before downstream analysis proceeds.

## Descriptive and distributional checks

These report quantities such as:
- row counts;
- activity frequencies;
- age-group frequencies;
- chronic-condition burden;
- Elixhauser score distributions;
- event-duration distributions.

The thesis results recorded in comments are reproducibility reference values for the dataset extraction used in the submitted research. They should not generally be converted into hard-coded pass/fail thresholds because values may legitimately change with another MIMIC-IV release, a different project-level source snapshot, or a deliberately modified cohort.

AHRQ lookup cardinalities are different: those counts are tied to the named AHRQ source releases and should reproduce when exactly the same source files are used.

---

# 6. Recommended repository layout

```text
sql/
├── lookup/
│   ├── lookup_AHRQ_diagnosis_chronic_icd9.sql
│   ├── lookup_AHRQ_diagnosis_chronic_icd10.sql
│   ├── lookup_AHRQ_procedures_surgery_icd9.sql
│   └── lookup_AHRQ_procedures_surgery_icd10.sql
├── common/
│   ├── common_diagnosis_categories_chronic.sql
│   ├── common_patient_demographics.sql
│   ├── common_patient_history.sql
│   └── common_elixhauser_comorbidity.sql
├── derived/
│   ├── derived_ventilator_setting.sql
│   ├── derived_oxygen_delivery.sql
│   ├── derived_ventilation_status.sql
│   ├── derived_gcs.sql
│   ├── derived_vitalsign.sql
│   ├── derived_urine_output.sql
│   └── derived_surgical_service.sql
└── event_log/
    ├── common_event_log_raw.sql
    └── common_event_log_abstracted.sql

validation/
├── lookup_AHRQ_diagnosis_chronic_icd9_validation.sql
├── lookup_AHRQ_diagnosis_chronic_icd10_validation.sql
├── lookup_AHRQ_procedures_surgery_icd9_validation.sql
├── lookup_AHRQ_procedures_surgery_icd10_validation.sql
├── common_diagnosis_categories_chronic_validation.sql
├── common_patient_demographics_validation.sql
├── common_patient_history_validation.sql
├── elixhauser_validation.sql
├── derived_ventilator_setting_validation.sql
├── derived_oxygen_delivery_validation.sql
├── derived_ventilation_status_validation.sql
├── derived_gcs_validation.sql
├── derived_vitalsign_validation.sql
├── derived_urine_output_validation.sql
├── derived_surgical_service_validation.sql
├── common_event_log_raw_validation.sql
└── common_event_log_abstracted_validation.sql
```

---

# 7. Reproducibility rule for downstream case studies

These common tables and event logs should be treated as the reusable data foundation.

Case-study SQL/notebooks must:
1. use the validated common/lookup/derived layer;
2. consume the shared derived component tables rather than duplicating GCS, vital-sign, urine-output, ventilation-status, or surgical-service classification logic;
3. keep decision-point-specific ICU eligibility, temporal windows, ventilation episode construction, and final OASIS assembly in the relevant chapter-specific SQL;
4. apply the case-study cohort definition;
5. identify the appropriate decision point;
6. truncate the event trace/prefix at that decision point;
7. derive only information considered available under the case study's stated modelling assumptions;
8. validate case-study-specific tables separately.

The full common event log must never be encoded directly for a predictive model without decision-point-specific prefix extraction, because doing so would expose future pathway events to the model.
