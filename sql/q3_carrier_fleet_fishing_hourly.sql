-- Q3 US PURSE SEINERS THAT MET A CARRIER: fishing hours per trip and hour
--
-- One row per fishing vessel trip x hour (UTC, truncated) with fishing positions, for the trips of the US purse
-- seiners on which they held a published encounter with a carrier. The trips come from R (target
-- q3_enc_fleet_trips) as a literal array. The whole trip is read (departure to arrival), so that R can split the
-- fishing between the encounters: fishing up to an encounter is allocated to that carrier's next port, fishing after
-- the last encounter to the purse seiner's own arrival port.
-- Positions: the AIS positions table, timestamp > departure and <= arrival of the trip.
-- Fishing as in the trip tables: nnet_score > {fishing_score_threshold}, hours of the position (gaps included).
--
-- Parameters: {bq_project}, {bq_dataset}, {ais_messages_table}, {fishing_score_threshold}, and trips_array,
-- ssvid_list and time_filter (literals built in R, so not written in braces here)

WITH
  trips AS (
    SELECT
      *
    FROM
      UNNEST({trips_array})
  )

SELECT
  t.trip_id,
  TIMESTAMP_TRUNC(m.timestamp, HOUR) AS hour,
  SUM(m.hours) AS fishing_hours
FROM
  `{bq_project}.{bq_dataset}.{ais_messages_table}` m
JOIN
  trips t
ON
  m.ssvid = t.ssvid
  AND m.timestamp > t.departure_time
  AND m.timestamp <= t.arrival_time
WHERE
  -- literal time windows (one per group of overlapping trips) so that only the needed partitions are read
  ({time_filter})
  AND m.ssvid IN UNNEST({ssvid_list})
  AND m.nnet_score > {fishing_score_threshold}
GROUP BY
  t.trip_id,
  hour
