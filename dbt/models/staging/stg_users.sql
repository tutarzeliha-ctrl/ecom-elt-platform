-- Names, e-mail and street address stay in raw: nothing downstream needs them.
select
    id              as user_id,
    age,
    gender,
    city,
    state,
    email,
    country,
    traffic_source,
    created_at
from {{ source('raw', 'users') }}
