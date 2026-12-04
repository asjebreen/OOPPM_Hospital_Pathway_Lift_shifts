-- ============================================================================
-- derived_ventilation_status_validation
-- Validation for: `mimic-iv-412215.hosp.derived_ventilation_status`
-- ============================================================================
-- Unless explicitly marked descriptive, violation/mismatch counts should be 0.
-- No aggregate COUNT(DISTINCT ...) operations are used.
-- ============================================================================

-- ---------------------------------------------------------------------------
-- 1. Grain and required identifiers
-- EXPECTED:
--   duplicate_stay_charttime_rows = 0
--   null_stay_id                  = 0
--   null_charttime                = 0
-- ---------------------------------------------------------------------------
WITH grain AS (
  SELECT
    stay_id,
    charttime,
    COUNT(*) AS n
  FROM `mimic-iv-412215.hosp.derived_ventilation_status`
  GROUP BY stay_id, charttime
)
SELECT
  (SELECT COUNT(*) FROM `mimic-iv-412215.hosp.derived_ventilation_status`) AS row_count,
  (SELECT COUNT(*) FROM grain) AS unique_stay_charttime,
  (SELECT COALESCE(SUM(n - 1), 0) FROM grain) AS duplicate_stay_charttime_rows,
  (SELECT COUNTIF(stay_id IS NULL)
   FROM `mimic-iv-412215.hosp.derived_ventilation_status`) AS null_stay_id,
  (SELECT COUNTIF(charttime IS NULL)
   FROM `mimic-iv-412215.hosp.derived_ventilation_status`) AS null_charttime;

-- ---------------------------------------------------------------------------
-- 2. Vocabulary and status-priority mapping
-- EXPECTED: all violation counts = 0
-- NULL ventilation_status is allowed and must have status_priority = 0.
-- ---------------------------------------------------------------------------
SELECT
  COUNTIF(
    ventilation_status IS NOT NULL
    AND ventilation_status NOT IN (
      'Tracheostomy', 'InvasiveVent', 'NonInvasiveVent',
      'HFNC', 'SupplementalOxygen', 'None'
    )
  ) AS invalid_status,
  COUNTIF(status_priority < 0 OR status_priority > 6) AS invalid_priority,
  COUNTIF(
    status_priority !=
      CASE ventilation_status
        WHEN 'Tracheostomy' THEN 6
        WHEN 'InvasiveVent' THEN 5
        WHEN 'NonInvasiveVent' THEN 4
        WHEN 'HFNC' THEN 3
        WHEN 'SupplementalOxygen' THEN 2
        WHEN 'None' THEN 1
        ELSE 0
      END
  ) AS priority_mismatches,
  COUNTIF(ventilation_status IS NULL) AS unclassified_rows
FROM `mimic-iv-412215.hosp.derived_ventilation_status`;

-- ---------------------------------------------------------------------------
-- 3. Source chart-time coverage
-- EXPECTED:
--   missing_source_charttimes = 0
--   unexpected_derived_rows   = 0
-- ---------------------------------------------------------------------------
WITH source_charttimes AS (
  SELECT stay_id, charttime
  FROM `mimic-iv-412215.hosp.derived_ventilator_setting`
  UNION DISTINCT
  SELECT stay_id, charttime
  FROM `mimic-iv-412215.hosp.derived_oxygen_delivery`
),
derived_charttimes AS (
  SELECT stay_id, charttime
  FROM `mimic-iv-412215.hosp.derived_ventilation_status`
)
SELECT
  (
    SELECT COUNT(*)
    FROM (
      SELECT * FROM source_charttimes
      EXCEPT DISTINCT
      SELECT * FROM derived_charttimes
    )
  ) AS missing_source_charttimes,
  (
    SELECT COUNT(*)
    FROM (
      SELECT * FROM derived_charttimes
      EXCEPT DISTINCT
      SELECT * FROM source_charttimes
    )
  ) AS unexpected_derived_rows;

-- ---------------------------------------------------------------------------
-- 4. Secondary-slot NIV coverage
--
-- A row is "secondary-slot NIV eligible" when device_2/3/4 contains Bipap/CPAP,
-- device_1 does not, and no higher-priority tracheostomy/invasive signal exists.
--
-- EXPECTED:
--   secondary_slot_niv_classification_mismatches = 0
--
-- eligible/matched counts are descriptive and quantify the effect of fixing the
-- old device_1-only gap.
-- ---------------------------------------------------------------------------
WITH source AS (
  SELECT
    ct.stay_id,
    ct.charttime,
    vs.ventilator_mode,
    vs.ventilator_mode_hamilton,
    od.o2_delivery_device_1,
    od.o2_delivery_device_2,
    od.o2_delivery_device_3,
    od.o2_delivery_device_4
  FROM (
    SELECT stay_id, charttime
    FROM `mimic-iv-412215.hosp.derived_ventilator_setting`
    UNION DISTINCT
    SELECT stay_id, charttime
    FROM `mimic-iv-412215.hosp.derived_oxygen_delivery`
  ) ct
  LEFT JOIN `mimic-iv-412215.hosp.derived_ventilator_setting` vs
    USING (stay_id, charttime)
  LEFT JOIN `mimic-iv-412215.hosp.derived_oxygen_delivery` od
    USING (stay_id, charttime)
),
flags AS (
  SELECT
    *,
    EXISTS (
      SELECT 1
      FROM UNNEST([
        o2_delivery_device_2,
        o2_delivery_device_3,
        o2_delivery_device_4
      ]) device
      WHERE TRIM(device) IN ('Bipap mask', 'CPAP mask')
    ) AS secondary_niv,

    TRIM(o2_delivery_device_1) IN ('Bipap mask', 'CPAP mask') AS primary_niv,

    TRIM(o2_delivery_device_1) IN (
      'Tracheostomy tube', 'Trach mask', 'Endotracheal tube'
    )
      OR ventilator_mode IN (
        '(S) CMV', 'APRV', 'APRV/Biphasic+ApnPress', 'APRV/Biphasic+ApnVol',
        'APV (cmv)', 'Ambient', 'Apnea Ventilation', 'CMV', 'CMV/ASSIST',
        'CMV/ASSIST/AutoFlow', 'CMV/AutoFlow', 'CPAP/PPS', 'CPAP/PSV',
        'CPAP/PSV+Apn TCPL', 'CPAP/PSV+ApnPres', 'CPAP/PSV+ApnVol', 'MMV',
        'MMV/AutoFlow', 'MMV/PSV', 'MMV/PSV/AutoFlow', 'P-CMV', 'PCV+',
        'PCV+/PSV', 'PCV+Assist', 'PRES/AC', 'PRVC/AC', 'PRVC/SIMV',
        'PSV/SBT', 'SIMV', 'SIMV/AutoFlow', 'SIMV/PRES', 'SIMV/PSV',
        'SIMV/PSV/AutoFlow', 'SIMV/VOL', 'SYNCHRON MASTER', 'SYNCHRON SLAVE',
        'VOL/AC'
      )
      OR ventilator_mode_hamilton IN (
        'APRV', 'APV (cmv)', 'Ambient', '(S) CMV', 'P-CMV', 'SIMV',
        'APV (simv)', 'P-SIMV', 'VS', 'ASV'
      ) AS higher_priority_signal
  FROM source
),
eligible AS (
  SELECT
    f.stay_id,
    f.charttime,
    d.ventilation_status
  FROM flags f
  JOIN `mimic-iv-412215.hosp.derived_ventilation_status` d
    USING (stay_id, charttime)
  WHERE f.secondary_niv
    AND NOT f.primary_niv
    AND NOT f.higher_priority_signal
)
SELECT
  COUNT(*) AS secondary_slot_niv_eligible_rows,
  COUNTIF(ventilation_status = 'NonInvasiveVent')
    AS secondary_slot_niv_correctly_classified,
  COUNTIF(ventilation_status != 'NonInvasiveVent')
    AS secondary_slot_niv_classification_mismatches
FROM eligible;

-- ---------------------------------------------------------------------------
-- 5. Descriptive status distribution
-- ---------------------------------------------------------------------------
SELECT
  COALESCE(ventilation_status, 'UNCLASSIFIED') AS ventilation_status,
  status_priority,
  COUNT(*) AS status_rows
FROM `mimic-iv-412215.hosp.derived_ventilation_status`
GROUP BY ventilation_status, status_priority
ORDER BY status_priority DESC, ventilation_status;
