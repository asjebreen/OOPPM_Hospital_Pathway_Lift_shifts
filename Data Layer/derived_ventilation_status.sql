-- ============================================================================
-- derived_ventilation_status
-- MIMIC-IV shared data layer
-- ============================================================================
-- PURPOSE
-- -------
-- Materialise a single reusable respiratory-support classification at the
-- stay_id + charttime grain. Downstream case studies should consume this table
-- rather than duplicating oxygen-device / ventilator-mode classification logic.
--
-- SOURCES
-- -------
--   derived_ventilator_setting
--   derived_oxygen_delivery
--
-- DEVICE-SLOT RULE
-- ----------------
-- The established Chapter 4 classification is retained for tracheostomy,
-- invasive ventilation, HFNC, supplemental oxygen, and explicit 'None'.
--
-- One identified gap is corrected for non-invasive ventilation: Bipap/CPAP masks
-- may appear in any of o2_delivery_device_1 through o2_delivery_device_4, so all
-- four slots are inspected for the NonInvasiveVent class. This targeted change
-- preserves the previously validated invasive-ventilation logic used by OASIS
-- while preventing secondary-device-slot NIV records from being missed.
--
-- Device strings are TRIMmed before matching so trivial trailing spaces do not
-- affect classification.
--
-- CLASSIFICATION PRECEDENCE
-- -------------------------
-- When multiple devices/modes are present at the same chart time, the highest
-- respiratory-support class is retained using this precedence:
--
--   6  Tracheostomy
--   5  InvasiveVent
--   4  NonInvasiveVent
--   3  HFNC
--   2  SupplementalOxygen
--   1  None
--   0  Unclassified / insufficient information
--
-- The ventilator-mode lists are retained from the previously validated Chapter 4
-- implementation. Centralising them here prevents Chapter-specific copies from
-- drifting out of sync.
--
-- GRAIN
-- -----
-- Exactly one row per stay_id + charttime appearing in either source table.
-- Rows that cannot be classified are retained with ventilation_status = NULL and
-- status_priority = 0; downstream episode builders may exclude those rows.
-- ============================================================================

CREATE OR REPLACE TABLE `mimic-iv-412215.hosp.derived_ventilation_status` AS

WITH chart_times AS (
  SELECT
    stay_id,
    charttime
  FROM `mimic-iv-412215.hosp.derived_ventilator_setting`

  UNION DISTINCT

  SELECT
    stay_id,
    charttime
  FROM `mimic-iv-412215.hosp.derived_oxygen_delivery`
),

joined AS (
  SELECT
    ct.stay_id,
    ct.charttime,

    vs.ventilator_mode,
    vs.ventilator_mode_hamilton,

    od.o2_delivery_device_1,
    od.o2_delivery_device_2,
    od.o2_delivery_device_3,
    od.o2_delivery_device_4,

    [
      od.o2_delivery_device_1,
      od.o2_delivery_device_2,
      od.o2_delivery_device_3,
      od.o2_delivery_device_4
    ] AS oxygen_devices

  FROM chart_times ct
  LEFT JOIN `mimic-iv-412215.hosp.derived_ventilator_setting` vs
    ON ct.stay_id = vs.stay_id
   AND ct.charttime = vs.charttime
  LEFT JOIN `mimic-iv-412215.hosp.derived_oxygen_delivery` od
    ON ct.stay_id = od.stay_id
   AND ct.charttime = od.charttime
),

classified AS (
  SELECT
    stay_id,
    charttime,

    CASE
      WHEN TRIM(o2_delivery_device_1) IN ('Tracheostomy tube', 'Trach mask')
        THEN 'Tracheostomy'

      WHEN TRIM(o2_delivery_device_1) = 'Endotracheal tube'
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
        )
        THEN 'InvasiveVent'

      WHEN EXISTS (
        SELECT 1
        FROM UNNEST(oxygen_devices) AS device
        WHERE TRIM(device) IN ('Bipap mask', 'CPAP mask')
      )
        OR ventilator_mode_hamilton IN ('DuoPaP', 'NIV', 'NIV-ST')
        THEN 'NonInvasiveVent'

      WHEN TRIM(o2_delivery_device_1) = 'High flow nasal cannula'
        THEN 'HFNC'

      WHEN TRIM(o2_delivery_device_1) IN (
        'Non-rebreather',
        'Face tent',
        'Aerosol-cool',
        'Venti mask',
        'Medium conc mask',
        'Ultrasonic neb',
        'Vapomist',
        'Oxymizer',
        'High flow neb',
        'Nasal cannula'
      )
        THEN 'SupplementalOxygen'

      WHEN TRIM(o2_delivery_device_1) = 'None'
        THEN 'None'

      ELSE NULL
    END AS ventilation_status

  FROM joined
)

SELECT
  stay_id,
  charttime,
  ventilation_status,
  CASE ventilation_status
    WHEN 'Tracheostomy' THEN 6
    WHEN 'InvasiveVent' THEN 5
    WHEN 'NonInvasiveVent' THEN 4
    WHEN 'HFNC' THEN 3
    WHEN 'SupplementalOxygen' THEN 2
    WHEN 'None' THEN 1
    ELSE 0
  END AS status_priority
FROM classified;
