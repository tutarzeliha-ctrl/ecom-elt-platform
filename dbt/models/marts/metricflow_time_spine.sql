{#
  One row per day. MetricFlow needs a time spine to group metrics by day, week,
  month or year. The range covers thelook's order dates with room on both sides.
#}
{{ config(materialized = 'table') }}

select date_day
from unnest(generate_date_array('2018-01-01', '2030-12-31', interval 1 day)) as date_day