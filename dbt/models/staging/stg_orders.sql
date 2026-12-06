select
    order_id,
    user_id,
    lower(status)  as order_status,
    num_of_item    as item_count,
    created_at,
    shipped_at,
    delivered_at,
    returned_at
from {{ source('raw', 'orders') }}
