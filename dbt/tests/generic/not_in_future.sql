{#
  Fails on rows whose timestamp is later than now.
  Why it matters here: fct_order_items is incremental (insert_overwrite) and picks the
  months to rebuild from _dbt_max_partition. One future-dated row moves that maximum
  into the future, so later runs stop rebuilding the current months: status changes
  (shipped -> returned) silently stop reaching the mart.
  tolerance_hours allows for small clock differences between source systems.
#}
{% test not_in_future(model, column_name, tolerance_hours=1) %}

select {{ column_name }}
from {{ model }}
where {{ column_name }} > timestamp_add(current_timestamp(), interval {{ tolerance_hours }} hour)

{% endtest %}
