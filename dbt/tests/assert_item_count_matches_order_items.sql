-- Reconciliation between two raw tables: orders.num_of_item must equal the number
-- of rows in order_items for that order. Returns the orders where it does not.
with items as (
    select order_id, count(*) as actual_items
    from {{ ref('stg_order_items') }}
    group by order_id
)
select o.order_id, o.item_count, coalesce(i.actual_items, 0) as actual_items
from {{ ref('stg_orders') }} o
left join items i using (order_id)
where o.item_count != coalesce(i.actual_items, 0)
