select
    id               as product_id,
    name             as product_name,
    trim(brand)      as brand,
    category,
    department,
    cost,
    retail_price
from {{ source('raw', 'products') }}